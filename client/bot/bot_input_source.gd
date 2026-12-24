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
##   - it stays well clear of the ceiling (the ceiling daze) and of the troll hand;
##   - it plays its kit (sim v8): the axe swings at anyone close in front, the sword dashes
##     into a higher attacker to parry, it dives with a down-dash when they are below at an
##     angle, uses its ability when it fits (blink in or away, shrink or shield when about to
##     lose a clash) and goes for pickups (plan ITEM).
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
const DASH_REACH := [60, 90, 115]
const SWING_WAIT := 12  ## ticks: an axe / sword bot whose swing is closer than this to ready keeps coming  ## px: how far away it starts a dash attack
const CEILING_MARGIN := [44, 32, 24]  ## px: never plans to have its top above this
const BLUNDER := [4, 10, 0]  ## 1-in-N: a plan update attacks from below anyway (0 = never)
const MASH_GAP := [7, 6, 5]  ## ticks between taps when the hand holds it (8.6 / 10 / 12 per second)
const HISTORY := 32
const DIR_SENSE := [0, 2, 1]  ## 1-in-N: picks its attack's direction to beat the opponent's (0 = never)
const ABILITY_CHANCE := [10, 5, 3]  ## 1-in-N per tick: uses its ability when the moment fits
const ITEM_GREED := [30, 50, 70]  ## % chance a plan update goes for a pickup on the field

