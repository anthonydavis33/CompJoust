class_name IntroStage
extends RefCounted
## The zoomed-in "stage" of a rider's intro segment (see IntroView): the rider on foot, at
## about 2x the detail of the in-game rider, playing its intro animation in its own armour,
## with its effect, then leaping up out of the shot. Screen space, drawn by Hud under the
## letterbox and name cards. Visual only.
##
## Art (tools/art/make_intro.py): art/cosmetics/rider/<id>/intro/bare.png and one strip per
## helmet/chest item (helmet_<id>.png, chest_<id>.png): `frames` frames of `size`, side by
## side, aligned pixel for pixel; drawn bare, then chest, then helmet. Facing right; P2 is
## mirrored (it faces left in the arena).

const GOLD := Color(1.0, 0.86, 0.45)
const STORM := Color(0.65, 0.85, 1.0)
const VOID := Color(0.70, 0.45, 1.0)


## Draw player p's stage at time u into its segment (only while IntroView.on_stage).
static func draw(ci: CanvasItem, p: int, u: float) -> void:
	var art := IntroView.intro_art(p)
	if art.is_empty():
		return
	var rider := Cosmetics.item(p, "rider")
	var n := int(art["frames"])
	var fs := Vector2(float(art["size"][0]), float(art["size"][1]))
	var foot := Vector2(float(art["foot"][0]), float(art["foot"][1]))
	var sc := IntroView.STAGE_SCALE
	var flip := p == 1
	var x := 320.0 + (-50.0 if p == 0 else 50.0)
	# Progress through the animation (0..1) and the leap (0..1).
	var k := clampf((u - IntroView.ANIM_AT) / float(IntroView.LEAP_AT - IntroView.ANIM_AT), 0.0, 1.0)
	var leap := clampf((u - IntroView.LEAP_AT) / float(IntroView.MOUNT_AT - IntroView.LEAP_AT), 0.0, 1.0)
	var frame := mini(n - 1, int(k * n))
	var effect: String = art.get("effect", "")

	_backdrop(ci, p, u)
	var feet := Vector2(x, IntroView.STAGE_FLOOR)
	# A pool of light on the floor.
	for i in 4:
		var r := 90.0 - i * 18.0
		ci.draw_set_transform(feet + Vector2(0, 2), 0.0, Vector2(1.0, 0.18))
		ci.draw_circle(Vector2.ZERO, r, Color(1, 0.9, 0.7, 0.05 + i * 0.03) if effect != "void" else Color(0.6, 0.4, 1.0, 0.05 + i * 0.03))
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	var body_h := fs.y * sc
	var head := feet + Vector2(0, -body_h * 0.9)
	_effect_back(ci, effect, k, u, feet, head, body_h, flip)

	# The leap: crouch, then up and out of the top of the shot.
	var squash := 1.0
	var lift := 0.0
	if leap > 0.0:
		if leap < 0.2:
			squash = 1.0 - 0.15 * sin(leap / 0.2 * PI)
		else:
			var j := (leap - 0.2) / 0.8
			lift = j * j * 420.0
			squash = 1.0 + 0.2 * j
	var at := feet + Vector2(0, -lift)
	var scale := Vector2(sc * (-1.0 if flip else 1.0) / squash, sc * squash)
	ci.draw_set_transform(at, 0.0, scale)
	var src := Rect2(frame * fs.x, 0, fs.x, fs.y)
	var dst := Rect2(-foot, fs)
	var layers := ["bare"]
	for slot in ["chest", "helmet"]:
		var key := "%s/%s" % [slot, Cosmetics.item(p, slot).get("id", "")]
		if key in art.get("items", []):
			layers.append(key.replace("/", "_"))
	for l in layers:
		var tex := Cosmetics.tex(rider, "intro/%s.png" % l)
		if tex != null:
			ci.draw_texture_rect_region(tex, dst, src)
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	if leap > 0.2:  # speed lines behind the leap
		var j := (leap - 0.2) / 0.8
		for i in 6:
			var lx := at.x + (i - 2.5) * 12.0
			var ly := at.y - body_h * 0.4
			ci.draw_line(Vector2(lx, ly), Vector2(lx, ly + 60.0 + 80.0 * j), Color(1, 1, 1, 0.35 * (1.0 - j)), 2.0)

	# The effect's hand (from the art, per frame; INF when the art has none).
	var hand := Vector2.INF
	var hands: Array = art.get("hand", [])
	if frame < hands.size() and hands[frame] != null:
		hand = feet + Vector2((float(hands[frame][0]) - foot.x) * sc * (-1.0 if flip else 1.0), (float(hands[frame][1]) - foot.y) * sc)
	_effect_front(ci, effect, k, u, feet, head, body_h, flip, hand)


