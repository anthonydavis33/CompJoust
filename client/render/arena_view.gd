class_name ArenaView
extends Node2D
## Draws the arena (background, ledges, ground, lava, troll hands) and owns the
## rider views and effects. Read-only view of game.state.

const W := 640.0
const H := 360.0
const PX := 1.0 / SimConst.SUB
const COL_BG := Color(0.06, 0.06, 0.12)
const COL_LEDGE := Color(0.46, 0.38, 0.30)
const COL_LEDGE_TOP := Color(0.70, 0.60, 0.45)
const COL_GROUND := Color(0.36, 0.30, 0.24)
const COL_LAVA := Color(0.95, 0.32, 0.05)
const COL_LAVA_HI := Color(1.0, 0.75, 0.2)
const COL_HAND := Color(0.30, 0.42, 0.22)
const COL_HAND_WARN := Color(0.85, 0.15, 0.1)
## Readability rule: cosmetic backgrounds are always drawn dimmed so riders pop.
const BG_DIM := Color(0.45, 0.45, 0.52)

var game: Game
var rider_views: Array[RiderView] = []  ## [p1, p1 wrap ghost, p2, p2 wrap ghost]
var fx: FxView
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

	# Lava with a gentle surface wobble (visual only; the sim surface is flat).
	var pts := PackedVector2Array()
	pts.append(Vector2(0, H))
	var x := 0.0
	while x <= W:
		pts.append(Vector2(x, lava_y + sin(x * 0.08 + _time * 3.0) * 1.2))
		x += 8.0
	pts.append(Vector2(W, H))
	draw_colored_polygon(pts, COL_LAVA)
	draw_polyline(pts.slice(1, pts.size() - 1), COL_LAVA_HI, 1.0)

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

	if SimStep.hand_active(s, t):
		_draw_zone_line(lava_y - t.hand_zone * PX)
		for p in 2:
			_draw_hand_for(s, t, p, lava_y)


func _draw_zone_line(y: float) -> void:
	var x := 0.0
	while x < W:
		draw_line(Vector2(x, y), Vector2(x + 6, y), Color(1, 0.2, 0.1, 0.45), 1.0)
		x += 12.0


func _draw_hand_for(s: MatchState, t: SimTunables, p: int, lava_y: float) -> void:
	var r := s.riders[p]
	var last := game.view_tick() - 1
	var grab_age := last - r.ev_grab
	if r.ev_grab >= 0 and grab_age < 40:
		# Grab animation: a big closed fist rising then sinking at the grab spot.
		var k := 1.0 - absf(grab_age - 12.0) / 28.0
		_draw_hand(r.death_x * PX, lava_y, 20.0 + 50.0 * maxf(k, 0.0), true, COL_HAND_WARN)
		return
	if r.lives <= 0 or r.hand_timer <= 0 or game.is_over():
		return
	var f := clampf(float(r.hand_timer) / maxf(1.0, t.hand_delay), 0.0, 1.0)
	var col := COL_HAND.lerp(COL_HAND_WARN, f)
	_draw_hand(game.render_pos(p).x, lava_y, 6.0 + f * (t.hand_zone * PX - 6.0), false, col)


func _draw_hand(cx: float, base_y: float, height: float, closed: bool, col: Color) -> void:
	var top := base_y - height
	draw_rect(Rect2(cx - 7, top + 6, 14, height - 6), col)  # arm/palm
	if closed:
		draw_rect(Rect2(cx - 9, top, 18, 10), col.lightened(0.15))
		return
	for i in 4:
		var fx0 := cx - 7 + i * 4.0
		draw_rect(Rect2(fx0, top, 2.5, 8), col.lightened(0.15))  # fingers
	draw_rect(Rect2(cx + 7, top + 6, 3, 6), col.lightened(0.15))  # thumb
