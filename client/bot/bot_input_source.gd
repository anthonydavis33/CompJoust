class_name BotInputSource
extends InputSource
## Computer opponent. It only reads state and emits inputs, exactly like a human, and its
## inputs are recorded in replays, so it never affects determinism. Integer-only with its
## own seeded RNG, so bot-vs-bot scenarios are reproducible (golden test replays).
##
## Levels 0-2 (easy, medium, hard) play like a person, not a machine:
##   - it sees the opponent with a reaction delay (where they were `react` ticks ago);
##   - it taps at a human rate (a minimum gap between flaps, plus jitter);
##   - it misjudges heights by up to `aim` px, and rethinks its plan every `think` ticks;
##   - it has a plan: ATTACK (get above, then dive or dash in), EVADE (they are above and
##     close: break away sideways and climb), PATROL (cruise mid-height, sometimes rest on a
##     ledge), and regroups while anyone is invulnerable;
##   - it stays well clear of the ceiling (the ceiling daze) and of the troll hand.
## Level 3 "aggressive" is a relentless test bot: no delay, taps as fast as it likes.

const SUB := SimConst.SUB
const EASY := 0
const MEDIUM := 1
const HARD := 2
const AGGRESSIVE := 3
const NAMES := ["Easy", "Medium", "Hard", "Aggressive (test)"]

## Per human level (easy, medium, hard).
const REACT := [24, 15, 9]  ## ticks of reaction delay on what it sees of the opponent
const THINK := [22, 14, 9]  ## ticks between plan updates (+ up to half again, random)
const TAP_GAP := [13, 9, 7]  ## minimum ticks between taps (4.6 / 6.7 / 8.6 taps per second at most)
const TAP_JITTER := [8, 5, 3]  ## extra random ticks added to each gap
const AIM := [20, 11, 5]  ## px of error in the height it aims for
const AGGRO := [45, 70, 90]  ## % chance a plan update picks ATTACK over PATROL
const DASH_CHANCE := [4, 2, 1]  ## 1-in-N: takes a dash opening when it sees one
const DODGE_CHANCE := [0, 3, 1]  ## 1-in-N: dashes away when threatened (0 = never)
const DASH_REACH := [60, 90, 115]  ## px: how far away it starts a dash attack
const CEILING_MARGIN := [44, 32, 24]  ## px: never plans to have its top above this
const BLUNDER := [4, 10, 0]  ## 1-in-N: a plan update attacks from below anyway (0 = never)
const MASH_GAP := [7, 6, 5]  ## ticks between taps when the hand holds it (8.6 / 10 / 12 per second)
const HISTORY := 32

enum Plan { PATROL, ATTACK, EVADE, REGROUP }

var level := 1
var rng := 1
var _next_think := 0
var _next_tap := 0
var _plan := Plan.PATROL
var _target_y := 120 * SUB
var _hdir := 1
var _patrol_y := 150 * SUB
var _rest_until := -1
# Ring buffer of what the opponent looked like: x, y, dazed, invuln.
var _hx := PackedInt64Array()
var _hy := PackedInt64Array()
var _hd := PackedInt64Array()
var _hi := PackedInt64Array()


func _init(p_seed: int, p_level: int = 1) -> void:
	rng = SimRng.seed_state(p_seed)
	level = clampi(p_level, 0, NAMES.size() - 1)
	for a in [_hx, _hy, _hd, _hi]:
		a.resize(HISTORY)


func _rand(n: int) -> int:
	rng = SimRng.next(rng)
	return SimRng.pick(rng, n)


func poll(s: MatchState, t: SimTunables, idx: int) -> int:
	var me := s.riders[idx]
	var op := s.riders[1 - idx]
	if level == AGGRESSIVE:
		return _poll_aggressive(s, t, me, op)
	# Remember the opponent every tick; act on what it looked like `react` ticks ago.
	var slot := s.tick % HISTORY
	_hx[slot] = op.x
	_hy[slot] = op.y
	_hd[slot] = 1 if op.dazed > 0 or op.grabbed != 0 else 0  # helpless: loses any clash
	_hi[slot] = op.invuln
	if me.lives <= 0 or me.dazed > 0:
		return SimInput.NONE
	if me.grabbed != 0:
		# Held by the hand: mash to break free, like a person would.
		if s.tick >= _next_tap:
			_next_tap = s.tick + MASH_GAP[level] + _rand(2)
			return SimInput.flap(me.facing)
		return SimInput.NONE
	var seen := posmod(s.tick - mini(REACT[level], s.tick), HISTORY)
	var ox: int = _hx[seen]
	var oy: int = _hy[seen]
	var o_dazed: int = _hd[seen]
	var o_invuln: int = _hi[seen]

	var dx := SimConst.wrap_delta(ox - me.x)
	var toward := signi(dx) if dx != 0 else me.facing
	var dy := oy - me.y  # > 0: they are lower than me
	var hh := t.rider_h / 2

	if s.tick >= _next_think:
		_next_think = s.tick + THINK[level] + _rand(THINK[level] / 2 + 1)
		_replan(s, t, me, dx, dy, toward, o_dazed, o_invuln)

	# Keep tracking the opponent's height between plan updates (it's the aim that is fuzzy).
	var floor_y: int = _floor_y(s, t)
	var top_y: int = CEILING_MARGIN[level] * SUB + hh
	var target := _target_y
	match _plan:
		Plan.ATTACK:
			target = oy + _aim_offset()  # just above where it saw them, give or take its aim
			_hdir = toward if (dy > 0 or absi(dx) > 120 * SUB or o_dazed > 0) else -toward
		Plan.EVADE:
			_hdir = -toward
	target = clampi(target, top_y, maxi(top_y, floor_y))

	var input := SimInput.NONE
	# Motor: tap toward the plan's height at a human rate. Falling fast or below the target:
	# tap. Rising toward the ceiling: let it coast.
	var resting := _rest_until > s.tick and me.grounded != 0
	var predicted_top := me.y - hh + mini(0, me.vy) * 10
	var want_tap := (me.y > target + 4 * SUB or me.vy > 3 * SUB) and not resting
	if predicted_top < CEILING_MARGIN[level] * SUB / 2:
		want_tap = false
	if me.grounded != 0 and not resting:
		want_tap = true  # take off again
	if want_tap and s.tick >= _next_tap:
		input |= SimInput.flap(_hdir)
		_next_tap = s.tick + TAP_GAP[level] + _rand(TAP_JITTER[level] + 1)

	# Dash: an attack when it sees itself a little above and close; a dodge when threatened.
	if me.dash_cd == 0 and o_invuln == 0:
		var adx := absi(dx)
		var above := dy > 3 * SUB and dy < 26 * SUB
		var level_ok := absi(dy) < 26 * SUB and (above or o_dazed > 0)
		if level_ok and adx < DASH_REACH[level] * SUB and _rand(DASH_CHANCE[level]) == 0:
			input |= SimInput.dash(toward)
		elif _plan == Plan.EVADE and DODGE_CHANCE[level] > 0 and adx < 70 * SUB \
				and dy < -4 * SUB and _rand(DODGE_CHANCE[level] * 6) == 0:
			input |= SimInput.dash(-toward)
	return input


