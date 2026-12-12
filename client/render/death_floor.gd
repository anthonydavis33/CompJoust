class_name DeathFloor
extends RefCounted
## The deadly floor and the grabbing hand, themed per background (the background item's
## "floor" key). Visual only: the sim's lava surface and hand zone are the same for all.
##   lava   molten lava and a green troll hand (default)
##   bones  a murky river full of drifting bones and skulls; a skeletal hand reaches up

const COL_LAVA := Color(0.95, 0.32, 0.05)
const COL_LAVA_HI := Color(1.0, 0.75, 0.2)
const COL_HAND := Color(0.30, 0.42, 0.22)
const COL_HAND_WARN := Color(0.85, 0.15, 0.1)

const RIVER_DEEP := Color(0.05, 0.08, 0.06)
const RIVER := Color(0.10, 0.17, 0.12)
const RIVER_HI := Color(0.45, 0.70, 0.45)
const BONE := Color(0.86, 0.82, 0.70)
const BONE_DARK := Color(0.45, 0.40, 0.32)
const BONE_DEBRIS := 36  ## bones and skulls drifting in the river
const BONE_HAND_SCALE := 0.42


static func kind() -> String:
	return Cosmetics.item(-1, "background").get("floor", "lava")


## The floor from `y` (its surface) down to the bottom of the screen.
static func draw_floor(ci: CanvasItem, y: float, time: float, w: float, h: float) -> void:
	if kind() == "bones":
		_bone_river(ci, y, time, w, h)
	else:
		_lava(ci, y, time, w, h)


## The hand reaching up from the floor to `height` px above it. `f` 0..1: how close it is
## to grabbing (the warning colour); `closed`: the grab itself.
static func draw_hand(ci: CanvasItem, cx: float, base_y: float, height: float, closed: bool, f: float) -> void:
	if kind() == "bones":
		_skeletal_hand(ci, cx, base_y, height, closed, f)
	else:
		_troll_hand(ci, cx, base_y, height, closed, COL_HAND_WARN if closed else COL_HAND.lerp(COL_HAND_WARN, f))


## The dashed line marking the hand's reach.
static func draw_zone_line(ci: CanvasItem, y: float, w: float) -> void:
	var col := Color(0.5, 1.0, 0.55, 0.4) if kind() == "bones" else Color(1, 0.2, 0.1, 0.45)
	var x := 0.0
	while x < w:
		ci.draw_line(Vector2(x, y), Vector2(x + 6, y), col, 1.0)
		x += 12.0


# ---------------------------------------------------------------- lava

static func _lava(ci: CanvasItem, y: float, time: float, w: float, h: float) -> void:
	var pts := PackedVector2Array()
	pts.append(Vector2(0, h))
	var x := 0.0
	while x <= w:
		pts.append(Vector2(x, y + sin(x * 0.08 + time * 3.0) * 1.2))
		x += 8.0
	pts.append(Vector2(w, h))
	ci.draw_colored_polygon(pts, COL_LAVA)
	ci.draw_polyline(pts.slice(1, pts.size() - 1), COL_LAVA_HI, 1.0)


static func _troll_hand(ci: CanvasItem, cx: float, base_y: float, height: float, closed: bool, col: Color) -> void:
	var top := base_y - height
	ci.draw_rect(Rect2(cx - 7, top + 6, 14, height - 6), col)  # arm/palm
	if closed:
		ci.draw_rect(Rect2(cx - 9, top, 18, 10), col.lightened(0.15))
		return
	for i in 4:
		ci.draw_rect(Rect2(cx - 7 + i * 4.0, top, 2.5, 8), col.lightened(0.15))  # fingers
	ci.draw_rect(Rect2(cx + 7, top + 6, 3, 6), col.lightened(0.15))  # thumb


# ---------------------------------------------------------------- river of bones

static func _bone_tex() -> Texture2D:
	for it in Cosmetics.items("trail"):
		if it.get("procedural", "") == "bones":
			return Cosmetics.tex(it, "bone.png")
	return null


