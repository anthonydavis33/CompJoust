class_name IntroView
extends Node2D
## Client-only match-start sequence ("PLAYER 1 VS PLAYER 2"), driven by Game.intro_ticks.
## The sim has not started yet (tick 0), so nothing here can affect a match.
##
## Timeline (ticks):
##   0 .. P2_AT         letterbox in, camera close on P1, P1's name card slides in
##   P2_AT .. P2_HOLD   camera pans to P2, P2's name card slides in
##   VS_AT              camera pulls back to the whole arena, "VS" slams in
##   READY_AT           cards slide out, "READY..."
##   TOTAL              the match starts; Hud shows "JOUST!" for JOUST_TICKS sim ticks
##
## The look (rays, card band, slam) is the default style. A per-player "intro" cosmetic
## slot can later swap these, like death effects do for the shatter.

const TOTAL := 150
const P2_AT := 50
const PAN_TICKS := 15
const VS_AT := 100
const OUT_TICKS := 25
const READY_AT := 122
const ZOOM := 3.0
const LETTERBOX := 34.0
const JOUST_TICKS := 45

var game: Game


## Which rider the camera is showing off at intro time t (-1 = both).
static func focus(t: float) -> int:
	if t < P2_AT + PAN_TICKS * 0.5:
		return 0
	if t < VS_AT:
		return 1
	return -1


static func _ease(k: float) -> float:
	k = clampf(k, 0.0, 1.0)
	return k * k * (3.0 - 2.0 * k)


## Camera zoom/centre for the arena at intro time t (same shape as VictoryView.camera).
static func camera(g: Game, t: float) -> Dictionary:
	var p1 := g.render_pos(0) + Vector2(0, 6)
	var p2 := g.render_pos(1) + Vector2(0, 6)
	var mid := Vector2(ArenaView.W, ArenaView.H) * 0.5
	var drift := 0.15 * fmod(t, float(P2_AT)) / P2_AT  # slow push-in while holding a shot
	var z := ZOOM + drift
	var c := p1
	if t >= P2_AT:
		var k := _ease((t - P2_AT) / PAN_TICKS)
		c = p1.lerp(p2, k)
		z = ZOOM + (0.15 if k < 1.0 else drift)
	if t >= VS_AT:
		var k := _ease((t - VS_AT) / OUT_TICKS)
		c = p2.lerp(mid, k)
		z = lerpf(ZOOM + 0.15, 1.0, k)
	return {"zoom": z, "center": c, "shake": _vs_shake(t)}


static func _vs_shake(t: float) -> Vector2:
	var st := t - VS_AT
	if st < 0.0 or st >= 12.0:
		return Vector2.ZERO
	return Vector2(sin(st * 12.3), cos(st * 8.7)) * 4.0 * (1.0 - st / 12.0)


## Spotlight rays behind the rider being shown off (arena space, behind the riders).
func _draw() -> void:
	if not game.in_intro():
		return
	var t := game.intro_time()
	for p in 2:
		var w := _spot_weight(t, p)
		if w < 0.05:  # tiny rays are degenerate triangles: Godot refuses to triangulate them
			continue
		var at := game.render_pos(p)
		var col: Color = RiderView.COLORS[p]
		var rot := t * 0.02 * (1.0 if p == 0 else -1.0)
		for i in 14:
			var a0 := rot + TAU * i / 14.0
			var a1 := a0 + TAU / 36.0
			var r := 40.0 * w
			var c := Color(1, 0.9, 0.5, 0.14 * w) if i % 2 == 0 else Color(col, 0.16 * w)
			draw_colored_polygon(PackedVector2Array([at, at + Vector2(cos(a0), sin(a0)) * r,
				at + Vector2(cos(a1), sin(a1)) * r]), c)
		draw_circle(at, 16.0 * w, Color(col, 0.12 * w))


static func _spot_weight(t: float, p: int) -> float:
	var on := 0.0 if p == 0 else float(P2_AT)
	var off := float(P2_AT) + PAN_TICKS if p == 0 else float(VS_AT) + OUT_TICKS
	return clampf((t - on) / 10.0, 0.0, 1.0) * clampf((off - t) / 10.0, 0.0, 1.0)


## True until the camera is back on the whole arena (the HUD stays hidden until then).
static func hides_hud(t: float) -> bool:
	return t < VS_AT + OUT_TICKS


## Hover offset (y) for rider p while it is being shown off.
static func bob(t: float, p: int) -> float:
	return sin(t * 0.12 + p * 2.0) * 2.0 * _spot_weight(t, p)


# ---------------------------------------------------------------- screen space (drawn by Hud)

## Letterbox, name cards, VS and READY. `labels[p]` = [title, subtitle, detail].
static func draw_screen(ci: CanvasItem, font: Font, t: float, labels: Array) -> void:
	# Letterbox bars.
	var lb := LETTERBOX * (_ease(t / 10.0) - _ease((t - VS_AT) / 20.0))
	if lb > 0.0:
		ci.draw_rect(Rect2(0, 0, 640, lb), Color.BLACK)
		ci.draw_rect(Rect2(0, 360 - lb, 640, lb), Color.BLACK)
	# Flash on the first cut.
	if t < 8.0:
		ci.draw_rect(Rect2(0, 0, 640, 360), Color(1, 1, 1, 0.5 * (1.0 - t / 8.0)))
	_draw_card(ci, font, t, 0, labels[0])
	_draw_card(ci, font, t, 1, labels[1])
	_draw_vs(ci, font, t)
	var rt := t - READY_AT
	if rt >= 0.0:
		var a := clampf(rt / 6.0, 0.0, 1.0)
		var dots := ".".repeat(1 + int(rt / 9.0) % 3)
		_outlined(ci, font, Vector2(320, 226), "READY" + dots, 20, Color(1, 1, 1, a), a)


