class_name ArenaView
extends Node2D
## Draws the arena (background, ledges, ground, death floor and hands via DeathFloor) and owns the
## rider views and effects. Read-only view of game.state.

const W := 640.0
const H := 360.0
const PX := 1.0 / SimConst.SUB
const COL_BG := Color(0.06, 0.06, 0.12)
const COL_LEDGE := Color(0.46, 0.38, 0.30)
const COL_LEDGE_TOP := Color(0.70, 0.60, 0.45)
const COL_GROUND := Color(0.36, 0.30, 0.24)
## Readability rule: cosmetic backgrounds are always drawn dimmed so riders pop.
const BG_DIM := Color(0.45, 0.45, 0.52)

var game: Game
var rider_views: Array[RiderView] = []  ## [p1, p1 wrap ghost, p2, p2 wrap ghost]
var fx: FxView
var hand_front: HandFrontView
var trails: TrailView
var victory_back: VictoryView
var intro: IntroView
var victory_front: VictoryView
var _time := 0.0


func _ready() -> void:
	trails = TrailView.new()
	trails.game = game
	trails.arena = self
	add_child(trails)  # before the riders: trails draw behind them
	intro = IntroView.new()
	intro.game = game
	add_child(intro)
	victory_back = VictoryView.new()
	victory_back.game = game
	victory_back.arena = self
	add_child(victory_back)
	for i in 4:
		var v := RiderView.new()
		v.player = i / 2
		add_child(v)
		rider_views.append(v)
	hand_front = HandFrontView.new()
	hand_front.arena = self
	add_child(hand_front)  # after the riders: the hand closes over them
	fx = FxView.new()
	fx.game = game
	add_child(fx)
	victory_front = VictoryView.new()
	victory_front.game = game
	victory_front.arena = self
	victory_front.front = true
	add_child(victory_front)


func _process(delta: float) -> void:
	_time += delta


func refresh() -> void:
	for p in 2:
		var pos := game.render_pos(p)
		var main := rider_views[p * 2]
		var ghost := rider_views[p * 2 + 1]
		var r := game.state.riders[p]
		main.position = pos
		main.visible = true
		main.outline = game.enemy_outlined(p)
		ghost.outline = main.outline
		main.show_frame(r, game.view_tick(), game.tunables)
		var near_edge := pos.x < 30.0 or pos.x > W - 30.0
		ghost.visible = near_edge
		if near_edge:
			ghost.position = Vector2(pos.x + (W if pos.x < W * 0.5 else -W), pos.y)
			ghost.show_frame(r, game.view_tick(), game.tunables)
	_apply_victory()
	_update_arms(game.state, game.tunables)
	hand_front.size = Vector2(W, game.state.lava_y * PX)
	hand_front.queue_redraw()
	fx.queue_redraw()
	trails.queue_redraw()
	victory_back.queue_redraw()
	intro.queue_redraw()
	victory_front.queue_redraw()
	queue_redraw()


## Match-end sequence: loser blinks then vanishes (VictoryView shatters it), winner
## hovers, camera zooms in on the winner and shakes on the shatter. Visual only.
func _apply_victory() -> void:
	if game.in_intro():
		var it := game.intro_time()
		for p in 2:
			rider_views[p * 2].position.y += IntroView.bob(it, p)
			rider_views[p * 2].modulate = Color.WHITE  # no spawn-invulnerability flicker in the showcase
		_apply_camera(IntroView.camera(game, it))
		return
	if not game.is_over():
		scale = Vector2.ONE
		position = Vector2.ZERO
		return
	var t := game.post_time()
	var w := VictoryView.winner(game.state)
	if w >= 0:
		rider_views[w * 2].position.y += VictoryView.bob(t)
		rider_views[w * 2].modulate = Color.WHITE
	for p in VictoryView.losers(game.state):
		var main := rider_views[p * 2]
		var m: Variant = VictoryView.blink_modulate(t)
		main.visible = m != null
		rider_views[p * 2 + 1].visible = false
		if m != null:
			main.position = VictoryView.loser_pos(game, p, t)
			main.modulate = m
	_apply_camera(VictoryView.camera(game, t))


func _apply_camera(cam: Dictionary) -> void:
	var z: float = cam["zoom"]
	var c: Vector2 = cam["center"]
	var half := Vector2(W, H) / (2.0 * z)
	c = Vector2(clampf(c.x, half.x, W - half.x), clampf(c.y, half.y, H - half.y))
	scale = Vector2(z, z)
	position = Vector2(W, H) * 0.5 - c * z + cam["shake"]


## The main (non-ghost) view of player p.
func rider_view(p: int) -> RiderView:
	return rider_views[p * 2] if p * 2 < rider_views.size() else null


