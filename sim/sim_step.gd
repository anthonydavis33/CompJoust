class_name SimStep
extends RefCounted
## The complete rule set: (state, input_p1, input_p2) -> next state.
## Integer math only. No Nodes, no engine physics, no floats, no engine RNG.
##
## step() mutates `s` in place for speed. Callers that need the previous state keep
## a snapshot (MatchState.copy / to_array).
##
## Fairness rule: every per-rider phase runs for both riders against the same
## pre-phase world before anything depends on their order, and the collision code
## is symmetric, so P1 and P2 are never treated differently.

const NO_SURFACE := 1 << 40
## Per-axis share of a 45-degree dash: 181/256 = 0.707.
const DIAG_NUM := 181

const WEAPON_LANCE := 0
const WEAPON_AXE := 1
const WEAPON_SWORD := 2  ## shelved in v13 (playtesters: too strong); its rules and tests stay
const WEAPON_CHAKRAM := 3
const WEAPONS_OFFERED := [WEAPON_LANCE, WEAPON_AXE, WEAPON_CHAKRAM]  ## what players and bots can pick
const DISC_HELD := 0
const DISC_WINDUP := 1
const DISC_OUT := 2
const DISC_BACK := 3
const ABILITY_BLINK := 0
const ABILITY_SHRINK := 1
const ABILITY_SHIELD := 2
const ITEM_NONE := 0
const ITEM_SPEED := 1
const ITEM_WARD := 2
const WEAPON_NAMES := ["Lance", "Axe", "Sword", "Chakram"]
const ABILITY_NAMES := ["Blink", "Shrink", "Shield"]


## A kit (weapon + ability) as one int, as stored in SimTunables.kit_p1/kit_p2.
static func kit(weapon: int, ability: int) -> int:
	return clampi(weapon, 0, 3) + 4 * clampi(ability, 0, 2)


static func kit_weapon(k: int) -> int:
	return clampi(k % 4, 0, 3)


static func kit_ability(k: int) -> int:
	return clampi(k / 4, 0, 2)


## A kit from a client, limited to what is on offer (the shelved sword becomes the chakram).
static func offered_kit(k: int) -> int:
	k = clampi(k, 0, 11)
	var w := kit_weapon(k)
	return kit(w if w in WEAPONS_OFFERED else WEAPON_CHAKRAM, kit_ability(k))


static func new_match(t: SimTunables, match_seed: int) -> MatchState:
	var s := MatchState.new()
	s.rng = SimRng.seed_state(match_seed)
	s.ground_top = SimConst.GROUND_Y
	s.lava_y = SimConst.LAVA_Y
	for i in 2:
		var r := s.riders[i]
		r.x = SimConst.SPAWN_X[i]
		r.y = SimConst.GROUND_Y - t.rider_h / 2
		r.facing = SimConst.SPAWN_FACING[i]
		r.lives = t.lives
		r.grounded = 1
		var k: int = t.kit_p1 if i == 0 else t.kit_p2
		r.weapon = kit_weapon(k)
		r.ability = kit_ability(k)
	s.item_next = t.item_first
	return s


static func step(s: MatchState, t: SimTunables, in0: int, in1: int) -> void:
	if s.result != MatchState.RESULT_NONE:
		return
	_update_timeline(s, t)
	_apply_input(s, t, s.riders[0], in0 & SimInput.MASK)
	_apply_input(s, t, s.riders[1], in1 & SimInput.MASK)
	_move(s, t, s.riders[0])
	_move(s, t, s.riders[1])
	_collide(s, t)
	_discs(s, t)
	_items(s, t)
	_environment(s, t, s.riders[0], 0)
	_environment(s, t, s.riders[1], 1)
	_tick_timers(t, s.riders[0])
	_tick_timers(t, s.riders[1])
	_check_end(s, t)
	s.tick += 1


static func lance_tip_y(r: RiderState, t: SimTunables) -> int:
	return r.y + t.lance_tip_offset_y * size_pct(r, t) / 100


## 100, or shrink_pct while the Shrink ability is active.
static func size_pct(r: RiderState, t: SimTunables) -> int:
	return t.shrink_pct if r.ability == ABILITY_SHRINK and r.ab_ticks > 0 else 100


## Half the rider's hitbox width / height (smaller while shrunk).
static func half_w(r: RiderState, t: SimTunables) -> int:
	return t.rider_w * size_pct(r, t) / 200


static func half_h(r: RiderState, t: SimTunables) -> int:
	return t.rider_h * size_pct(r, t) / 200


static func shielded(r: RiderState) -> bool:
	return r.ability == ABILITY_SHIELD and r.ab_ticks > 0


## Helpless: dazed off the ceiling, held by the hand or staggered by a parry. Loses every clash.
static func weak(r: RiderState) -> bool:
	return r.dazed > 0 or r.grabbed != 0 or r.stun > 0


