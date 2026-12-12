class_name VictoryFx
extends RefCounted
## The winner's victory cosmetics, drawn the same way in the game (VictoryView behind the
## winner, Hud on top for confetti) and in the Profile preview (RiderShowcase "Win").
##
##   victory slot (behind the winner, by "procedural"):
##     rays            Sun Rays - the original rotating light rays (default)
##     ball_lightning  a crackling orb of electricity with arcs snapping out
##     necro           a green summoning circle turning under the winner, souls rising
##     galaxy          a spiral galaxy turning behind the winner
##   confetti slot (falling over the whole screen):
##     classic         paper confetti in the winner's colour (default)
##     bones           Ritual Bones - tumbling bones, jade and gold glyph tokens, marigold petals
##     stars           Falling Stars - twinkling stars with short tails, drifting down


## Behind the winner at `at`. `age` ticks since it started; `k` 0..1 grows it in.
static func draw_aura(ci: CanvasItem, it: Dictionary, at: Vector2, age: float, k: float, col: Color) -> void:
	if k < 0.05:
		return
	match it.get("procedural", "rays"):
		"ball_lightning":
			_ball_lightning(ci, at, age, k)
		"necro":
			_necro_circle(ci, at, age, k)
		"galaxy":
			_galaxy(ci, at, age, k)
		_:
			_rays(ci, at, age, k, col)


## Over a `size` area (game px, origin top-left). `age` ticks since the banner.
static func draw_confetti(ci: CanvasItem, it: Dictionary, age: float, col: Color, size: Vector2) -> void:
	match it.get("procedural", "classic"):
		"bones":
			_bones(ci, age, size)
		"stars":
			_stars(ci, age, size)
		_:
			_classic(ci, age, col, size)


static func _h(i: int) -> float:
	return FxView.hash01(i)


# ---------------------------------------------------------------- auras

static func _rays(ci: CanvasItem, at: Vector2, age: float, k: float, col: Color) -> void:
	var rot := age * 0.012
	for i in 12:
		var a0 := rot + TAU * i / 12.0
		var a1 := a0 + TAU / 34.0
		var r := 46.0 * k
		var c := Color(1, 0.85, 0.35, 0.13 * k) if i % 2 == 0 else Color(col, 0.10 * k)
		ci.draw_colored_polygon(PackedVector2Array([at, at + Vector2(cos(a0), sin(a0)) * r,
			at + Vector2(cos(a1), sin(a1)) * r]), c)
	ci.draw_circle(at, 18.0 * k, Color(1, 0.9, 0.5, 0.10 * k))


static func _ball_lightning(ci: CanvasItem, at: Vector2, age: float, k: float) -> void:
	var r := 22.0 * k * (1.0 + 0.06 * sin(age * 0.7))
	ci.draw_circle(at, r * 1.9, Color(0.35, 0.55, 1.0, 0.08 * k))
	ci.draw_circle(at, r * 1.35, Color(0.45, 0.65, 1.0, 0.14 * k))
	ci.draw_circle(at, r, Color(0.65, 0.8, 1.0, 0.22 * k))
	ci.draw_arc(at, r, 0, TAU, 32, Color(0.85, 0.92, 1.0, 0.5 * k), 1.0)
	# Arcs: each lives a few ticks, then a new one snaps out somewhere else.
	var frame := int(age / 3.0)
	for j in 7:
		var seed := frame * 31 + j * 7
		if _h(seed) < 0.35:
			continue
		var a := TAU * _h(seed + 1)
		var p := at + Vector2.from_angle(a) * r * 0.3
		var pts := PackedVector2Array([p])
		var reach := r * (1.0 + 0.45 * _h(seed + 2))
		for q in 5:
			var u := (q + 1) / 5.0
			p = at + Vector2.from_angle(a + (_h(seed * 3 + q) - 0.5) * 0.9) * reach * u
			p += Vector2(_h(seed * 5 + q) - 0.5, _h(seed * 7 + q) - 0.5) * 5.0
			pts.append(p)
		ci.draw_polyline(pts, Color(0.55, 0.75, 1.0, 0.45 * k), 3.0)
		ci.draw_polyline(pts, Color(1, 1, 1, 0.95 * k), 1.0)
	# A bright flickering core.
	var fl := 0.7 + 0.3 * _h(frame * 13)
	ci.draw_circle(at, r * 0.35, Color(0.9, 0.95, 1.0, 0.35 * k * fl))