func _draw() -> void:
	var s := game.state
	var t := game.tunables
	var bg := Cosmetics.item(-1, "background")
	var bg_tex := Cosmetics.tex(bg, "background.png")
	if bg_tex != null:
		draw_texture_rect(bg_tex, Rect2(0, 0, W, H), false, BG_DIM)
	else:
		draw_rect(Rect2(0, 0, W, H), COL_BG)
	ArenaAmbient.draw(self, bg, _time)
	draw_rect(Rect2(0, 0, W, 2), Color(0.55, 0.55, 0.65))

	var lava_y := s.lava_y * PX
	var plat := Cosmetics.item(-1, "platform")
	var plat_tex := Cosmetics.tex(plat, "platform.png")
	var nvar: int = plat.get("variants", 1)
	for li in SimConst.LEDGES.size():
		var ledge: Array = SimConst.LEDGES[li]
		var top: int = ledge[2]
		if top >= s.lava_y:
			continue
		var x0: float = ledge[0] * PX
		var x1: float = ledge[1] * PX
		if plat_tex != null:
			# Art is authored 1:1 at the ledge width; its walkable top row sits on the ledge top.
			var sy: float = plat.get("surface_y", 0)
			var ptex := plat_tex
			if nvar > 1 and li % nvar > 0:  # each ledge gets its own variant
				ptex = Cosmetics.tex(plat, "platform_%d.png" % (li % nvar))
				if ptex == null:
					ptex = plat_tex
			var pw := float(ptex.get_width())
			draw_texture(ptex, Vector2(round((x0 + x1 - pw) * 0.5), top * PX - sy))
		else:
			draw_rect(Rect2(x0, top * PX, x1 - x0, SimConst.LEDGE_THICKNESS * PX), COL_LEDGE)
			draw_rect(Rect2(x0, top * PX, x1 - x0, 1), COL_LEDGE_TOP)

	# The hands' arms first: the floor drawn over them hides what is still under the surface.
	# Fingers folded round behind a held rider (the rest of the hand is HandFrontView's).
	for p in 2:
		if arm_on[p]:
			DeathFloor.draw_limb(self, arm_base[p], arm_tip[p], arm_fold[p], arm_f[p], DeathFloor.BACK, arm_side[p])
	var hands_on := SimStep.hand_active(s, t)
	# The death floor (lava, or the background's own theme), then the ground above it.
	DeathFloor.draw_floor(self, lava_y, _time, W, H)
	_draw_hand_surface(s, lava_y)

	# Ground slab: only the part above the lava is drawn, so it visibly sinks in.
	var gt := s.ground_top * PX
	if gt < lava_y:
		var gr := Cosmetics.item(-1, "ground")
		var gtex := Cosmetics.tex(gr, "ground.png")
		if gtex != null:
			# Walkable top row on ground_top; only the part above the lava is drawn.
			var sy: float = gr.get("surface_y", 0)
			var vis_h := minf(lava_y - gt + 2.0 + sy, float(gtex.get_height()))
			var gx := 0.0
			while gx < W:
				draw_texture_rect_region(gtex, Rect2(gx, gt - sy, gtex.get_width(), vis_h),
					Rect2(0, 0, gtex.get_width(), vis_h))
				gx += gtex.get_width()
		else:
			draw_rect(Rect2(0, gt, W, lava_y - gt + 2), COL_GROUND)
			draw_rect(Rect2(0, gt, W, 1), COL_LEDGE_TOP)

	if hands_on:
		DeathFloor.draw_zone_line(self, lava_y - t.hand_zone * PX, W)


## Where the hand's arm leaves the floor for player p: on the side of the arena they are
## on (the side it holds them from, once grabbed), a little off to that side.
func _hand_base(r: RiderState, pos: Vector2, lava_y: float) -> Vector2:
	var side := r.grab_side if r.grabbed != 0 else (-1 if pos.x < W * 0.5 else 1)
	return Vector2(pos.x + side * 26.0, lava_y + 4.0)


## Each hand's look (view only, the sim just says reaching / holding): it bursts out of the
## floor with a splash and reaches, open, in front of the rider; on the grab it closes in 3
## frames, fingers curling round behind the rider; once let go (escape, or the rider left its
## reach) it opens again, waits a beat and sinks, with a splash going up where it goes under.
## Worked out once a frame in refresh(); drawn here (fingers behind) and by HandFrontView.
const ARM_NONE := 0
const ARM_REACH := 1
const ARM_HOLD := 2
const ARM_SINK := 3
const ARM_SINK_TICKS := 26
const FOLD_TICKS := 3  ## ticks per closing / opening frame
var arm_on := [false, false]
var arm_base := [Vector2.ZERO, Vector2.ZERO]
var arm_tip := [Vector2.ZERO, Vector2.ZERO]
var arm_f := [0.0, 0.0]
var arm_fold := [0, 0]
var arm_side := [1, 1]
var _arm_mode := [ARM_NONE, ARM_NONE]
var _arm_hold_tip := [Vector2.ZERO, Vector2.ZERO]
var _arm_since := [0, 0]
var _splashes: Array = []  ## [surface point, direction, tick, seed, debris]
var _arm_tick := -1