enum Plan { PATROL, ATTACK, EVADE, REGROUP, ITEM }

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
	_hd[slot] = 1 if SimStep.weak(op) else 0  # helpless: loses any clash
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
		Plan.ITEM:
			if s.item_kind == SimStep.ITEM_NONE:
				_plan = Plan.PATROL
			else:
				var ix := SimConst.wrap_delta(s.item_x - me.x)
				_hdir = signi(ix) if absi(ix) > 6 * SUB else me.facing
				target = s.item_y
	# A lance vs an axe or sword (no heights): rush it while its swing recharges, keep out
	# of its reach while it can swing.
	var op_now := s.riders[1 - idx]
	var vs_blade := me.weapon == SimStep.WEAPON_LANCE and op_now.weapon != SimStep.WEAPON_LANCE and t.swing_to_hit != 0
	# (Backing off from a chakram only gives it its range: rush it instead.)
	var blade_ready := op_now.dash_cd <= SWING_WAIT and op_now.stun == 0 and op_now.weapon != SimStep.WEAPON_CHAKRAM
	if vs_blade and _plan == Plan.ATTACK:
		if blade_ready and absi(dx) < 80 * SUB and not SimStep.armed(op_now, t) and o_dazed == 0:
			_hdir = -toward  # wait for it to swing (and miss)
		else:
			_hdir = toward
			target = oy
	# An axe or sword can't win a clash until it can swing again: keep out of reach meanwhile.
	if me.weapon != SimStep.WEAPON_LANCE and t.swing_to_hit != 0 and not SimStep.armed(me, t) \
			and (me.dash_cd > SWING_WAIT or me.disc != SimStep.DISC_HELD) and absi(dx) < 64 * SUB and absi(dy) < 44 * SUB and o_dazed == 0:
		_hdir = -toward
		target = mini(target, oy - 30 * SUB)  # and stay above, where a lance can't reach
	# A chakram fights from range: level with them, a throw away.
	elif me.weapon == SimStep.WEAPON_CHAKRAM and _plan == Plan.ATTACK and o_dazed == 0:
		target = oy + _aim_err
		_hdir = toward if absi(dx) > 85 * SUB else (-toward if absi(dx) < 55 * SUB else me.facing)
	target = clampi(target, top_y, maxi(top_y, floor_y))

	var input := SimInput.NONE
	var deflect := _deflect(s, t, me, op_now)
	if deflect != 0:
		return deflect
	# Motor: tap toward the plan's height at a human rate. Falling fast or below the target:
	# tap. Rising toward the ceiling: let it coast.
	var resting := _rest_until > s.tick and me.grounded != 0
	var predicted_top := me.y - hh + mini(0, me.vy) * (380 / maxi(1, t.gravity))  # 10 ticks ahead; further when gravity is low
	var want_tap := (me.y > target + 4 * SUB or me.vy > 3 * SUB) and not resting
	if predicted_top < CEILING_MARGIN[level] * SUB / 2:
		want_tap = false
	if me.grounded != 0 and not resting:
		want_tap = true  # take off again
	if want_tap and s.tick >= _next_tap:
		input |= SimInput.flap(_hdir)
		_next_tap = s.tick + TAP_GAP[level] + _rand(TAP_JITTER[level] + 1)

	# Dash: an attack when it sees itself a little above and close; a dodge when threatened.
	var adx := absi(dx)
	if me.weapon == SimStep.WEAPON_CHAKRAM:
		if me.dash_cd == 0 and me.disc == SimStep.DISC_HELD and o_invuln == 0 and me.stun == 0 and _rand(DASH_CHANCE[level]) == 0:
			input |= _throw(t, me, dx, dy, seen)
	elif me.dash_cd == 0 and o_invuln == 0 and me.stun == 0:
		var above := dy > 3 * SUB and dy < 26 * SUB
		var opr := s.riders[1 - idx]
		# An attack coming at it in a fight with a blade: answer with the direction that
		# beats it (up / down vs level) or clangs it (the opposite vertical).
		var reach_x := 64 + (40 if opr.weapon == SimStep.WEAPON_LANCE else 0)  # a lance's dash comes from farther
		if _blade_fight(t, me, opr) and _attacking(t, opr) and adx < reach_x * SUB and absi(dy) < 64 * SUB \
				and DIR_SENSE[level] > 0 and _rand(DIR_SENSE[level]) == 0:
			return input | SimInput.dash(toward, _beat_dir(t, me, opr, dy)) | _maybe_ability(s, t, me, dx, dy, toward, o_invuln, o_dazed)
		var level_ok := absi(dy) < 26 * SUB and (above or o_dazed > 0)
		var ahead := toward == me.facing or adx < 20 * SUB
		if me.weapon == SimStep.WEAPON_AXE:
			# The swing hits high or low: just be close, in front.
			if adx < 72 * SUB and absi(dy) < 50 * SUB and _rand(DASH_CHANCE[level]) == 0:
				input |= SimInput.dash(toward, _attack_dir(t, me, opr, dx, dy))
		elif me.weapon == SimStep.WEAPON_SWORD and dy < -4 * SUB and adx < 50 * SUB and ahead \
				and _rand(DASH_CHANCE[level] * 2) == 0:
			input |= SimInput.dash(toward, _attack_dir(t, me, opr, dx, dy))  # a higher rider is coming: meet it
		elif me.weapon == SimStep.WEAPON_SWORD and t.swing_to_hit != 0 and adx < 44 * SUB \
				and absi(dy) < 30 * SUB and _rand(DASH_CHANCE[level]) == 0:
			# An idle sword only bounces: swing as it closes in (its dash is short).
			input |= SimInput.dash(toward, _attack_dir(t, me, opr, dx, dy))
		elif t.dash_vertical != 0 and dy > 24 * SUB and adx > 20 * SUB and adx < 80 * SUB \
				and absi(adx - dy) < 24 * SUB and _rand(DASH_CHANCE[level] * 2) == 0:
			input |= SimInput.dash(toward, 1)  # below me at an angle: dive at them
		elif vs_blade and not blade_ready and absi(dy) < 26 * SUB and adx < DASH_REACH[level] * SUB \
				and _rand(DASH_CHANCE[level]) == 0:
			input |= SimInput.dash(toward, _attack_dir(t, me, opr, dx, dy))  # its swing is recharging: any height hits
		elif level_ok and adx < DASH_REACH[level] * SUB and _rand(DASH_CHANCE[level]) == 0:
			input |= SimInput.dash(toward)
		elif _plan == Plan.EVADE and DODGE_CHANCE[level] > 0 and adx < 70 * SUB \
				and dy < -4 * SUB and _rand(DODGE_CHANCE[level] * 6) == 0:
			input |= SimInput.dash(-toward)
	return input | _maybe_ability(s, t, me, dx, dy, toward, o_invuln, o_dazed)


