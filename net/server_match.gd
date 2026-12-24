class_name ServerMatch
extends RefCounted
## One match on the server: both players' input logs and the authoritative sim.
## Pure logic (no sockets). The server advances its sim only on real inputs from both
## players, so its result is the authority on hits and the winner. Clients report hash
## checkpoints of their confirmed state; a mismatch is a desync.
##
## A player who disconnects mid-match is "gone": from the tick their input log ended, their
## inputs are NONE (no flap, no dash) for the rest of the match, so their rider goes limp
## and falls, and the match plays out to a normal result. The opponent's client gets those
## NONE inputs like any others, so the sims stay in step.

var tunables: SimTunables
var match_seed := 0
var match_id := 0
var accounts: Array = ["", ""]  ## account ids, when the server uses accounts
var event := ""  ## Events id: played under that event's rules
var tourney := false  ## for the guilds' Grand Tourney
var bot: BotInputSource = null  ## plays player 2, when no opponent turned up: its inputs are made here, as the sim gets there
var friendly := false  ## a challenge between guild members: not counted in anyone's totals
var record := ""  ## the account server's id for this match; the players get it to report each other's names
var state: MatchState
var logs: Array[PackedByteArray] = [PackedByteArray(), PackedByteArray()]
var reported_tick := [0, 0]  ## each client's latest sim tick (for time sync)
var opp_acked := [0, 0]  ## how many of the opponent's inputs each client already holds
var gone := [false, false]  ## player disconnected: inputs are NONE from left_at on
var left_at := [-1, -1]  ## tick each gone player's inputs end (their log size when they left)
var desyncs: Array = []  ## [{tick, player, expected, got}]
var _pending: Array = [{}, {}]
var _hashes := {}  ## tick -> server hash at that tick (checkpoints)
var _claims: Array = []  ## [player, tick, hash] waiting for the server to reach tick


func _init(t: SimTunables, p_seed: int, p_id: int) -> void:
	tunables = t
	match_seed = p_seed
	match_id = p_id
	state = SimStep.new_match(t, p_seed)


func receive_inputs(p: int, start: int, inputs: PackedByteArray) -> void:
	if gone[p]:
		return  # late packets from a player who left: their log is NONE from left_at on
	var log := logs[p]
	for i in inputs.size():
		var tk := start + i
		if tk >= log.size():
			_pending[p][tk] = inputs[i] & SimInput.MASK
	while _pending[p].has(log.size()):
		var tk := log.size()
		log.append(_pending[p][tk])
		_pending[p].erase(tk)
	logs[p] = log


## Step the authoritative sim as far as both logs allow. Returns new desyncs found.
func advance() -> Array:
	_pad_gone()
	while state.tick < logs[0].size() and state.result == MatchState.RESULT_NONE:
		if bot != null and logs[1].size() == state.tick:
			var lg := logs[1]  # packed arrays are values
			lg.append(bot.poll(state, tunables, 1) & SimInput.MASK)
			logs[1] = lg
		if state.tick >= logs[1].size():
			break
		SimStep.step(state, tunables, logs[0][state.tick], logs[1][state.tick])
		if state.tick % RollbackSession.HASH_INTERVAL == 0:
			_hashes[state.tick] = state.checksum()
	return _check_claims()


## A client's checkpoint: hash of its confirmed state at `tick`.
func receive_hash(p: int, tick: int, h: int) -> Array:
	_claims.append([p, tick, h])
	return _check_claims()


func _check_claims() -> Array:
	var found: Array = []
	var keep: Array = []
	for c in _claims:
		if not _hashes.has(c[1]):
			if c[1] <= state.tick and state.result != MatchState.RESULT_NONE:
				continue  # match ended before this tick: nothing to compare
			keep.append(c)
			continue
		if _hashes[c[1]] != c[2]:
			var d := {"tick": c[1], "player": c[0], "expected": _hashes[c[1]], "got": c[2]}
			desyncs.append(d)
			found.append(d)
	_claims = keep
	return found


## Player p disconnected: their inputs are NONE from now on (see the class comment).
func leave(p: int) -> void:
	if gone[p]:
		return
	gone[p] = true
	_pending[p] = {}
	left_at[p] = logs[p].size()
	_pad_gone()


## Every person gone: nobody is left to play it out.
func abandoned() -> bool:
	return gone[0] and (gone[1] or bot != null)


## Extend a gone player's log with NONE up to the other player's, and mirror the other's
## reported tick so the remaining client's time sync never waits for them.
func _pad_gone() -> void:
	for p in 2:
		if gone[p] and not gone[1 - p]:
			var lg := logs[p]  # packed arrays are values: modify a copy, then store it
			while lg.size() < logs[1 - p].size():
				lg.append(SimInput.NONE)
			logs[p] = lg
			reported_tick[p] = reported_tick[1 - p]


func is_over() -> bool:
	return state.result != MatchState.RESULT_NONE


func result_dict() -> Dictionary:
	return {"result": state.result, "tick": state.tick, "hash": state.checksum(), "reason": "",
		"desyncs": desyncs.size(), "left": gone.duplicate(), "record": record}


## Inputs of player p's opponent that p hasn't acknowledged yet.
func outgoing_for(p: int) -> Array:
	var opp := logs[1 - p]
	var start: int = opp_acked[p]
	return [start, opp.slice(start, mini(opp.size(), start + NetProtocol.MAX_INPUTS_PER_PACKET))]