## [dash ticks, cooldown, special-window ticks] for the rider's weapon.
static func weapon_dash(r: RiderState, t: SimTunables) -> Array:
	match r.weapon:
		WEAPON_AXE:
			return [t.axe_dash_ticks, t.axe_cooldown, t.axe_swing_ticks]
		WEAPON_SWORD:
			return [t.sword_dash_ticks, t.sword_cooldown, t.sword_parry_ticks]
		WEAPON_CHAKRAM:
			return [0, t.chakram_cooldown, 0]  # it throws: no dash of its own
	return [t.dash_ticks, t.dash_cooldown, 0]


static func max_speed(r: RiderState, t: SimTunables) -> int:
	return t.max_speed_x * t.speed_pct / 100 if r.speed > 0 else t.max_speed_x


static func hand_active(s: MatchState, t: SimTunables) -> bool:
	return s.tick >= t.normal_ticks + t.sink_ticks


# ---------------------------------------------------------------- timeline

static func _update_timeline(s: MatchState, t: SimTunables) -> void:
	var tk := s.tick
	var sink_end := t.normal_ticks + t.sink_ticks
	if tk < t.normal_ticks:
		s.phase = MatchState.Phase.NORMAL
		s.ground_top = SimConst.GROUND_Y
		s.lava_y = SimConst.LAVA_Y
	elif tk < sink_end:
		s.phase = MatchState.Phase.SINKING
		s.ground_top = SimConst.GROUND_Y + t.sink_depth * (tk - t.normal_ticks) / maxi(1, t.sink_ticks)
		s.lava_y = SimConst.LAVA_Y
	elif tk < t.sudden_death_tick:
		s.phase = MatchState.Phase.OVERTIME
		s.ground_top = SimConst.GROUND_Y + t.sink_depth
		s.lava_y = SimConst.LAVA_Y
	else:
		s.phase = MatchState.Phase.SUDDEN_DEATH
		s.ground_top = SimConst.GROUND_Y + t.sink_depth
		var steps := (tk - t.sudden_death_tick) / maxi(1, t.lava_rise_interval)
		s.lava_y = maxi(t.lava_min_y, SimConst.LAVA_Y - steps * t.lava_rise_step)


# ---------------------------------------------------------------- input

static func _apply_input(s: MatchState, t: SimTunables, r: RiderState, input: int) -> void:
	if r.lives <= 0:
		return
	var fd := SimInput.flap_dir(input)
	var dd := SimInput.dash_dir(input)
	var vd := SimInput.dash_vdir(input) if t.dash_vertical != 0 else 0
	if r.dazed > 0:
		return  # dazed off the ceiling: no flaps, no dashes - the rider just falls
	if r.grabbed != 0:
		# Held by the hand: no dash, and flaps only half lift you (struggling free).
		if fd != 0:
			r.facing = fd
			r.vy -= t.flap_impulse_y * t.grab_flap_pct / 100
			r.ev_flap = s.tick
		return

	# Flap first, so a flap+dash on the same tick still dashes.
	if fd != 0 and r.dash_ticks > 0:
		if t.flap_cancels_dash != 0:
			r.dash_ticks = 0
			r.vx = clampi(r.vx, -max_speed(r, t), max_speed(r, t))
		else:
			fd = 0
	if fd != 0:
		var push := t.flap_push_x * t.speed_pct / 100 if r.speed > 0 else t.flap_push_x
		r.facing = fd
		r.vy -= t.flap_impulse_y
		if r.vx == 0 or signi(r.vx) == fd:
			r.vx += fd * push
		elif absi(r.vx) <= t.reverse_brake_x:
			r.vx = 0
		else:
			r.vx -= signi(r.vx) * t.reverse_brake_x
		r.grounded = 0
		r.ev_flap = s.tick

	# Dash (the weapon's swipe). Up or down alone tilts the dash the way you face.
	if (dd != 0 or vd != 0) and r.stun == 0 and r.dash_ticks == 0 and r.dash_cd == 0 and r.disc == DISC_HELD:
		var w := weapon_dash(r, t)
		if int(w[0]) > 0 or int(w[2]) > 0 or r.weapon == WEAPON_CHAKRAM:
			var dir := dd if dd != 0 else r.facing
			if r.weapon == WEAPON_CHAKRAM:
				r.disc = DISC_WINDUP
				r.disc_t = 0
				r.disc_dir = dir
				r.disc_vy = vd
				r.disc_spent = 0
				r.disc_x = r.x
				r.disc_y = r.y
			r.dash_ticks = w[0]
			r.dash_dir = dir
			r.dash_vy = vd
			r.facing = dir
			r.dash_cd = w[1]
			r.atk = w[2]
			r.ev_dash = s.tick

	if SimInput.wants_ability(input) and t.abilities_on != 0 and r.stun == 0 and r.ab_cd == 0:
		_use_ability(s, t, r)