static func _hand_tex(closed: bool) -> Texture2D:
	for it in Cosmetics.items("death"):
		if it.get("procedural", "") == "bone_hand":
			return Cosmetics.tex(it, "hand_fist.png" if closed else "hand_open.png")
	return null


static func _surface(x: float, y: float, time: float) -> float:
	return y + sin(x * 0.05 + time * 1.4) * 1.3 + sin(x * 0.13 - time * 2.1) * 0.6


static func _bone_river(ci: CanvasItem, y: float, time: float, w: float, h: float) -> void:
	var pts := PackedVector2Array()
	pts.append(Vector2(0, h))
	var x := 0.0
	while x <= w:
		pts.append(Vector2(x, _surface(x, y, time)))
		x += 6.0
	pts.append(Vector2(w, h))
	ci.draw_colored_polygon(pts, RIVER)
	# Darker with depth, in bands (pixel-art gradient).
	var band := 0
	while y + 6.0 + band * 7.0 < h:
		ci.draw_rect(Rect2(0, y + 6.0 + band * 7.0, w, 7.0), RIVER.lerp(RIVER_DEEP, minf(1.0, 0.35 + band * 0.22)))
		band += 1
	# Faint current streaks drifting downstream.
	for j in 10:
		var sy := y + 8.0 + FxView.hash01(j * 23 + 1) * maxf(0.0, minf(60.0, h - y - 10.0))
		var sx := fposmod(FxView.hash01(j * 29 + 3) * w + time * (10.0 + j * 2.0), w + 60.0) - 30.0
		ci.draw_line(Vector2(sx, sy), Vector2(sx + 10.0 + 8.0 * FxView.hash01(j), sy), Color(RIVER_HI, 0.12), 1.0)
	# Debris drifting downstream (left to right), bobbing; deeper ones are fainter.
	var tex := _bone_tex()
	for i in BONE_DEBRIS:
		var r1 := FxView.hash01(i * 31 + 5)
		var r2 := FxView.hash01(i * 47 + 11)
		var r3 := FxView.hash01(i * 59 + 17)
		var speed := 6.0 + 10.0 * r2
		var bx := fposmod(r1 * (w + 40.0) + time * speed, w + 40.0) - 20.0
		var depth := 1.0 + r3 * r3 * 28.0  # most near the surface, some sunk deep
		var by := _surface(bx, y, time) + depth + sin(time * 1.7 + i) * 0.8
		if by > h:
			continue
		var a := clampf(1.1 - depth / 24.0, 0.18, 1.0)
		if i % 5 == 0:
			_skull(ci, Vector2(bx, by), a, i)
		elif tex != null:
			var sc := 0.32 + 0.18 * r2
			ci.draw_set_transform(Vector2(bx, by), (r1 - 0.5) * 1.2 + sin(time + i) * 0.15, Vector2(sc, sc))
			ci.draw_texture(tex, -tex.get_size() * 0.5, Color(a, a, a * 0.95, 1.0))
			ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	# A thin sickly-green film on the surface, with a slow glint travelling along it.
	var line := pts.slice(1, pts.size() - 1)
	ci.draw_polyline(line, Color(RIVER_HI, 0.55), 1.0)
	var gx := fposmod(time * 40.0, w + 120.0) - 60.0
	ci.draw_line(Vector2(gx, _surface(gx, y, time)), Vector2(gx + 18, _surface(gx + 18, y, time)),
		Color(0.8, 1.0, 0.75, 0.5), 1.0)
	# Now and then a bubble of grave gas rises and pops.
	for j in 4:
		var period := 2.5 + j * 0.9
		var u := fposmod(time + j * 1.3, period) / period
		if u < 0.25:
			var bx2 := FxView.hash01(int(time / period) * 13 + j) * w
			ci.draw_arc(Vector2(bx2, _surface(bx2, y, time) - u * 6.0), 1.5 + u * 4.0, PI, TAU, 8,
				Color(0.6, 0.95, 0.6, 0.6 * (1.0 - u * 4.0)), 1.0)