static func _necro_circle(ci: CanvasItem, at: Vector2, age: float, k: float) -> void:
	var c := at + Vector2(0, 4)
	var r := 34.0 * k
	var green := Color(0.4, 1.0, 0.5)
	ci.draw_circle(c, r * 1.15, Color(0.05, 0.2, 0.08, 0.3 * k))
	ci.draw_arc(c, r, 0, TAU, 48, Color(green, 0.65 * k), 1.5)
	ci.draw_arc(c, r * 0.78, 0, TAU, 40, Color(green, 0.45 * k), 1.0)
	# Rune ticks between the rings, turning one way; a star inside turning the other.
	var rot := age * 0.02
	for j in 16:
		var a := rot + TAU * j / 16.0
		var p0 := c + Vector2.from_angle(a) * r * 0.8
		var p1 := c + Vector2.from_angle(a) * r * (0.92 if j % 2 == 0 else 0.86)
		ci.draw_line(p0, p1, Color(green, 0.7 * k), 1.0)
	var star := PackedVector2Array()
	for j in 6:
		star.append(c + Vector2.from_angle(-rot * 1.5 + TAU * ((j * 2) % 5) / 5.0 - PI / 2) * r * 0.76)
	ci.draw_polyline(star, Color(green, 0.5 * k), 1.0)
	# Souls rising out of the circle.
	for j in 10:
		var period := 50.0 + 30.0 * _h(j * 5)
		var u := fposmod(age + _h(j * 7) * period, period) / period
		var sx := (_h(j * 11 + int((age + _h(j * 7) * period) / period)) - 0.5) * r * 1.6
		var p := c + Vector2(sx + sin(u * TAU + j) * 4.0, -u * 60.0 * k)
		var a := minf(1.0, u * 4.0) * (1.0 - u) * k
		ci.draw_circle(p, 4.0, Color(0.3, 0.9, 0.4, 0.35 * a))
		ci.draw_circle(p + Vector2(0, 3), 2.5, Color(0.3, 0.9, 0.4, 0.25 * a))  # wispy tail
		ci.draw_rect(Rect2(p.floor() - Vector2.ONE, Vector2(2, 2)), Color(0.85, 1.0, 0.85, 0.95 * a))


static func _galaxy(ci: CanvasItem, at: Vector2, age: float, k: float) -> void:
	var r := 58.0 * k
	ci.draw_circle(at, r, Color(0.12, 0.06, 0.25, 0.35 * k))  # dark halo so it reads on any sky
	ci.draw_circle(at, r * 0.55, Color(0.45, 0.3, 0.8, 0.22 * k))
	var rot := age * 0.012
	# Two spiral arms, flattened (seen at an angle), turning slowly: glowing dust, then stars.
	for arm in 2:
		for j in 14:
			var u := j / 14.0
			var a := rot + arm * PI + u * 4.0
			var d := r * (0.15 + 0.85 * u)
			var p := at + Vector2(cos(a) * d, sin(a) * d * 0.55)
			var dust := Color(0.75, 0.45, 1.0) if arm == 0 else Color(0.45, 0.65, 1.0)
			ci.draw_circle(p, 7.0 * (1.0 - u * 0.5), Color(dust, 0.16 * (1.0 - u) * k))
		for j in 60:
			var u := j / 60.0
			var a := rot + arm * PI + u * 4.0
			var d := r * (0.12 + 0.88 * u)
			var p := at + Vector2(cos(a) * d, sin(a) * d * 0.55)
			p += Vector2(_h(arm * 97 + j) - 0.5, _h(arm * 89 + j) - 0.5) * 7.0 * u
			var tw := 0.65 + 0.35 * sin(age * 0.2 + j * 1.3)
			var col := Color(1, 0.95, 0.9) if _h(j * 3 + arm) > 0.4 else Color(0.7, 0.85, 1.0)
			ci.draw_rect(Rect2(p.floor(), Vector2.ONE * (2.0 if _h(j * 5 + arm) > 0.8 else 1.0)),
				Color(col, (1.0 - u * 0.5) * tw * k))
	ci.draw_circle(at, r * 0.22, Color(1.0, 0.85, 0.7, 0.4 * k))  # bright core
	ci.draw_circle(at, r * 0.1, Color(1, 1, 0.95, 0.7 * k))


# ---------------------------------------------------------------- confetti