static func _use_ability(s: MatchState, t: SimTunables, r: RiderState) -> void:
	match r.ability:
		ABILITY_BLINK:
			# Teleport the dash's distance the way you face; speed is kept.
			r.blink_x = r.x
			r.blink_y = r.y
			r.x = SimConst.wrap_x(r.x + r.facing * t.blink_dist)
			r.ab_cd = t.blink_cd
		ABILITY_SHRINK:
			var hh := half_h(r, t)
			r.ab_ticks = t.shrink_ticks
			if r.grounded != 0:
				r.y += hh - half_h(r, t)  # keep your feet where they were
			r.ab_cd = t.shrink_cd
		ABILITY_SHIELD:
			r.ab_ticks = t.shield_ticks
			r.ab_cd = t.shield_cd
	r.ev_ability = s.tick


# ---------------------------------------------------------------- movement

static func _move(s: MatchState, t: SimTunables, r: RiderState) -> void:
	if r.lives <= 0:
		return
	var hh := half_h(r, t)
	var prev_bottom := r.y + hh
	var dashing := r.dash_ticks > 0
	var top := max_speed(r, t)

	if dashing:
		if r.dash_vy != 0:  # 45 degrees: same distance, split over both axes
			var d := t.dash_speed * DIAG_NUM / 256
			r.vx = r.dash_dir * d
			r.vy = r.dash_vy * d
		else:
			r.vx = r.dash_dir * t.dash_speed
			r.vy = 0
	else:
		r.vy += t.gravity
		if r.grabbed != 0:
			r.vy += t.grab_pull  # the hand drags you down
			r.vx -= r.vx / maxi(1, t.grab_hold_vx_div)
		if r.grounded != 0:
			if t.ground_friction_div > 0:
				r.vx -= r.vx / t.ground_friction_div
			if absi(r.vx) < SimConst.FRICTION_SNAP:
				r.vx = 0
		elif t.air_drag_div > 0:
			r.vx -= r.vx / t.air_drag_div
		r.vx = clampi(r.vx, -top, top)
		r.vy = clampi(r.vy, -t.max_rise, t.max_fall)

	r.x = SimConst.wrap_x(r.x + r.vx)
	r.y += r.vy

	if dashing:
		r.dash_ticks -= 1
		if r.dash_ticks == 0:
			r.vx = clampi(r.vx, -top, top)
			r.vy = clampi(r.vy, -t.max_rise, t.max_fall)

	# Ceiling: reflect upward speed downward. Over-flapping slams you back down.
	if r.y - hh < SimConst.CEILING_Y:
		r.y = SimConst.CEILING_Y + hh
		if r.vy < 0:
			r.vy = -r.vy * t.ceiling_restitution_pct / 100
			# Ceiling daze: no control for a moment (you fall), and you lose any clash.
			r.dazed = t.ceiling_daze
			r.dash_ticks = 0
			if r.dazed > 0:
				r.atk = 0
			r.ev_ceiling = s.tick

	# Landing (one-way surfaces, only while moving down or level).
	r.grounded = 0
	if r.vy >= 0 and r.grabbed == 0:  # a held rider is dragged through ledges
		var surf := _landing_surface(s, t, r, prev_bottom, r.y + hh)
		if surf != NO_SURFACE:
			r.y = surf - hh
			r.vy = 0
			r.grounded = 1
			r.dazed = 0  # the ceiling daze lasts until you land


static func _landing_surface(s: MatchState, t: SimTunables, r: RiderState, prev_bottom: int, bottom: int) -> int:
	var best := NO_SURFACE
	if s.ground_solid() and prev_bottom <= s.ground_top and bottom >= s.ground_top:
		best = s.ground_top
	var hw := half_w(r, t)
	for ledge in SimConst.LEDGES:
		var left: int = ledge[0]
		var right: int = ledge[1]
		var top: int = ledge[2]
		if top >= s.lava_y:
			continue  # submerged
		if prev_bottom > top or bottom < top:
			continue
		var half := (right - left) / 2
		if absi(SimConst.wrap_delta(left + half - r.x)) >= half + hw:
			continue
		best = mini(best, top)
	return best


# ---------------------------------------------------------------- joust