func _maybe_ability(s: MatchState, t: SimTunables, me: RiderState, dx: int, dy: int, toward: int,
		o_invuln: int, o_dazed: int) -> int:
	if t.abilities_on != 0 and me.ab_cd == 0 and me.stun == 0 and _rand(ABILITY_CHANCE[level]) == 0:
		if _ability_fits(me, dx, dy, toward, o_invuln, o_dazed):
			return SimInput.ABILITY
	return SimInput.NONE


## A chakram throw that would meet them, leading their movement (as it saw it; Easy doesn't
## lead), or 0. Tries level, then the two diagonals.
func _throw(t: SimTunables, me: RiderState, dx: int, dy: int, seen: int) -> int:
	var vx := 0
	var vy := 0
	if level > EASY:
		var before := posmod(seen - 5, HISTORY)
		vx = SimConst.wrap_delta(_hx[seen] - _hx[before]) / 5
		vy = (_hy[seen] - _hy[before]) / 5
	var reach := t.chakram_out_ticks * t.chakram_speed + 12 * SUB
	for vd in [0, 1, -1]:
		var per: int = t.chakram_speed if vd == 0 else t.chakram_speed * SimStep.DIAG_NUM / 256
		var fly := absi(dx) / maxi(1, per)
		var ticks := REACT[level] as int + t.chakram_windup + mini(fly, t.chakram_out_ticks)
		var px := dx + clampi(vx, -768, 768) * ticks
		var py := dy + clampi(vy, -512, 512) * ticks / 2  # they flap: height is a guess
		var side := signi(px) if px != 0 else me.facing
		var along := absi(px) if vd == 0 else absi(px) * 256 / SimStep.DIAG_NUM
		if along > reach or absi(px) < 16 * SUB:
			continue
		if absi(py - vd * absi(px)) < (15 if level == HARD else 20) * SUB:
			return SimInput.dash(side, vd)
	return SimInput.NONE


## A chakram coming at it that it has had time to see: swing up or down at it (that always
## knocks it away). 0 if there is none, or it has nothing to swing.
func _deflect(s: MatchState, t: SimTunables, me: RiderState, op: RiderState) -> int:
	if not SimStep.disc_live(op) or me.weapon == SimStep.WEAPON_CHAKRAM or me.dash_cd > 0 or me.stun > 0:
		return SimInput.NONE
	if DODGE_CHANCE[level] == 0 or op.disc_t < t.chakram_windup + REACT[level] - 4:
		return SimInput.NONE
	var dx := SimConst.wrap_delta(op.disc_x - me.x)
	var dy := op.disc_y - me.y
	if absi(dx) > 44 * SUB or absi(dy) > 30 * SUB or dx == 0 or _rand(DODGE_CHANCE[level] * 2) != 0:
		return SimInput.NONE
	return SimInput.dash(signi(dx), 1 if dy >= 0 else -1)


## A fight where attack directions matter: an axe or sword on either side.
static func _blade_fight(t: SimTunables, me: RiderState, op: RiderState) -> bool:
	return t.swing_to_hit != 0 and t.vertical_beats_level != 0 \
		and (me.weapon != SimStep.WEAPON_LANCE or op.weapon != SimStep.WEAPON_LANCE)


## `r` is attacking right now: dashing, or a blade's swing still running.
static func _attacking(t: SimTunables, r: RiderState) -> bool:
	return r.dash_ticks > 0 or (r.weapon != SimStep.WEAPON_LANCE and r.atk > 0)  # a chakram in flight: see _deflect


## The vertical direction that beats (or at least clangs) the opponent's attack.
func _beat_dir(t: SimTunables, me: RiderState, op: RiderState, dy: int) -> int:
	if op.dash_vy != 0:
		return -op.dash_vy  # up vs down: a clang
	return 1 if dy >= 0 else -1  # up / down beats their level attack