static func _skull(ci: CanvasItem, at: Vector2, a: float, seed: int) -> void:
	var col := Color(BONE.r * a, BONE.g * a, BONE.b * a)
	var dark := Color(0.05, 0.06, 0.05)
	var p := at.round()
	var flip := 1.0 if seed % 2 == 0 else -1.0
	ci.draw_rect(Rect2(p + Vector2(-3, -3), Vector2(7, 5)), col)  # cranium
	ci.draw_rect(Rect2(p + Vector2(-2, -4), Vector2(5, 1)), col)
	ci.draw_rect(Rect2(p + Vector2(-2, 2), Vector2(5, 2)), col)  # jaw
	ci.draw_rect(Rect2(p + Vector2(-2 + flip, -2), Vector2(2, 2)), dark)  # eye sockets
	ci.draw_rect(Rect2(p + Vector2(1 + flip, -2), Vector2(2, 2)), dark)
	ci.draw_rect(Rect2(p + Vector2(0, 2), Vector2(1, 1)), dark)  # teeth gap


## A skeleton's forearm and hand rising out of the river: the hand art from the Grave Grip
## death, open and reaching, then a fist for the grab. Fingertips reach `height` above the
## surface; anything below the surface is hidden by the water. Glows green as it gets close.
static func _skeletal_hand(ci: CanvasItem, cx: float, base_y: float, height: float, closed: bool, f: float) -> void:
	var tex := _hand_tex(closed)
	var sc := BONE_HAND_SCALE * (1.15 if closed else 1.0)
	var hand_h: float = (tex.get_height() if tex != null else 40.0) * sc
	var tip_y := base_y - height
	var wrist := Vector2(cx, tip_y + hand_h * 0.92)
	# Forearm: radius and ulna, slightly crossed, from deep in the river up to the wrist.
	if wrist.y < base_y + 2.0:
		for side in [-1.0, 1.0]:
			var a := Vector2(cx + side * 3.5, base_y + 1.0)  # where it leaves the water
			var b := Vector2(cx - side * 1.5, wrist.y - 1.0)
			ci.draw_line(a, b, BONE_DARK, 4.0)
			ci.draw_line(a, b, BONE, 2.2)
			ci.draw_line(a + Vector2(-0.5, 0), b + Vector2(-0.5, 0), Color(1, 1, 0.95, 0.6), 0.8)
		ci.draw_circle(Vector2(cx, wrist.y), 3.0, BONE)  # wrist knob
	if tex != null:
		# Only the part above the waterline is drawn: the rest is still under the river.
		var tint := Color(1, 1, 1).lerp(Color(0.82, 1.0, 0.8), f)
		var tw := tex.get_width() * sc
		var top_left := Vector2(cx - tw * 0.5, tip_y)
		var vis := minf(hand_h, base_y + 1.0 - tip_y)
		if vis > 0.0:
			ci.draw_texture_rect_region(tex, Rect2(top_left, Vector2(tw, vis)),
				Rect2(0, 0, tex.get_width(), vis / sc), tint)
	else:
		_troll_hand(ci, cx, base_y, height, closed, BONE)
	# Ripples where it breaks the surface, brighter (and greener) as the grab nears.
	var ring := Time.get_ticks_msec() * 0.004
	for k in 2:
		var u := fposmod(ring + k * 0.5, 1.0)
		ci.draw_arc(Vector2(cx, base_y + 0.5), 6.0 + u * 12.0, PI * 1.05, TAU * 0.975, 16,
			Color(0.55, 1.0, 0.6, (0.5 + 0.4 * f) * (1.0 - u)), 1.0)
	ci.draw_line(Vector2(cx - 9, base_y), Vector2(cx + 9, base_y), Color(0.7, 1.0, 0.7, 0.35 + 0.4 * f), 1.0)
	if f > 0.3:  # sickly glow on the water under it
		ci.draw_rect(Rect2(cx - 14, base_y - 1, 28, 3), Color(0.4, 1.0, 0.5, 0.15 * f))