static func _collide(s: MatchState, t: SimTunables) -> void:
	var a := s.riders[0]
	var b := s.riders[1]
	if a.lives <= 0 or b.lives <= 0:
		return
	var dx := SimConst.wrap_delta(b.x - a.x)
	var dy := b.y - a.y
	var sx := _contact_side(a, b, dx)  # +1: b is to the right of a
	# Axe swings first: the arc reaches past the body and hits whatever the heights.
	var a_arc := _arc_hits(t, a, b)
	var b_arc := _arc_hits(t, b, a)
	if a_arc and b_arc:  # both swing into each other: the direction decides, or they clang
		var d := _attack_duel(t, a, b)
		if d == 0:
			a.atk = 0
			b.atk = 0
			_bounce(s, t, a, b, sx, dx, dy)
		else:
			_strike(s, t, a, b, a if d > 0 else b, b if d > 0 else a, sx, dx, dy, false)
		return
	# An axe swing meeting an attack coming at it: a lance dashing or a sword swinging.
	for side in 2:
		var x := a if side == 0 else b  # the axe
		var y := b if side == 0 else a
		if not (a_arc if side == 0 else b_arc):
			continue
		var ys := -sx if side == 0 else sx  # the side the axe is on, seen from y
		if not (_lance_meets(t, y, ys, dx) or _blade_meets(t, y, ys, dx)):
			_strike(s, t, a, b, x, y, sx, dx, dy)
			return
		var d := _attack_duel(t, x, y)
		if d > 0:  # the axe's direction beats theirs: through a parry too
			_strike(s, t, a, b, x, y, sx, dx, dy, false)
			return
		if d == 0:
			if y.weapon == WEAPON_SWORD:
				_strike(s, t, a, b, x, y, sx, dx, dy)  # a sword meets it: the parry
			else:
				a.atk = 0  # a lance meets it: they clang
				b.atk = 0
				_bounce(s, t, a, b, sx, dx, dy)
			return
		# Their direction beats the axe's: the arc doesn't stop them; body contact decides.
	if not _overlap(t, a, b, dx, dy):
		return
	if t.swing_to_hit != 0 and (a.weapon != WEAPON_LANCE or b.weapon != WEAPON_LANCE):
		_blade_clash(s, t, a, b, sx, dx, dy)
		return
	var diff := lance_tip_y(b, t) - lance_tip_y(a, t)  # > 0: b's lance is lower
	# Back hit: both face the same way, so the one behind rides lance-first into the
	# other's back. It wins whatever the heights - but only if its lance tip is level
	# with the victim's body (not passing over or under it). Otherwise: height.
	var a_wins := diff > 0
	var a_weak := weak(a)
	var b_weak := weak(b)
	if a_weak != b_weak:
		a_wins = b_weak  # dazed, held by the hand or staggered: loses whatever the heights
	elif is_back_hit(a, b, sx, t):
		a_wins = a.facing == sx  # a faces toward b: a is behind b
	elif absi(diff) <= t.equal_height_threshold:
		_bounce(s, t, a, b, sx, dx, dy)
		return
	elif t.height_needs_facing != 0 and not _faces(a if a_wins else b, sx if a_wins else -sx, dx, t):
		_bounce(s, t, a, b, sx, dx, dy)  # higher, but its weapon points away from them
		return
	var w := a if a_wins else b
	if not armed(w, t):  # an axe or sword only hits mid-swing: otherwise a bounce
		w.ev_noswing = s.tick
		_bounce(s, t, a, b, sx, dx, dy)
		return
	_strike(s, t, a, b, w, b if a_wins else a, sx, dx, dy)


## Body contact with an axe or sword in it (sim v11, user 2026-12-12: "lance v lance is now the
## only height checking"). No heights: a swing beats anyone not swinging, two swings clang,
## a lance hits an axe / sword that isn't swinging, and two idle blades bounce. A weak rider
## (dazed, held, staggered) loses to anyone who can hit. The winner must face the loser.
static func _blade_clash(s: MatchState, t: SimTunables, a: RiderState, b: RiderState, sx: int, dx: int, dy: int) -> void:
	var a_hit := armed(a, t)  # a lance, or a blade mid-swing
	var b_hit := armed(b, t)
	var a_swing := (a.weapon != WEAPON_LANCE and a_hit) or _lance_meets(t, a, sx, dx)
	var b_swing := (b.weapon != WEAPON_LANCE and b_hit) or _lance_meets(t, b, -sx, dx)
	var a_weak := weak(a)
	var b_weak := weak(b)
	var w: RiderState = null
	var parry := true
	if a_weak != b_weak:
		w = b if a_weak else a
		if not armed(w, t):
			w.ev_noswing = s.tick
			w = null
	elif a_swing and b_swing:  # attack on attack: up / down beats level, otherwise a clang
		var d := _attack_duel(t, a, b)
		w = null if d == 0 else (a if d > 0 else b)
		parry = false
	elif a_swing:
		w = a
	elif b_swing:
		w = b
	elif a.weapon == WEAPON_LANCE:
		w = a  # b is an idle blade
	elif b.weapon == WEAPON_LANCE:
		w = b
	else:  # two idle blades
		a.ev_noswing = s.tick
		b.ev_noswing = s.tick
	if w != null and t.height_needs_facing != 0 and not _faces(w, sx if w == a else -sx, dx, t):
		w = null  # its weapon points away from them
	if w == null:
		_bounce(s, t, a, b, sx, dx, dy)
		return
	_strike(s, t, a, b, w, b if w == a else a, sx, dx, dy, parry)


## Two attacks meeting (sim v12, user 2026-12-12: "down slash can only be opposed by an up
## slash, up slash can only be opposed by a down slash; down or up vs right or left results
## in a hit for the down or up"). An up or down attack beats a level one; up vs down, level
## vs level, and two the same way clang. 1: a wins, -1: b wins, 0: clang.
static func _attack_duel(t: SimTunables, a: RiderState, b: RiderState) -> int:
	return _dir_duel(t, a.dash_vy, b.dash_vy)


static func _dir_duel(t: SimTunables, va: int, vb: int) -> int:
	if t.vertical_beats_level == 0:
		return 0
	if va != 0 and vb == 0:
		return 1
	if vb != 0 and va == 0:
		return -1
	return 0


