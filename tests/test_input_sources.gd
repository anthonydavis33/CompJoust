class_name TestInputSources
extends RefCounted
## Scripted input generators used only to create golden test replays.


class RandomSource:
	extends InputSource
	var rng := 1
	var percent := 10

	func _init(p_seed: int, p_percent: int) -> void:
		rng = SimRng.seed_state(p_seed)
		percent = p_percent

	func poll(_s: MatchState, _t: SimTunables, _idx: int) -> int:
		rng = SimRng.next(rng)
		if SimRng.pick(rng, 100) >= percent:
			return SimInput.NONE
		rng = SimRng.next(rng)
		return SimRng.pick(rng, SimInput.MASK + 1)  # includes invalid combos on purpose


class PatternSource:
	extends InputSource
	var flap_every := 0
	var flap_dir := 1
	var dash_every := 0
	var dash_dir := 1

	func _init(p_flap_every: int, p_flap_dir: int, p_dash_every: int, p_dash_dir: int) -> void:
		flap_every = p_flap_every
		flap_dir = p_flap_dir
		dash_every = p_dash_every
		dash_dir = p_dash_dir

	func poll(s: MatchState, _t: SimTunables, _idx: int) -> int:
		var input := SimInput.NONE
		if flap_every > 0 and s.tick % flap_every == 0:
			input |= SimInput.flap(flap_dir)
		if dash_every > 0 and s.tick % dash_every == 0:
			input |= SimInput.dash(dash_dir)
			dash_dir = -dash_dir
		return input