## The arena's background, zoomed and darkened, drifting slowly; a vignette and the
## player's colour at the edges.
static func _backdrop(ci: CanvasItem, p: int, u: float) -> void:
	ci.draw_rect(Rect2(0, 0, 640, 360), Color(0.03, 0.03, 0.06))
	var tex := Cosmetics.tex(Cosmetics.item(-1, "background"), "background.png")
	if tex != null:
		var z := 1.6 + u * 0.0015
		var size := tex.get_size() * z * (640.0 / tex.get_width())
		var off := Vector2((640.0 - size.x) * (0.3 if p == 0 else 0.7) + u * 0.15 * (1.0 if p == 0 else -1.0), (360.0 - size.y) * 0.55)
		ci.draw_texture_rect(tex, Rect2(off, size), false, Color(0.33, 0.33, 0.4))
	var col: Color = RiderView.COLORS[p]
	for i in 6:
		var a := 0.10 * (1.0 - i / 6.0)
		ci.draw_rect(Rect2(0, 0, 640, 360), Color(0, 0, 0, a * 1.5), false, 40.0 - i * 6.0)
	ci.draw_rect(Rect2(0, 0, 8, 360), Color(col, 0.35))
	ci.draw_rect(Rect2(632, 0, 8, 360), Color(col, 0.35))


## Effect behind the rider. `k` 0..1 through the animation.
static func _effect_back(ci: CanvasItem, effect: String, k: float, u: float, feet: Vector2, head: Vector2, h: float, flip: bool) -> void:
	match effect:
		"holy":
			# A beam of golden light from above while he kneels, flaring as he rises.
			var on := _ease_in_out(k, 0.18, 0.35) * (1.0 - _ease_in_out(k, 0.82, 1.0))
			if on <= 0.0:
				return
			var w := 30.0 + 6.0 * sin(u * 0.2)
			var cx := feet.x + 8.0 * (-1.0 if flip else 1.0)  # on his bowed head
			var top := Vector2(cx - 20.0 * (-1.0 if flip else 1.0), 0)
			var base := Vector2(cx, feet.y)
			for i in 4:
				var ww := w * (0.5 + i * 0.5)
				ci.draw_colored_polygon(PackedVector2Array([top + Vector2(-ww * 0.35, 0), top + Vector2(ww * 0.35, 0),
					base + Vector2(ww, 0), base + Vector2(-ww, 0)]), Color(GOLD, 0.30 * on / (1 + i)))
		"void":
			# A purple backlight so the black figure reads against dark backdrops; it swells
			# while the void is in his hand.
			var on := 0.6 + 0.4 * _ease_in_out(k, 0.15, 0.3) * (1.0 - _ease_in_out(k, 0.72, 0.8))
			var c := feet + Vector2(0, -h * 0.5)
			for i in 6:
				ci.draw_set_transform(c, 0.0, Vector2(0.8, 1.0))
				ci.draw_circle(Vector2.ZERO, h * (0.75 - i * 0.1), Color(VOID, 0.07 * on))
			ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		"storm":
			# Dark clouds gather at the top of the shot.
			var on := _ease_in_out(k, 0.05, 0.25) * (1.0 - _ease_in_out(k, 0.8, 1.0))
			for i in 7:
				var cx := 320.0 + (i - 3) * 90.0 + sin(u * 0.03 + i) * 10.0
				ci.draw_circle(Vector2(cx, 30), 60.0, Color(0.08, 0.09, 0.14, 0.6 * on))