## True if `r` is a sword swinging at the other rider (on side `side`).
static func _blade_meets(t: SimTunables, r: RiderState, side: int, dx: int) -> bool:
	return r.weapon == WEAPON_SWORD and armed(r, t) and _faces(r, side, dx, t)


## True if `r` is a lance dashing at the other rider (on side `side`) and lance_dash_clashes
## is on: it meets a blade's swing head-on (a clang) instead of being cut down.
static func _lance_meets(t: SimTunables, r: RiderState, side: int, dx: int) -> bool:
	return t.lance_dash_clashes != 0 and t.swing_to_hit != 0 and r.weapon == WEAPON_LANCE \
		and r.dash_ticks > 0 and _faces(r, side, dx, t)


## True if `r` can win a clash: the lance always; the axe and sword only while swinging
## (dashing, or the swing / parry still running), when swing_to_hit is on (sim v10).
static func armed(r: RiderState, t: SimTunables) -> bool:
	return r.weapon == WEAPON_LANCE or t.swing_to_hit == 0 or r.dash_ticks > 0 or r.atk > 0


## True if `r` faces the other rider, who is on side `side` (+1 right). Within
## facing_slack of straight above or below, either way counts.
static func _faces(r: RiderState, side: int, dx: int, t: SimTunables) -> bool:
	return r.facing == side or absi(dx) < t.facing_slack


static func _overlap(t: SimTunables, a: RiderState, b: RiderState, dx: int, dy: int) -> bool:
	return absi(dx) < half_w(a, t) + half_w(b, t) and absi(dy) < half_h(a, t) + half_h(b, t)


## True if `att`'s axe swing is live (past its wind-up), `tgt`'s centre is inside the swing's
## wedge, and its hitbox comes within axe_reach of the swinger's centre.
static func _arc_hits(t: SimTunables, att: RiderState, tgt: RiderState) -> bool:
	if att.weapon != WEAPON_AXE or att.atk <= 0 or att.atk > t.axe_swing_ticks - t.axe_windup:
		return false  # no swing, or still winding up
	var dx := SimConst.wrap_delta(tgt.x - att.x)
	var dy := tgt.y - att.y
	# The target's centre must be inside the swing's wedge: within acos(axe_arc_cos / 256)
	# of its direction (f = facing, tilted 45 degrees on an angled swing). Compared squared,
	# at 1/16 px so the products stay small: dot * 256 >= axe_arc_cos * |d| * |f|.
	var fx := att.facing
	var fy := att.dash_vy
	var qx := dx / 16
	var qy := dy / 16
	var dot := qx * fx + qy * fy
	if dot < 0:
		return false  # behind the swing
	var c := t.axe_arc_cos
	if dot * dot * 65536 < (qx * qx + qy * qy) * (fx * fx + fy * fy) * c * c:
		return false  # outside the wedge (too far above or below it)
	var hw := half_w(tgt, t)
	var hh := half_h(tgt, t)
	var px := clampi(0, dx - hw, dx + hw)  # the target box's closest point to the swinger
	var py := clampi(0, dy - hh, dy + hh)
	return px * px + py * py <= t.axe_reach * t.axe_reach


## `winner` lands a blow on `loser` (a lost clash or an axe swing). Defences in order:
## invulnerable (bounce), the Shield ability (blocks), a sword's parry from the front
## (turns it back, staggering the attacker), the temporary-shield pickup (absorbs the
## damage, not the knockback). Otherwise the loser drops a tier.
## `parry` false: the winner's attack beat a sword's swing on direction, so no parry.
static func _strike(s: MatchState, t: SimTunables, a: RiderState, b: RiderState,
		winner: RiderState, loser: RiderState, sx: int, dx: int, dy: int, parry := true) -> void:
	var away := sx if winner == a else -sx  # pushes the loser away from the winner
	if loser.invuln > 0:
		if _overlap(t, a, b, dx, dy):
			_bounce(s, t, a, b, sx, dx, dy)
		return
	if shielded(loser):
		loser.ab_ticks = 0
		loser.ev_block = s.tick
		winner.atk = 0
		_bounce(s, t, a, b, sx, dx, dy)
		return
	if parry and loser.weapon == WEAPON_SWORD and loser.atk > 0 and loser.facing == -away and not weak(loser):
		# Parried: the attacker is thrown back and staggered; the sword can strike again now.
		loser.atk = 0
		loser.dash_ticks = 0
		loser.dash_cd = 0
		loser.vx = away * t.hit_winner_recoil_x
		loser.ev_parry = s.tick
		winner.stun = t.parry_stun
		winner.atk = 0
		winner.dash_ticks = 0
		winner.vx = -away * t.parry_knockback_x
		winner.vy = -t.hit_knockback_y / 2
		winner.grounded = 0
		_separate(t, a, b, sx, dx)
		return
	if loser.ward > 0:
		loser.ward = 0  # the temporary shield takes the hit instead of your armor
		loser.ev_ward = s.tick
	else:
		loser.lives -= 1
		loser.ev_hit = s.tick
	loser.invuln = t.hit_invuln
	loser.vx = away * t.hit_knockback_x
	loser.vy = -t.hit_knockback_y
	loser.dash_ticks = 0
	loser.atk = 0
	loser.dash_cd = maxi(loser.dash_cd, t.hit_dash_lock)  # no instant dash-out after a hit
	_drop_windup(loser)
	loser.grounded = 0
	winner.vx = -away * t.hit_winner_recoil_x
	winner.dash_ticks = 0
	winner.atk = 0
	_separate(t, a, b, sx, dx)


