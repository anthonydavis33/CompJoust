class_name RollbackSession
extends RefCounted
## Client-side rollback for one online match. Pure logic: no Nodes, no sockets, so the
## determinism suite can drive two of these through a fake network.
##
## Each local tick:
##   * the local input polled now is scheduled for tick + input_delay and sent;
##   * the sim steps with the real remote input if it has arrived, else a prediction (NONE);
##   * a snapshot of the state at the start of every unconfirmed tick is kept.
## When a remote input arrives that differs from what was predicted for a tick already
## simulated, the session restores that tick's snapshot and re-simulates to the present
## (on the next advance/apply_rollback, so one frame re-sims at most once).
##
## Prediction is NONE, not "repeat last input" (the brief's default): inputs here are
## one-tick impulses (a flap is a single tick), so repeating them would predict a flap
## every tick and mispredict almost always.

const MAX_PREDICTION := 12  ## stall rather than predict further ahead than this (200 ms)

var local := 0  ## our player index (0 = P1)
var input_delay := 2
var tunables: SimTunables
var match_seed := 0
var state: MatchState  ## current (possibly predicted) state; mutated in place, never replaced
var prev: MatchState  ## state one tick earlier (render interpolation)

var local_inputs := PackedByteArray()  ## by tick; runs input_delay ticks ahead of state.tick
var remote_inputs := PackedByteArray()  ## by tick, contiguous confirmed opponent inputs
var _pending := {}  ## out-of-order remote inputs: tick -> input
var _used := PackedByteArray()  ## remote input actually used to simulate each tick
var _snaps := {}  ## tick -> MatchState at the start of that tick (unconfirmed ticks only)
var _rollback_from := -1

var confirmed_hashes: Array = []  ## [[tick, hash]] checkpoints to send, every HASH_INTERVAL
const HASH_INTERVAL := 60

# Stats for the overlay
var rollbacks := 0
var resimulated := 0
var max_depth := 0
var last_depth := 0


func _init(t: SimTunables, p_seed: int, p_local: int, p_delay: int) -> void:
	tunables = t
	match_seed = p_seed
	local = p_local
	input_delay = maxi(0, p_delay)
	state = SimStep.new_match(t, p_seed)
	prev = state.copy()
	for i in input_delay:
		local_inputs.append(SimInput.NONE)


## Ticks fully known on both sides: the state at this tick is final.
func confirmed_tick() -> int:
	return mini(remote_inputs.size(), local_inputs.size())


func can_advance() -> bool:
	return state.result == MatchState.RESULT_NONE and state.tick - remote_inputs.size() < MAX_PREDICTION


## True once the match result is reached using only real inputs.
func ended_confirmed() -> bool:
	return state.result != MatchState.RESULT_NONE and _rollback_from < 0 and remote_inputs.size() >= state.tick


## Simulate one tick. `local_input` is scheduled for tick + input_delay.
func advance(local_input: int) -> void:
	apply_rollback()
	local_inputs.append(local_input & SimInput.MASK)
	_step_one()
	_prune()


## Remote inputs for ticks start.. (duplicates and old ticks are ignored).
func receive_remote(start: int, inputs: PackedByteArray) -> void:
	for i in inputs.size():
		var tk := start + i
		if tk >= remote_inputs.size():
			_pending[tk] = inputs[i] & SimInput.MASK
	while _pending.has(remote_inputs.size()):
		var tk := remote_inputs.size()
		var v: int = _pending[tk]
		_pending.erase(tk)
		remote_inputs.append(v)
		if tk < state.tick and _used[tk] != v and (_rollback_from < 0 or tk < _rollback_from):
			_rollback_from = tk


## Restore and re-simulate if a misprediction was found. Safe to call every frame.
func apply_rollback() -> void:
	if _rollback_from < 0:
		return
	var from := _rollback_from
	_rollback_from = -1
	var target := state.tick
	state.copy_from(_snaps[from])
	rollbacks += 1
	last_depth = target - from
	max_depth = maxi(max_depth, last_depth)
	while state.tick < target and state.result == MatchState.RESULT_NONE:
		_step_one()
		resimulated += 1
	_prune()


func _step_one() -> void:
	var tk := state.tick
	_snaps[tk] = state.copy()
	prev.copy_from(state)
	var r := remote_inputs[tk] if tk < remote_inputs.size() else SimInput.NONE
	if _used.size() <= tk:
		_used.resize(tk + 1)
	_used[tk] = r
	var l := local_inputs[tk]
	if local == 0:
		SimStep.step(state, tunables, l, r)
	else:
		SimStep.step(state, tunables, r, l)


## Drop snapshots of ticks that can no longer be rolled back to, recording hash
## checkpoints of the confirmed states on the way.
func _prune() -> void:
	if _rollback_from >= 0:
		return  # snapshots are stale until the rollback is applied
	var keep_from := mini(remote_inputs.size(), state.tick)
	for tk in _snaps.keys():
		if tk < keep_from:
			if tk % HASH_INTERVAL == 0 and tk > 0:
				confirmed_hashes.append([tk, (_snaps[tk] as MatchState).checksum()])
			_snaps.erase(tk)


## The match as a replay, re-simulated from the confirmed input logs.
func build_replay(mode: String) -> Replay:
	var rp := Replay.new()
	rp.begin(tunables, match_seed, mode)
	var s := SimStep.new_match(tunables, match_seed)
	var n := mini(local_inputs.size(), remote_inputs.size())
	while s.tick < n and s.result == MatchState.RESULT_NONE:
		var l := local_inputs[s.tick]
		var r := remote_inputs[s.tick]
		var i0 := l if local == 0 else r
		var i1 := r if local == 0 else l
		SimStep.step(s, tunables, i0, i1)
		rp.record(i0, i1, s)
	rp.finish(s)
	return rp