static func _draw_card(ci: CanvasItem, font: Font, t: float, p: int, label: Array) -> void:
	var enter := 4.0 if p == 0 else float(P2_AT) + 4.0
	var k_in := _ease((t - enter) / 12.0)
	var k_out := _ease((t - READY_AT) / 14.0)
	var k := k_in - k_out
	if k <= 0.0:
		return
	var col: Color = RiderView.COLORS[p]
	var right := p == 1
	var w := 260.0
	var y := LETTERBOX + 12.0  # top of the screen: riders stand low, the camera can't centre them
	var h := 50.0
	# Slide in from the player's side of the screen.
	var x0 := lerpf(-w - 30.0, 0.0, k) if not right else lerpf(640.0 + 30.0, 640.0 - w, k)
	var slant := 22.0
	var band := PackedVector2Array()
	if not right:
		band = [Vector2(x0, y), Vector2(x0 + w + slant, y), Vector2(x0 + w, y + h), Vector2(x0, y + h)]
	else:
		band = [Vector2(x0 - slant, y), Vector2(x0 + w, y), Vector2(x0 + w, y + h), Vector2(x0, y + h)]
	ci.draw_colored_polygon(PackedVector2Array([band[0] + Vector2(0, 4), band[1] + Vector2(0, 4),
		band[2] + Vector2(0, 4), band[3] + Vector2(0, 4)]), Color(0, 0, 0, 0.5))
	ci.draw_colored_polygon(band, col.darkened(0.35))
	ci.draw_polyline(PackedVector2Array([band[0], band[1]]), col.lightened(0.4), 2.0)
	# Shine sweep across the band right after it lands.
	var sw := (t - enter - 12.0) / 16.0
	if sw > 0.0 and sw < 1.0:
		var sx := x0 + lerpf(-20.0, w + 20.0, sw)
		ci.draw_colored_polygon(PackedVector2Array([Vector2(sx, y), Vector2(sx + 12, y),
			Vector2(sx + 2, y + h), Vector2(sx - 10, y + h)]), Color(1, 1, 1, 0.3))
	var pad := 16.0
	var align := HORIZONTAL_ALIGNMENT_RIGHT if right else HORIZONTAL_ALIGNMENT_LEFT
	var tx := x0 + pad
	var tw := w - pad * 2.0
	ci.draw_string_outline(font, Vector2(tx, y + 26), label[0], align, tw, 24, 5, Color(0, 0, 0, 0.8))
	ci.draw_string(font, Vector2(tx, y + 26), label[0], align, tw, 24, Color(1, 1, 1))
	ci.draw_string(font, Vector2(tx, y + 42), "%s   %s" % [label[1], label[2]] if not right
		else "%s   %s" % [label[2], label[1]], align, tw, 10, col.lightened(0.6))


static func _draw_vs(ci: CanvasItem, font: Font, t: float) -> void:
	var vt := t - VS_AT
	if vt < 0.0 or t > TOTAL:
		return
	var k := clampf(vt / 8.0, 0.0, 1.0)
	var fade := clampf((TOTAL - t) / 12.0, 0.0, 1.0)
	var sc := 1.0 + 2.5 * pow(1.0 - k, 3.0)
	if vt < 6.0:
		ci.draw_rect(Rect2(0, 0, 640, 360), Color(1, 0.95, 0.8, 0.35 * (1.0 - vt / 6.0)))
	ci.draw_set_transform(Vector2(320, 170), -0.08, Vector2(sc, sc))
	_outlined(ci, font, Vector2.ZERO, "VS", 56, Color(1, 0.85, 0.3, k * fade), k * fade)
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## Centered, outlined text at `at` (baseline-centred).
static func _outlined(ci: CanvasItem, font: Font, at: Vector2, text: String, size: int, col: Color, a: float) -> void:
	var width := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	var p := at + Vector2(-width * 0.5, size * 0.35)
	ci.draw_string_outline(font, p + Vector2(2, 3), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, 8, Color(0, 0, 0, 0.6 * a))
	ci.draw_string_outline(font, p, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, 6, Color(0.1, 0.05, 0.0, a))
	ci.draw_string(font, p, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, col)


## "JOUST!" slam over the first sim ticks after the intro (screen space).
static func draw_go(ci: CanvasItem, font: Font, tick: float) -> void:
	if tick >= JOUST_TICKS:
		return
	var k := clampf(tick / 6.0, 0.0, 1.0)
	var a := clampf((JOUST_TICKS - tick) / 15.0, 0.0, 1.0)
	var sc := 1.0 + 1.6 * pow(1.0 - k, 3.0) + tick * 0.004
	ci.draw_set_transform(Vector2(320, 150), 0.0, Vector2(sc, sc))
	_outlined(ci, font, Vector2.ZERO, "JOUST!", 44, Color(1, 0.9, 0.4, a), a)
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
