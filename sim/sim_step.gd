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
	_environment(s, t, s.riders[0], 0)
	_environment(s, t, s.riders[1], 1)
	_tick_timers(s.riders[0])
	_tick_timers(s.riders[1])
	_check_end(s, t)
	s.tick += 1


static func lance_tip_y(r: RiderState, t: SimTunables) -> int:
	return r.y + t.lance_tip_offset_y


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
			r.vx = clampi(r.vx, -t.max_speed_x, t.max_speed_x)
		else:
			fd = 0
	if fd != 0:
		r.facing = fd
		r.vy -= t.flap_impulse_y
		if r.vx == 0 or signi(r.vx) == fd:
			r.vx += fd * t.flap_push_x
		elif absi(r.vx) <= t.reverse_brake_x:
			r.vx = 0
		else:
			r.vx -= signi(r.vx) * t.reverse_brake_x
		r.grounded = 0
		r.ev_flap = s.tick

	if dd != 0 and r.dash_ticks == 0 and r.dash_cd == 0 and t.dash_ticks > 0:
		r.dash_ticks = t.dash_ticks
		r.dash_dir = dd
		r.facing = dd
		r.dash_cd = t.dash_cooldown
		r.ev_dash = s.tick


# ---------------------------------------------------------------- movement

static func _move(s: MatchState, t: SimTunables, r: RiderState) -> void:
	if r.lives <= 0:
		return
	var hh := t.rider_h / 2
	var prev_bottom := r.y + hh
	var dashing := r.dash_ticks > 0

	if dashing:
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
		r.vx = clampi(r.vx, -t.max_speed_x, t.max_speed_x)
		r.vy = clampi(r.vy, -t.max_rise, t.max_fall)

	r.x = SimConst.wrap_x(r.x + r.vx)
	r.y += r.vy

	if dashing:
		r.dash_ticks -= 1
		if r.dash_ticks == 0:
			r.vx = clampi(r.vx, -t.max_speed_x, t.max_speed_x)

	# Ceiling: reflect upward speed downward. Over-flapping slams you back down.
	if r.y - hh < SimConst.CEILING_Y:
		r.y = SimConst.CEILING_Y + hh
		if r.vy < 0:
			r.vy = -r.vy * t.ceiling_restitution_pct / 100
			# Ceiling daze: no control for a moment (you fall), and you lose any clash.
			r.dazed = t.ceiling_daze
			r.dash_ticks = 0
			r.ev_ceiling = s.tick

	# Landing (one-way surfaces, only while moving down or level).
	r.grounded = 0
	if r.vy >= 0 and r.grabbed == 0:  # a held rider is dragged through ledges
		var top := _landing_surface(s, t, r, prev_bottom, r.y + hh)
		if top != NO_SURFACE:
			r.y = top - hh
			r.vy = 0
			r.grounded = 1
			r.dazed = 0  # the ceiling daze lasts until you land


static func _landing_surface(s: MatchState, t: SimTunables, r: RiderState, prev_bottom: int, bottom: int) -> int:
	var best := NO_SURFACE
	if s.ground_solid() and prev_bottom <= s.ground_top and bottom >= s.ground_top:
		best = s.ground_top
	var hw := t.rider_w / 2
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
	if absi(dx) >= t.rider_w or absi(dy) >= t.rider_h:
		return
	var sx := _contact_side(a, b, dx)  # +1: b is to the right of a
	var diff := lance_tip_y(b, t) - lance_tip_y(a, t)  # > 0: b's lance is lower
	# Back hit: both face the same way, so the one behind rides lance-first into the
	# other's back. It wins whatever the heights - but only if its lance tip is level
	# with the victim's body (not passing over or under it). Otherwise: height.
	var a_wins := diff > 0
	var a_weak := a.dazed > 0 or a.grabbed != 0
	var b_weak := b.dazed > 0 or b.grabbed != 0
	if a_weak != b_weak:
		a_wins = b_weak  # dazed off the ceiling or held by the hand: loses whatever the heights
	elif is_back_hit(a, b, sx, t):
		a_wins = a.facing == sx  # a faces toward b: a is behind b
	elif absi(diff) <= t.equal_height_threshold:
		_bounce(s, t, a, b, sx, dx, dy)
		return
	var loser: RiderState = b if a_wins else a
	var winner: RiderState = a if a_wins else b
	if loser.invuln > 0:
		_bounce(s, t, a, b, sx, dx, dy)
		return
	var away := sx if a_wins else -sx  # pushes the loser away from the winner
	loser.lives -= 1
	loser.invuln = t.hit_invuln
	loser.vx = away * t.hit_knockback_x
	loser.vy = -t.hit_knockback_y
	loser.dash_ticks = 0
	loser.dash_cd = maxi(loser.dash_cd, t.hit_dash_lock)  # no instant dash-out after a hit
	loser.grounded = 0
	loser.ev_hit = s.tick
	winner.vx = -away * t.hit_winner_recoil_x
	winner.dash_ticks = 0
	_separate(t, a, b, sx, dx)


## True if the contact is a back hit: same facing, and the rider behind has its lance
## tip within the front rider's body height. `sx` = +1 when b is to the right of a.
static func is_back_hit(a: RiderState, b: RiderState, sx: int, t: SimTunables) -> bool:
	if t.back_hits == 0 or a.facing != b.facing:
		return false
	var behind := a if a.facing == sx else b
	var front := b if a.facing == sx else a
	return absi(lance_tip_y(behind, t) - front.y) <= t.rider_h / 2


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
	var pen := t.rider_w - absi(dx)
	if pen <= 0:
		return
	var push := pen / 2 + 1
	a.x = SimConst.wrap_x(a.x - sx * push)
	b.x = SimConst.wrap_x(b.x + sx * push)


# ---------------------------------------------------------------- lava & hand

static func _environment(s: MatchState, t: SimTunables, r: RiderState, idx: int) -> void:
	if r.lives <= 0:
		return
	var hh := t.rider_h / 2
	var bottom := r.y + hh
	var shielded := t.invuln_protects_env != 0 and r.invuln > 0

	if bottom > s.lava_y:
		if shielded:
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
			if shielded:
				r.hand_timer = t.hand_delay
			else:
				# The hand reaches in from the side of the arena the rider is on, and holds.
				r.grabbed = 1
				r.grab_side = -1 if r.x < SimConst.ARENA_W / 2 else 1
				r.hand_timer = 0
				r.dash_ticks = 0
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

static func _tick_timers(r: RiderState) -> void:
	if r.invuln > 0:
		r.invuln -= 1
	if r.dash_cd > 0:
		r.dash_cd -= 1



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
