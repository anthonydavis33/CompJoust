class_name IntroView
extends Node2D
## Client-only match-start sequence, driven by Game.intro_ticks. The sim has not started yet
## (tick 0), so nothing here can affect a match.
##
## Each rider gets a segment of SEG ticks (P1 from 0, P2 from P2_AT):
##   0 .. ANIM_AT       flash cut to the rider's stage, name card slides in
##   ANIM_AT .. LEAP_AT the rider on foot, zoomed in, plays its intro animation in its own
##                      armour (helmet and chest layers), with its effect: holy light, a
##                      lightning strike, void in its hand (tools/art/make_intro.py)
##   LEAP_AT .. MOUNT_AT  the rider leaps up out of the shot
##   MOUNT_AT .. SEG    flash cut to the arena at 3x: the rider drops into the saddle
## A rider without intro art skips the stage: the arena camera holds on it mounted.
## Then:
##   VS_AT              camera pulls back to the whole arena, "VS" slams in
##   READY_AT           cards slide out, "READY..."
##   TOTAL              the match starts; Hud shows "JOUST!" for JOUST_TICKS sim ticks
## The segment length is the same for every rider, so both online clients agree on TOTAL.

const SEG := 130
const ANIM_AT := 8
const LEAP_AT := 98
const MOUNT_AT := 112
const P2_AT := SEG
const PAN_TICKS := 15
const VS_AT := SEG * 2
const OUT_TICKS := 25
const READY_AT := VS_AT + 22
const TOTAL := VS_AT + 50
const ZOOM := 3.0
const LETTERBOX := 34.0
const JOUST_TICKS := 45
const STAGE_SCALE := 2.2  ## on-foot art px -> screen px (the art is 2x the in-game rider's detail)
const STAGE_FLOOR := 318.0  ## screen y of the rider's feet on the stage
const DROP_TICKS := 10  ## the mounted rider drops into the shot after the cut

var game: Game


static func _ease(k: float) -> float:
	k = clampf(k, 0.0, 1.0)
	return k * k * (3.0 - 2.0 * k)


## Player whose segment intro time t is in (-1 after both), and the time into it.
static func segment(t: float) -> Array:
	if t < P2_AT:
		return [0, t]
	if t < VS_AT:
		return [1, t - P2_AT]
	return [-1, 0.0]


## The rider's on-foot intro art (the rider item's "intro" entry), {} if it has none.
static func intro_art(p: int) -> Dictionary:
	return Cosmetics.item(p, "rider").get("intro", {})


## True while player p's stage covers the arena.
static func on_stage(t: float, p: int) -> bool:
	var sg := segment(t)
	return sg[0] == p and sg[1] < MOUNT_AT and not intro_art(p).is_empty()


## Camera zoom/centre for the arena at intro time t (same shape as VictoryView.camera).
static func camera(g: Game, t: float) -> Dictionary:
	var p1 := g.render_pos(0) + Vector2(0, 6)
	var p2 := g.render_pos(1) + Vector2(0, 6)
	var mid := Vector2(ArenaView.W, ArenaView.H) * 0.5
	var sg := segment(t)
	var u: float = sg[1]
	var drift := 0.15 * u / SEG  # slow push-in while holding a shot
	var z := ZOOM + drift
	var c := p1
	if t >= P2_AT:
		var k := _ease((t - P2_AT) / PAN_TICKS)
		if not intro_art(1).is_empty():
			k = 1.0  # the stage covers the move: cut straight to P2
		c = p1.lerp(p2, k)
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
	var start := 0.0 if p == 0 else float(P2_AT)
	var on := start + (float(MOUNT_AT) if not intro_art(p).is_empty() else 0.0)
	var off := float(P2_AT) + PAN_TICKS if p == 0 else float(VS_AT) + OUT_TICKS
	return clampf((t - on) / 6.0, 0.0, 1.0) * clampf((off - t) / 10.0, 0.0, 1.0)


## True until the camera is back on the whole arena (the HUD stays hidden until then).
static func hides_hud(t: float) -> bool:
	return t < VS_AT + OUT_TICKS


## Hover offset (y) for rider p while it is being shown off; after its stage, it drops in
## from above the shot (landing in the saddle after the leap).
static func bob(t: float, p: int) -> float:
	var y := sin(t * 0.12 + p * 2.0) * 2.0 * _spot_weight(t, p)
	var sg := segment(t)
	if sg[0] == p and not intro_art(p).is_empty():
		var k := clampf((sg[1] - MOUNT_AT) / DROP_TICKS, 0.0, 1.0)
		y -= 40.0 * (1.0 - k) * (1.0 - k)
	return y