var _aim_err := 0  ## this plan's height misjudgement


func _aim_offset() -> int:
	return -(14 * SUB) + _aim_err


func _replan(s: MatchState, t: SimTunables, me: RiderState, dx: int, dy: int, toward: int,
		o_dazed: int, o_invuln: int) -> void:
	_aim_err = (_rand(AIM[level] * 2 + 1) - AIM[level]) * SUB
	var close := absi(dx) < 100 * SUB
	if o_dazed > 0:
		_plan = Plan.ATTACK
	elif me.invuln > 0 or o_invuln > 0:
		_plan = Plan.REGROUP
	elif dy < -2 * SUB and close and not (BLUNDER[level] > 0 and _rand(BLUNDER[level]) == 0):
		_plan = Plan.EVADE  # they are above me and near: get out from under them
	elif _rand(100) < AGGRO[level]:
		_plan = Plan.ATTACK
	else:
		_plan = Plan.PATROL
	match _plan:
		Plan.REGROUP:
			_hdir = -toward if close else me.facing
			_target_y = (110 + _rand(40)) * SUB
		Plan.EVADE:
			_target_y = me.y - (30 + _rand(30)) * SUB  # climb while breaking away
		Plan.PATROL:
			if _rand(5) == 0:
				_patrol_y = (90 + _rand(120)) * SUB
			_target_y = _patrol_y
			if _rand(4) == 0:
				_hdir = -_hdir if _rand(3) == 0 else me.facing
			# Sometimes perch on a ledge for a moment, like players catching their breath.
			if me.grounded != 0 and _rand(3) == 0:
				_rest_until = s.tick + 20 + _rand(30)
		Plan.ATTACK:
			pass


## Lowest height it is willing to fly at: above the ground, or above the troll hand's reach.
func _floor_y(s: MatchState, t: SimTunables) -> int:
	if SimStep.hand_active(s, t) or s.phase == MatchState.Phase.SINKING:
		return s.lava_y - t.hand_zone - 34 * SUB
	return s.ground_top - 36 * SUB


## Never regroups: always climbs to just above the opponent, charges straight at them and
## dashes the moment they are in reach at a winning height. Only backs off horizontally
## when it is underneath at close range, to get the height back.
func _poll_aggressive(s: MatchState, t: SimTunables, me: RiderState, op: RiderState) -> int:
	if me.lives <= 0:
		return SimInput.NONE
	if me.grabbed != 0:
		return SimInput.flap(me.facing) if s.tick % 4 == 0 else SimInput.NONE
	var dx := SimConst.wrap_delta(op.x - me.x)
	var toward := signi(dx) if dx != 0 else me.facing
	var floor_y := s.ground_top - 30 * SUB
	if SimStep.hand_active(s, t) or s.phase == MatchState.Phase.SINKING:
		floor_y = s.lava_y - t.hand_zone - 24 * SUB
	var target_y := clampi(op.y - (12 + _rand(5)) * SUB, 46 * SUB, maxi(46 * SUB, floor_y))
	var above := me.y < op.y - 4 * SUB
	var hdir := toward
	if (op.dazed > 0 or op.grabbed != 0) and me.dazed == 0:
		target_y = op.y  # a dazed or held rider loses any clash: go straight for them
	elif not above and absi(dx) < 50 * SUB:
		hdir = -toward  # underneath and close: peel off to climb over them
	var input := SimInput.NONE
	var need_lift := me.y > target_y or me.vy > 1 * SUB
	# Where its top will be in ~8 ticks: stop flapping in time to coast up under the ceiling.
	var near_ceiling := me.y - t.rider_h / 2 + mini(0, me.vy) * 8 < 10 * SUB
	if near_ceiling:
		need_lift = false  # touching the ceiling dazes you: stay just under it
	if need_lift or (me.vx * hdir < 384 and not near_ceiling):
		input |= SimInput.flap(hdir)
	var reach := absi(dx) < 150 * SUB and absi(op.y - me.y) < 30 * SUB
	if me.dash_cd == 0 and reach and (above or absi(op.y - me.y) < 8 * SUB or ((op.dazed > 0 or op.grabbed != 0) and me.dazed == 0)):
		input |= SimInput.dash(toward)
	return input