## True if the contact is a back hit: same facing, and the rider behind has its lance
## tip within the front rider's body height. `sx` = +1 when b is to the right of a.
static func is_back_hit(a: RiderState, b: RiderState, sx: int, t: SimTunables) -> bool:
	if t.back_hits == 0 or a.facing != b.facing:
		return false
	var behind := a if a.facing == sx else b
	var front := b if a.facing == sx else a
	return absi(lance_tip_y(behind, t) - front.y) <= half_h(front, t)


## Which side b is on. Exact overlap falls back to relative motion, then facing.
static func _contact_side(a: RiderState, b: RiderState, dx: int) -> int:
	if dx != 0:
		return signi(dx)
	var rel := a.vx - b.vx
	if rel != 0:
		return signi(rel)
	if a.facing != b.facing:
		return a.facing
	return 1


## Equal-height clash: both bounce apart, no damage. Angles come from closing
## speed and contact offset, so they vary but are fully deterministic.
static func _bounce(s: MatchState, t: SimTunables, a: RiderState, b: RiderState, sx: int, dx: int, dy: int) -> void:
	var closing := maxi(0, (a.vx - b.vx) * sx)
	var h := mini(t.bounce_base_x + closing / 2, t.max_speed_x)
	a.vx = -sx * h
	b.vx = sx * h
	var avg := (a.vy + b.vy) / 2
	var k := dy * t.bounce_offset_y / maxi(1, t.rider_h)  # dy > 0: b lower -> a up, b down
	a.vy = clampi(avg - k, -t.max_rise, t.max_fall)
	b.vy = clampi(avg + k, -t.max_rise, t.max_fall)
	a.dash_ticks = 0
	b.dash_ticks = 0
	a.grounded = 0
	b.grounded = 0
	s.ev_bounce = s.tick
	_separate(t, a, b, sx, dx)


static func _separate(t: SimTunables, a: RiderState, b: RiderState, sx: int, dx: int) -> void:
	var pen := half_w(a, t) + half_w(b, t) - absi(dx)
	if pen <= 0:
		return
	var push := pen / 2 + 1
	a.x = SimConst.wrap_x(a.x - sx * push)
	b.x = SimConst.wrap_x(b.x + sx * push)


# ---------------------------------------------------------------- chakram

## The thrown chakrams: wind-up, flight out, flight back, and what they touch. Both move
## before either hits, and both hits are decided before either lands, so P1 and P2 are equal.
static func _discs(s: MatchState, t: SimTunables) -> void:
	var a := s.riders[0]
	var b := s.riders[1]
	if a.disc == DISC_HELD and b.disc == DISC_HELD:
		return
	_disc_move(s, t, a)
	_disc_move(s, t, b)
	# Chakram on chakram: the directions decide, like any two attacks; otherwise both go back.
	if disc_live(a) and disc_live(b):
		var dx := SimConst.wrap_delta(b.disc_x - a.disc_x)
		if absi(dx) < t.chakram_size and absi(b.disc_y - a.disc_y) < t.chakram_size:
			var d := _dir_duel(t, _disc_tilt(a), _disc_tilt(b))
			if d <= 0:
				_disc_knock(s, a)
			if d >= 0:
				_disc_knock(s, b)
	var hit_b := _disc_touches(t, a, b)
	var hit_a := _disc_touches(t, b, a)
	if hit_b:
		_disc_strike(s, t, a, b)
	if hit_a:
		_disc_strike(s, t, b, a)


## In the air and able to hurt.
static func disc_live(r: RiderState) -> bool:
	return r.disc >= DISC_OUT and r.disc_spent == 0


## Its attack direction: the throw's tilt on the way out; on the way back it counts as level.
static func _disc_tilt(r: RiderState) -> int:
	return r.disc_vy if r.disc == DISC_OUT else 0