# ---------------------------------------------------------------- screen space (drawn by Hud)

## Letterbox, name cards, VS and READY. `labels[p]` = [name, tag, weapon name, weapon art]. `event`: Events id or "".
static func draw_screen(ci: CanvasItem, font: Font, t: float, labels: Array, event := "") -> void:
	# Letterbox bars.
	var lb := LETTERBOX * (_ease(t / 10.0) - _ease((t - VS_AT) / 20.0))
	if lb > 0.0:
		ci.draw_rect(Rect2(0, 0, 640, lb), Color.BLACK)
		ci.draw_rect(Rect2(0, 360 - lb, 640, lb), Color.BLACK)
	if event != "":
		_draw_event(ci, font, t, Events.TEXT[event])
	# Flash on each cut: into a rider's segment, and from the stage to the arena.
	var sg := segment(t)
	if sg[0] >= 0:
		var u: float = sg[1]
		var since := u if u < MOUNT_AT else u - MOUNT_AT
		if since < 8.0 and (u < MOUNT_AT or not intro_art(sg[0]).is_empty()):
			ci.draw_rect(Rect2(0, 0, 640, 360), Color(1, 1, 1, 0.5 * (1.0 - since / 8.0)))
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
	var size := 24
	while size > 12 and font.get_string_size(label[0], align, -1, size).x > tw:  # long names shrink to fit
		size -= 1
	ci.draw_string_outline(font, Vector2(tx, y + 26), label[0], align, tw, size, 5, Color(0, 0, 0, 0.8))
	ci.draw_string(font, Vector2(tx, y + 26), label[0], align, tw, size, Color(1, 1, 1))
	ci.draw_string(font, Vector2(tx, y + 42), label[1], align, tw, 10, col.lightened(0.6))
	_draw_weapon_strip(ci, font, t - enter - 10.0, k_out, right, y + h + 4.0, col, label[2], label[3])


## Under the name card, a moment later: the weapon this rider brought, its art and name.
static func _draw_weapon_strip(ci: CanvasItem, font: Font, t: float, k_out: float, right: bool,
		y: float, col: Color, title: String, tex: Texture2D) -> void:
	var k := _ease(t / 12.0) - k_out
	if k <= 0.0:
		return
	var w := 210.0
	var h := 36.0
	var slant := 16.0
	var x0 := lerpf(-w - 30.0, 0.0, k) if not right else lerpf(670.0, 640.0 - w, k)
	var band := PackedVector2Array([Vector2(x0, y), Vector2(x0 + w + slant, y), Vector2(x0 + w, y + h), Vector2(x0, y + h)]) \
		if not right else PackedVector2Array([Vector2(x0 - slant, y), Vector2(x0 + w, y), Vector2(x0 + w, y + h), Vector2(x0, y + h)])
	ci.draw_colored_polygon(band, Color(0.05, 0.06, 0.12, 0.85))
	ci.draw_polyline(PackedVector2Array([band[3], band[2]]), col, 2.0)
	var art_w := 84.0  # the longest lance is about 80 px
	var art_x := x0 + 10.0 if not right else x0 + w - 10.0 - art_w
	if tex != null:
		var sz := tex.get_size()
		var at := Vector2(art_x + (art_w - sz.x) * 0.5, y + (h - sz.y) * 0.5).round()
		ci.draw_texture_rect(tex, Rect2(at, Vector2(-sz.x if right else sz.x, sz.y)), false)  # points at the opponent
	var tx := art_x + art_w + 8.0 if not right else x0 + 6.0
	var tw := w - art_w - 22.0
	ci.draw_string(font, Vector2(tx, y + 23), title, HORIZONTAL_ALIGNMENT_RIGHT if right else HORIZONTAL_ALIGNMENT_LEFT,
		tw, 13, Color(1, 1, 1))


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


## The event's name and rule: in the bottom bar while the riders are shown, then big under READY.
static func _draw_event(ci: CanvasItem, font: Font, t: float, text: Array) -> void:
	var a := _ease((t - 6.0) / 12.0) * (1.0 - _ease((t - VS_AT) / 6.0))
	if a > 0.0:
		ci.draw_string(font, Vector2(0, 348), "%s:  %s" % [text[0], text[1]], HORIZONTAL_ALIGNMENT_CENTER, 640, 14, Color(UiStyle.GOLD, a))
	a = _ease((t - VS_AT - 4.0) / 8.0)
	if a > 0.0:
		_outlined(ci, font, Vector2(320, 270), text[0], 26, Color(UiStyle.GOLD, a), a)
		_outlined(ci, font, Vector2(320, 296), text[1], 14, Color(1, 1, 1, a), a)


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
