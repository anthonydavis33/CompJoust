class_name ServerMatch
extends RefCounted
## One match on the server: both players' input logs and the authoritative sim.
## Pure logic (no sockets). The server advances its sim only on real inputs from both
## players, so its result is the authority on hits and the winner. Clients report hash
## checkpoints of their confirmed state; a mismatch is a desync.

var tunables: SimTunables
var match_seed := 0
var match_id := 0
var state: MatchState
var logs: Array[PackedByteArray] = [PackedByteArray(), PackedByteArray()]
var reported_tick := [0, 0]  ## each client's latest sim tick (for time sync)
var opp_acked := [0, 0]  ## how many of the opponent's inputs each client already holds
var forfeit := -1  ## player who left, if any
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
	var n := mini(logs[0].size(), logs[1].size())
	while state.tick < n and state.result == MatchState.RESULT_NONE:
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


func is_over() -> bool:
	return state.result != MatchState.RESULT_NONE or forfeit >= 0


func result_dict() -> Dictionary:
	if forfeit >= 0 and state.result == MatchState.RESULT_NONE:
		var r := MatchState.RESULT_P2 if forfeit == 0 else MatchState.RESULT_P1
		return {"result": r, "tick": state.tick, "hash": state.checksum(), "reason": "forfeit"}
	return {"result": state.result, "tick": state.tick, "hash": state.checksum(), "reason": "",
		"desyncs": desyncs.size()}


## Inputs of player p's opponent that p hasn't acknowledged yet.
func outgoing_for(p: int) -> Array:
	var opp := logs[1 - p]
	var start: int = opp_acked[p]
	return [start, opp.slice(start, mini(opp.size(), start + NetProtocol.MAX_INPUTS_PER_PACKET))]
