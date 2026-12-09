class_name BotInputSource
extends InputSource
## Simple heuristic opponent. It only reads state and emits inputs, exactly like a
## human, and its inputs are recorded in replays, so it never affects determinism.
## Integer-only with its own seeded RNG anyway, so bot-vs-bot scenarios are
## reproducible when generating golden test replays.

const SUB := SimConst.SUB
## Per level: [think interval ticks, dash chance 1-in-N, aim jitter px]
const LEVELS := [[12, 6, 20], [7, 3, 12], [3, 2, 6]]

var level := 1
var rng := 1
var _next_think := 0


func _init(p_seed: int, p_level: int = 1) -> void:
	rng = SimRng.seed_state(p_seed)
	level = clampi(p_level, 0, LEVELS.size() - 1)


func _rand(n: int) -> int:
	rng = SimRng.next(rng)
	return SimRng.pick(rng, n)


func poll(s: MatchState, t: SimTunables, idx: int) -> int:
	if s.tick < _next_think:
		return SimInput.NONE
	var cfg: Array = LEVELS[level]
	var think: int = cfg[0]
	_next_think = s.tick + think + _rand(think + 1)

	var me := s.riders[idx]
	var op := s.riders[1 - idx]
	if me.lives <= 0:
		return SimInput.NONE
	var dx := SimConst.wrap_delta(op.x - me.x)
	var toward := signi(dx) if dx != 0 else me.facing

	# Lowest altitude we are willing to sit at.
	var floor_y := s.ground_top - 40 * SUB
	if SimStep.hand_active(s, t) or s.phase == MatchState.Phase.SINKING:
		floor_y = s.lava_y - t.hand_zone - 30 * SUB

	var target_y: int
	if me.invuln > 0 or op.invuln > 0:
		target_y = 110 * SUB  # regroup mid-air while nobody can be hit
	else:
		target_y = op.y - (10 + _rand(int(cfg[2]) + 1)) * SUB  # aim above the opponent
	target_y = clampi(target_y, 50 * SUB, maxi(50 * SUB, floor_y))

	var above := me.y < op.y - 6 * SUB
	var hdir := toward if above else -toward
	if not above and absi(dx) > 140 * SUB:
		hdir = toward

	var input := SimInput.NONE
	var need_lift := me.y > target_y or me.vy > 2 * SUB
	if me.y < 45 * SUB and me.vy < 0:
		need_lift = false  # don't slam the ceiling
	if need_lift:
		input |= SimInput.flap(hdir)
	elif me.vx * hdir < 256 and _rand(3) == 0:
		input |= SimInput.flap(hdir)

	var dash_chance: int = cfg[1]
	if above and me.dash_cd == 0 and absi(dx) < 90 * SUB and absi(op.y - me.y) < 18 * SUB and _rand(dash_chance) == 0:
		input |= SimInput.dash(toward)
	return input