static func _classic(ci: CanvasItem, age: float, col: Color, size: Vector2) -> void:
	var palette := [col, Color(1, 0.85, 0.3), Color(1, 1, 1), col.lightened(0.4)]
	var n := int(70 * size.x / 640.0) + 10
	for i in n:
		var r1 := _h(i * 37 + 1)
		var r2 := _h(i * 53 + 7)
		var r3 := _h(i * 71 + 13)
		var y := -10.0 - r2 * 120.0 + age * (0.9 + 0.9 * r3)
		if y > size.y + 10.0 or y < -12.0:
			continue
		var x := r1 * size.x + sin(age * (0.05 + 0.05 * r2) + i) * 10.0
		ci.draw_set_transform(Vector2(x, y), age * (0.08 + 0.1 * r3) * (1.0 if i % 2 == 0 else -1.0),
			Vector2(1.0, absf(sin(age * 0.15 + i))))
		ci.draw_rect(Rect2(-1.5, -2.5, 3, 5), palette[i % palette.size()])
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


static func _bone_tex() -> Texture2D:
	for it in Cosmetics.items("trail"):
		if it.get("procedural", "") == "bones":
			return Cosmetics.tex(it, "bone.png")
	return null


static func _bones(ci: CanvasItem, age: float, size: Vector2) -> void:
	var tex := _bone_tex()
	var n := int(46 * size.x / 640.0) + 8
	for i in n:
		var r1 := _h(i * 37 + 1)
		var r2 := _h(i * 53 + 7)
		var r3 := _h(i * 71 + 13)
		var y := -14.0 - r2 * 140.0 + age * (0.7 + 0.8 * r3)
		if y > size.y + 14.0 or y < -16.0:
			continue
		var x := r1 * size.x + sin(age * 0.04 + i) * 8.0
		var spin := age * (0.05 + 0.08 * r3) * (1.0 if i % 2 == 0 else -1.0) + r2 * TAU
		var kind := i % 4
		if kind <= 1 and tex != null:  # bones
			var sc := 0.42 + 0.25 * r3
			ci.draw_set_transform(Vector2(x, y), spin, Vector2(sc, sc))
			ci.draw_texture(tex, -tex.get_size() * 0.5)
		elif kind == 2:  # jade or gold glyph token: a little carved square
			var c := Color(0.25, 0.75, 0.55) if r2 > 0.5 else Color(0.95, 0.75, 0.25)
			ci.draw_set_transform(Vector2(x, y), spin, Vector2(1.0, absf(sin(age * 0.1 + i)) * 0.7 + 0.3))
			ci.draw_rect(Rect2(-3, -3, 6, 6), c.darkened(0.45))
			ci.draw_rect(Rect2(-2, -2, 4, 4), c)
			ci.draw_rect(Rect2(-1, -1, 2, 1), c.darkened(0.5))
			ci.draw_rect(Rect2(0, 0, 1, 2), c.darkened(0.5))
		else:  # marigold petal (offerings)
			ci.draw_set_transform(Vector2(x, y), spin, Vector2(1.0, absf(sin(age * 0.15 + i))))
			ci.draw_rect(Rect2(-2, -1.5, 4, 3), Color(1.0, 0.55 + 0.2 * r3, 0.1))
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


static func _stars(ci: CanvasItem, age: float, size: Vector2) -> void:
	var n := int(70 * size.x / 640.0) + 14
	for i in n:
		var r1 := _h(i * 37 + 1)
		var r2 := _h(i * 53 + 7)
		var r3 := _h(i * 71 + 13)
		var v := Vector2(-0.25 - 0.3 * r2, 1.0) * (0.8 + 1.0 * r3)
		var p := Vector2(r1 * (size.x + 80.0), -10.0 - r2 * 150.0) + v * age
		if p.y > size.y + 10.0 or p.y < -12.0:
			continue
		var col := Color(1, 0.95, 0.7) if r2 > 0.6 else (Color(0.8, 0.7, 1.0) if r2 > 0.3 else Color(0.7, 0.9, 1.0))
		var tw := 0.6 + 0.4 * sin(age * 0.3 + i * 2.0)
		ci.draw_line(p - v.normalized() * 12.0, p, Color(col, 0.45 * tw), 1.0)  # short tail
		ci.draw_circle(p, 3.0, Color(col, 0.2 * tw))
		var s := 2.5 + 2.5 * r3 * tw
		ci.draw_line(p - Vector2(s, 0), p + Vector2(s, 0), Color(col, tw), 1.0)
		ci.draw_line(p - Vector2(0, s), p + Vector2(0, s), Color(col, tw), 1.0)
		ci.draw_rect(Rect2(p - Vector2(0.5, 0.5), Vector2.ONE), Color(1, 1, 1, tw))