static func _disc_move(s: MatchState, t: SimTunables, r: RiderState) -> void:
	if r.disc == DISC_HELD:
		return
	r.disc_t += 1
	if r.disc == DISC_WINDUP:
		r.disc_x = r.x
		r.disc_y = r.y
		if r.lives <= 0 or weak(r):
			r.disc = DISC_HELD  # dazed or grabbed before it left the hand
		elif r.disc_t >= t.chakram_windup:
			r.disc = DISC_OUT
		return
	if r.lives <= 0:
		r.disc = DISC_HELD
		return
	if r.disc == DISC_OUT:
		var v := t.chakram_speed if r.disc_vy == 0 else t.chakram_speed * DIAG_NUM / 256
		r.disc_x = SimConst.wrap_x(r.disc_x + r.disc_dir * v)
		r.disc_y += r.disc_vy * v
		var half := t.chakram_size / 2
		var low := s.ground_top if s.ground_solid() else s.lava_y
		if r.disc_y < SimConst.CEILING_Y + half or r.disc_y > low - half:
			r.disc_y = clampi(r.disc_y, SimConst.CEILING_Y + half, low - half)
			r.disc = DISC_BACK  # off the ceiling, the ground or the lava
		elif r.disc_t >= t.chakram_windup + t.chakram_out_ticks:
			r.disc = DISC_BACK
		return
	# Back: straight for its thrower, wherever they are now.
	var dx := SimConst.wrap_delta(r.x - r.disc_x)
	var dy := r.y - r.disc_y
	var hi := maxi(absi(dx), absi(dy))
	var dist := hi + mini(absi(dx), absi(dy)) * 3 / 8  # the length, near enough, without a root
	if dist <= t.chakram_return_speed + t.rider_w / 4 or r.disc_t >= t.chakram_max_ticks:
		r.disc = DISC_HELD
		r.disc_x = r.x
		r.disc_y = r.y
		r.ev_catch = s.tick
		return
	r.disc_x = SimConst.wrap_x(r.disc_x + dx * t.chakram_return_speed / dist)
	r.disc_y += dy * t.chakram_return_speed / dist


static func _disc_touches(t: SimTunables, att: RiderState, tgt: RiderState) -> bool:
	if not disc_live(att) or tgt.lives <= 0 or tgt.invuln > 0:
		return false
	var h := t.chakram_size / 2
	return absi(SimConst.wrap_delta(tgt.x - att.disc_x)) < half_w(tgt, t) + h \
		and absi(tgt.y - att.disc_y) < half_h(tgt, t) + h


## Knocked away or used up: harmless, on its way back.
static func _disc_knock(s: MatchState, r: RiderState) -> void:
	r.disc = DISC_BACK
	r.disc_spent = 1
	r.ev_knock = s.tick


## Attacking in a way that can meet a chakram: dashing, or a swing past its wind-up.
static func _swinging(t: SimTunables, r: RiderState) -> bool:
	if r.dash_ticks > 0:
		return true
	if r.weapon == WEAPON_AXE:
		return r.atk > 0 and r.atk <= t.axe_swing_ticks - t.axe_windup
	return r.weapon == WEAPON_SWORD and r.atk > 0


## `att`'s chakram reaches `tgt`: attacked away, blocked, absorbed, or a hit.
static func _disc_strike(s: MatchState, t: SimTunables, att: RiderState, tgt: RiderState) -> void:
	var dx := SimConst.wrap_delta(tgt.x - att.disc_x)
	var away := att.disc_dir if att.disc == DISC_OUT else signi(SimConst.wrap_delta(att.x - att.disc_x))
	if away == 0:
		away = signi(dx) if dx != 0 else att.disc_dir
	if _swinging(t, tgt) and not weak(tgt) and tgt.facing == -away and _dir_duel(t, _disc_tilt(att), tgt.dash_vy) <= 0:
		_disc_knock(s, att)
		return
	att.disc = DISC_BACK
	att.disc_spent = 1
	if shielded(tgt):
		tgt.ab_ticks = 0
		tgt.ev_block = s.tick
		return
	if tgt.ward > 0:
		tgt.ward = 0
		tgt.ev_ward = s.tick
	else:
		tgt.lives -= 1
		tgt.ev_hit = s.tick
	tgt.invuln = t.hit_invuln
	tgt.vx = away * t.hit_knockback_x
	tgt.vy = -t.hit_knockback_y
	tgt.dash_ticks = 0
	tgt.atk = 0
	tgt.dash_cd = maxi(tgt.dash_cd, t.hit_dash_lock)
	tgt.grounded = 0
	_drop_windup(tgt)


## Hit before it left the hand: the throw is lost.
static func _drop_windup(r: RiderState) -> void:
	if r.disc == DISC_WINDUP:
		r.disc = DISC_HELD


# ---------------------------------------------------------------- lava & hand

static func _environment(s: MatchState, t: SimTunables, r: RiderState, idx: int) -> void:
	if r.lives <= 0:
		return
	var hh := half_h(r, t)
	var bottom := r.y + hh
	var safe := t.invuln_protects_env != 0 and r.invuln > 0

	if bottom > s.lava_y:
		if safe:
			r.y = s.lava_y - hh
			if r.vy > 0:
				r.vy = 0
			r.grounded = 1
			r.dazed = 0
		else:
			# Into the hazard (fell, burned on the sinking ground, or dragged under by the
			# hand): the match is lost. `grabbed` stays set so views know it was a drag.
			r.ev_lava = s.tick
			r.death_x = r.x
			r.lives = 0
			r.vx = 0
			r.vy = 0
			r.dash_ticks = 0
			return

	if r.grabbed != 0:
		if r.y < r.grab_y - t.grab_escape:
			r.grabbed = 0  # flapped free
			r.hand_timer = -t.grab_regrab_ticks
		return
	if r.hand_timer < 0:
		r.hand_timer += 1  # just escaped: the hand can't grab again yet
		return
	if hand_active(s, t) and bottom > s.lava_y - t.hand_zone:
		r.hand_timer += 1
		if r.hand_timer >= t.hand_delay:
			if safe:
				r.hand_timer = t.hand_delay
			else:
				# The hand reaches in from the side of the arena the rider is on, and holds.
				r.grabbed = 1
				r.grab_side = -1 if r.x < SimConst.ARENA_W / 2 else 1
				r.hand_timer = 0
				r.dash_ticks = 0
				r.atk = 0
				r.vy = mini(r.vy, 0)  # it catches you: your fall stops, then it pulls
				r.grab_y = r.y
				r.ev_grab = s.tick
				r.death_x = r.x
	else:
		r.hand_timer = 0