func _update_arms(s: MatchState, t: SimTunables) -> void:
	var lava_y := s.lava_y * PX
	var hands_on := SimStep.hand_active(s, t)
	if s.tick < _arm_tick:  # a replay restarted or seeked back
		_arm_mode = [ARM_NONE, ARM_NONE]
		_splashes.clear()
	_arm_tick = s.tick
	for p in 2:
		var r := s.riders[p]
		var mode := ARM_NONE
		if hands_on and r.lives > 0 and not game.is_over():
			if r.grabbed != 0:
				mode = ARM_HOLD
			elif r.hand_timer > 0:
				mode = ARM_REACH
		var prev: int = _arm_mode[p]
		arm_on[p] = false
		if mode != ARM_NONE:
			var pos := game.render_pos(p)
			var feet := pos + Vector2(0, t.rider_h * PX * 0.5)
			var base := _hand_base(r, pos, lava_y)
			arm_side[p] = 1 if base.x > pos.x else -1
			var tip := Vector2.ZERO
			var f := 1.0
			var fold := 0
			if mode == ARM_REACH:
				f = clampf(float(r.hand_timer) / maxf(1.0, t.hand_delay), 0.0, 1.0)
				tip = base.lerp(feet, 0.2 + 0.8 * f)
			else:
				var hp := DeathFloor.hold_points(pos, t.rider_h * PX, r.grab_side, lava_y)
				tip = hp[1]
				base = hp[2]  # in line with the grip art's forearm
				fold = clampi(1 + (s.tick - r.ev_grab) / FOLD_TICKS, 1, 3)
			if prev == ARM_NONE or prev == ARM_SINK:
				_splashes.append([Vector2(base.x, lava_y), (feet - base).normalized(), s.tick, s.tick * 7 + p, true])
			_arm_mode[p] = mode
			_arm_since[p] = s.tick
			_set_arm(p, base, tip, f, fold)
			_arm_hold_tip[p] = tip
		elif prev == ARM_REACH or prev == ARM_HOLD:
			# Let go. If the rider is gone (dragged under, match over) the hand goes with them.
			var alive := r.lives > 0 and not game.is_over()
			_arm_mode[p] = ARM_SINK if alive else ARM_NONE
			_arm_since[p] = s.tick
			_arm_hold_tip[p] = arm_tip[p]
			arm_fold[p] = arm_fold[p] if prev == ARM_HOLD else 0
		if _arm_mode[p] == ARM_SINK:
			var age := s.tick - int(_arm_since[p])
			var base: Vector2 = arm_base[p]
			if age >= ARM_SINK_TICKS:
				_arm_mode[p] = ARM_NONE
				_splashes.append([Vector2(base.x, lava_y), Vector2.UP, s.tick, s.tick * 7 + p + 3, false])
			else:
				# Opens back up (reverse of the close), waits a beat, then goes down.
				var fold := maxi(0, int(arm_fold[p]) - age / FOLD_TICKS) if age < 3 * FOLD_TICKS else 0
				var k := clampf((age - 8.0) / (ARM_SINK_TICKS - 8.0), 0.0, 1.0)
				_set_arm(p, base, (_arm_hold_tip[p] as Vector2).lerp(base, k * k), float(arm_f[p]) * (1.0 - k), fold)


func _set_arm(p: int, base: Vector2, tip: Vector2, f: float, fold: int) -> void:
	arm_on[p] = true
	arm_base[p] = base
	arm_tip[p] = tip
	arm_f[p] = f
	arm_fold[p] = fold


## In front of the floor: ripples where an arm is in the water, and the splashes.
func _draw_hand_surface(s: MatchState, lava_y: float) -> void:
	for p in 2:
		if arm_on[p]:
			DeathFloor.draw_ripples(self, (arm_base[p] as Vector2).x, lava_y, float(arm_f[p]))
	var keep: Array = []
	for sp in _splashes:
		var age := s.tick - int(sp[2])
		if age <= DeathFloor.SPLASH_TICKS:
			DeathFloor.draw_splash(self, sp[0], sp[1], age, sp[3], sp[4])
			keep.append(sp)
	_splashes = keep