## Effect in front of the rider.
static func _effect_front(ci: CanvasItem, effect: String, k: float, u: float, feet: Vector2, head: Vector2, h: float, flip: bool, art_hand: Vector2) -> void:
	var dir := -1.0 if flip else 1.0
	match effect:
		"holy":
			var on := _ease_in_out(k, 0.18, 0.35) * (1.0 - _ease_in_out(k, 0.82, 1.0))
			# Motes of light drifting up through the beam.
			for i in 18:
				var ph := fposmod(u * 0.012 + FxView.hash01(i * 7), 1.0)
				var mx := feet.x + 8.0 * dir + (FxView.hash01(i * 13) - 0.5) * 60.0
				var my := feet.y - ph * h * 1.3
				ci.draw_rect(Rect2(Vector2(mx, my).round(), Vector2(2, 2)), Color(GOLD, on * (1.0 - ph)))
			# The rise: a burst of light round him.
			var b := _ease_in_out(k, 0.62, 0.7) * (1.0 - _ease_in_out(k, 0.7, 0.92))
			if b > 0.01:
				var c := feet + Vector2(0, -h * 0.55)
				for i in 12:  # rays turning slowly
					var a0 := u * 0.01 + TAU * i / 12.0
					var r := h * (0.8 + 0.3 * (i % 2))
					ci.draw_colored_polygon(PackedVector2Array([c, c + Vector2(cos(a0), sin(a0)) * r,
						c + Vector2(cos(a0 + 0.12), sin(a0 + 0.12)) * r]), Color(GOLD, 0.22 * b))
				for i in 5:  # soft glow: stacked faint discs
					ci.draw_circle(c, h * (0.15 + i * 0.1), Color(1, 0.95, 0.8, 0.06 * b))
		"storm":
			# The bolt strikes the raised hand, then crackles round the arm.
			var strike := k > 0.3 and k < 0.6
			var hand := art_hand if art_hand.is_finite() else head + Vector2(6.0 * dir, -h * 0.25)
			if strike:
				var seed := int(u / 3.0)
				var pts := PackedVector2Array([Vector2(hand.x + 40.0 * dir, 0)])
				var y := 0.0
				while y < hand.y:
					y = minf(hand.y, y + 18.0)
					var jx := (FxView.hash01(seed * 31 + int(y)) - 0.5) * 30.0
					pts.append(Vector2(lerpf(hand.x + 40.0 * dir, hand.x, y / hand.y) + jx * (1.0 - y / hand.y), y))
				ci.draw_polyline(pts, Color(STORM, 0.5), 7.0)
				ci.draw_polyline(pts, Color(1, 1, 1), 2.0)
				if k < 0.34:
					ci.draw_rect(Rect2(0, 0, 640, 360), Color(0.85, 0.92, 1.0, 0.45))
			if k > 0.3 and k < 0.85:
				for i in 5:
					var a := FxView.hash01(int(u / 2.0) * 7 + i) * TAU
					var r := 8.0 + 14.0 * FxView.hash01(int(u / 2.0) * 3 + i)
					var p0 := hand + Vector2(0, 6.0) + Vector2(cos(a), sin(a)) * r
					ci.draw_line(p0, p0 + Vector2(cos(a + 1.3), sin(a + 1.3)) * 7.0, STORM, 1.0)
		"void":
			# A swirl of void and stars above the open palm, gone when the hand closes.
			var on := _ease_in_out(k, 0.15, 0.3) * (1.0 - _ease_in_out(k, 0.72, 0.8))
			if on <= 0.0:
				return
			var c := art_hand + Vector2(0, -18.0) if art_hand.is_finite() else feet + Vector2(26.0 * dir, -h * 0.62)
			var r := 14.0 * on
			ci.draw_circle(c, r * 1.6, Color(VOID, 0.12))
			ci.draw_circle(c, r, Color(0.05, 0.02, 0.10, 0.95))
			for i in 3:
				var a0 := u * 0.15 + i * TAU / 3.0
				ci.draw_arc(c, r * (0.6 + 0.25 * i), a0, a0 + 2.2, 12, Color(VOID, 0.8), 1.5)
			for i in 10:
				var a := u * 0.08 + i * 0.63
				var rr := r * (0.4 + 0.9 * FxView.hash01(i * 5))
				ci.draw_rect(Rect2((c + Vector2(cos(a), sin(a) * 0.6) * rr).round(), Vector2.ONE), Color(1, 1, 1, on))


## 0 before `a`, 1 after `b`, smooth between.
static func _ease_in_out(k: float, a: float, b: float) -> float:
	return IntroView._ease((k - a) / (b - a))