static func _lose_and_respawn(t: SimTunables, r: RiderState, idx: int, tick: int) -> void:
	r.lives -= 1
	r.hand_timer = 0
	r.dash_ticks = 0
	r.dazed = 0
	r.grabbed = 0
	r.vx = 0
	r.vy = 0
	r.grounded = 0
	if r.lives <= 0:
		return
	r.x = SimConst.RESPAWN_X[idx]
	r.y = SimConst.RESPAWN_Y
	r.facing = SimConst.SPAWN_FACING[idx]
	r.invuln = t.respawn_invuln
	r.ev_respawn = tick


# ---------------------------------------------------------------- bookkeeping

static func _tick_timers(t: SimTunables, r: RiderState) -> void:
	if r.invuln > 0:
		r.invuln -= 1
	if r.dash_cd > 0:
		r.dash_cd -= 1
	if r.atk > 0:
		r.atk -= 1
	if r.stun > 0:
		r.stun -= 1
	if r.ab_cd > 0:
		r.ab_cd -= 1
	if r.speed > 0:
		r.speed -= 1
	if r.ward > 0:
		r.ward -= 1
	if r.ab_ticks > 0:
		var hh := half_h(r, t)
		r.ab_ticks -= 1
		if r.ab_ticks == 0 and r.ability == ABILITY_SHRINK and r.lives > 0:
			# Back to full size: feet stay put on the ground; never through the ceiling.
			var full := half_h(r, t)
			if r.grounded != 0:
				r.y -= full - hh
			r.y = maxi(r.y, SimConst.CEILING_Y + full)


# ---------------------------------------------------------------- pickups

## One pickup at a time. It appears item_first ticks in, then item_gap after the last one
## was taken or faded, at a spot and of a kind picked by the match RNG. Touching it uses it
## at once; both riders touching it on the same tick both get it (fair).
static func _items(s: MatchState, t: SimTunables) -> void:
	if t.items_on == 0:
		return
	if s.item_kind == ITEM_NONE:
		if s.tick < s.item_next:
			return
		s.rng = SimRng.next(s.rng)
		var spot: Array = SimConst.ITEM_SPOTS[SimRng.pick(s.rng, SimConst.ITEM_SPOTS.size())]
		s.rng = SimRng.next(s.rng)
		var kind := 1 + SimRng.pick(s.rng, 2)
		if int(spot[1]) + t.item_size > s.lava_y - t.hand_zone:
			s.item_next = s.tick + 60  # that spot is under or near the hazard: try again later
			return
		s.item_kind = kind
		s.item_x = spot[0]
		s.item_y = spot[1]
		s.item_ticks = t.item_life
		s.ev_item = s.tick
		return
	var taken := false
	var hs := t.item_size / 2
	for r in s.riders:
		if r.lives <= 0:
			continue
		if absi(SimConst.wrap_delta(r.x - s.item_x)) < half_w(r, t) + hs and absi(r.y - s.item_y) < half_h(r, t) + hs:
			taken = true
			r.ev_pickup = s.tick
			r.pickup_kind = s.item_kind
			match s.item_kind:
				ITEM_SPEED:
					r.speed = t.speed_ticks
				ITEM_WARD:
					r.ward = t.ward_ticks
	s.item_ticks -= 1
	if taken or s.item_ticks <= 0:
		s.item_kind = ITEM_NONE
		s.item_next = s.tick + t.item_gap


static func _check_end(s: MatchState, t: SimTunables) -> void:
	var out0 := s.riders[0].lives <= 0
	var out1 := s.riders[1].lives <= 0
	if out0 and out1:
		s.result = MatchState.RESULT_DRAW
	elif out0:
		s.result = MatchState.RESULT_P2
	elif out1:
		s.result = MatchState.RESULT_P1
	elif s.tick + 1 >= t.hard_cap_tick:
		var l0 := s.riders[0].lives
		var l1 := s.riders[1].lives
		if l0 > l1:
			s.result = MatchState.RESULT_P1
		elif l1 > l0:
			s.result = MatchState.RESULT_P2
		else:
			s.result = MatchState.RESULT_DRAW
	if s.result != MatchState.RESULT_NONE:
		s.phase = MatchState.Phase.ENDED