## An attack's direction: in a blade fight, mostly up or down (it beats a level answer),
## toward the opponent's side of level; otherwise a small tilt at someone well above / below.
func _attack_dir(t: SimTunables, me: RiderState, op: RiderState, dx: int, dy: int) -> int:
	if _blade_fight(t, me, op) and DIR_SENSE[level] > 0 and _rand(DIR_SENSE[level]) == 0:
		if _attacking(t, op) and op.dash_vy != 0:
			return -op.dash_vy
		return 1 if dy >= 0 else -1
	return _vtilt(dx, dy)


## A small tilt for an axe swing at someone well above or below.
func _vtilt(dx: int, dy: int) -> int:
	if absi(dy) * 2 > absi(dx) and absi(dy) > 18 * SUB:
		return signi(dy)
	return 0


## Whether its ability helps right now (from what it saw of the opponent).
func _ability_fits(me: RiderState, dx: int, dy: int, toward: int, o_invuln: int, o_dazed: int) -> bool:
	var adx := absi(dx)
	match me.ability:
		SimStep.ABILITY_BLINK:
			# In: they are ahead, a dash away, and lower. Out: they are right above me.
			var ahead := toward == me.facing
			if ahead and o_invuln == 0 and (dy > 6 * SUB or o_dazed > 0) and absi(dy) < 30 * SUB \
					and adx > 45 * SUB and adx < 80 * SUB:
				return true
			return _plan == Plan.EVADE and not ahead and adx < 40 * SUB and dy < -6 * SUB
		SimStep.ABILITY_SHRINK, SimStep.ABILITY_SHIELD:
			# About to lose a clash: they are close and higher.
			return o_invuln == 0 and me.invuln == 0 and adx < 46 * SUB and dy < -5 * SUB and dy > -40 * SUB
	return false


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
	elif s.item_kind != SimStep.ITEM_NONE and _rand(100) < ITEM_GREED[level]:
		_plan = Plan.ITEM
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
		Plan.ATTACK, Plan.ITEM:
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
	var near_ceiling := me.y - t.rider_h / 2 + mini(0, me.vy) * (304 / maxi(1, t.gravity)) < 10 * SUB
	if near_ceiling:
		need_lift = false  # touching the ceiling dazes you: stay just under it
	if need_lift or (me.vx * hdir < 384 and not near_ceiling):
		input |= SimInput.flap(hdir)
	var reach := absi(dx) < 150 * SUB and absi(op.y - me.y) < 30 * SUB
	if me.weapon == SimStep.WEAPON_AXE:
		reach = absi(dx) < 44 * SUB and absi(op.y - me.y) < 40 * SUB
		above = true
	elif me.weapon == SimStep.WEAPON_SWORD:
		reach = absi(dx) < 44 * SUB and absi(op.y - me.y) < 30 * SUB  # swing just before contact
		above = true
	elif op.weapon != SimStep.WEAPON_LANCE and t.swing_to_hit != 0 and op.dash_cd > SWING_WAIT:
		above = true  # a lance vs a blade that can't swing yet: any height hits
	if me.weapon == SimStep.WEAPON_CHAKRAM:
		above = true
		reach = absi(dx) < 105 * SUB and (absi(op.y - me.y) < 18 * SUB or absi(absi(op.y - me.y) - absi(dx)) < 18 * SUB)
	if me.dash_cd == 0 and me.disc == SimStep.DISC_HELD and reach and (above or absi(op.y - me.y) < 8 * SUB or SimStep.weak(op)):
		var vd := 0
		if me.weapon == SimStep.WEAPON_CHAKRAM:
			vd = 0 if absi(op.y - me.y) < 18 * SUB else signi(op.y - me.y)
		elif _blade_fight(t, me, op):
			vd = -op.dash_vy if _attacking(t, op) and op.dash_vy != 0 else (1 if op.y >= me.y else -1)
		input |= SimInput.dash(toward, vd)
	if t.abilities_on != 0 and me.ab_cd == 0 and _ability_fits(me, dx, op.y - me.y, toward, op.invuln, 1 if SimStep.weak(op) else 0):
		input |= SimInput.ABILITY
	return input
