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
const FIST_SCALE := 0.27  ## the fist around a held rider


static func kind() -> String:
	return Cosmetics.item(-1, "background").get("floor", "lava")


## The floor from `y` (its surface) down to the bottom of the screen.
static func draw_floor(ci: CanvasItem, y: float, time: float, w: float, h: float) -> void:
	if kind() == "bones":
		_bone_river(ci, y, time, w, h)
	else:
		_lava(ci, y, time, w, h)


## The hand's arm from `base` (on or under the floor surface) to `tip`, with the hand at
## the tip, leaning along the arm. Draw it BEFORE draw_floor: the floor hides whatever is
## still under the surface. `closed`: a fist (holding a rider). `f` 0..1: how close it is
## to grabbing (warning colour). `with_hand` false: the bare arm (the fist holding a rider
## is drawn separately, over the rider).
static func draw_arm(ci: CanvasItem, base: Vector2, tip: Vector2, closed: bool, f: float, with_hand := true) -> void:
	var d := tip - base
	if d.length() < 1.0:
		return
	var ang := atan2(d.x, -d.y)  # 0 = straight up
	if kind() == "bones":
		_skeletal_arm(ci, base, tip, ang, closed, f, with_hand)
	else:
		_troll_arm(ci, base, tip, ang, closed, COL_HAND.lerp(COL_HAND_WARN, f), with_hand)


## The fist closed around a held rider, drawn over the rider. `side`: where the arm comes from.
static func draw_fist(ci: CanvasItem, at: Vector2, side: int) -> void:
	var ang := -0.35 * side
	if kind() == "bones":
		var tex := _hand_tex(true)
		if tex != null:
			# Small enough to wrap the mount's legs and belly, not hide the rider.
			var sc := FIST_SCALE
			ci.draw_set_transform(at, ang, Vector2(sc, sc))
			ci.draw_texture(tex, -tex.get_size() * Vector2(0.5, 0.35), Color(0.9, 1.0, 0.9))
			ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
			return
	ci.draw_set_transform(at, ang, Vector2.ONE)
	var col := COL_HAND_WARN.lerp(COL_HAND, 0.3)
	ci.draw_rect(Rect2(-8, -2, 16, 10), col)
	for i in 4:
		ci.draw_rect(Rect2(-7 + i * 4.0, -4, 3, 3), col.lightened(0.2))  # knuckles
	ci.draw_rect(Rect2(-10, 0, 3, 6), col.lightened(0.1))  # thumb
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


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


static func _troll_arm(ci: CanvasItem, base: Vector2, tip: Vector2, ang: float, closed: bool, col: Color, with_hand: bool) -> void:
	var n := (tip - base).normalized().orthogonal()
	ci.draw_colored_polygon(PackedVector2Array([base + n * 8.0, tip + n * 6.0, tip - n * 6.0, base - n * 8.0]), col)
	ci.draw_line(base + n * 4.0, tip + n * 3.0, col.lightened(0.15), 1.0)
	if not with_hand:
		return
	ci.draw_set_transform(tip, ang, Vector2.ONE)
	if closed:
		ci.draw_rect(Rect2(-9, -10, 18, 10), col.lightened(0.15))
	else:
		ci.draw_rect(Rect2(-7, -6, 14, 7), col)  # palm
		for i in 4:
			ci.draw_rect(Rect2(-7 + i * 4.0, -14, 2.5, 8), col.lightened(0.15))  # fingers
		ci.draw_rect(Rect2(7, -8, 3, 6), col.lightened(0.15))  # thumb
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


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


## A skeleton's forearm (radius and ulna) and hand, the Grave Grip hand art, leaning along
## the arm. Glows green and its ripples brighten as the grab nears.
static func _skeletal_arm(ci: CanvasItem, base: Vector2, tip: Vector2, ang: float, closed: bool, f: float, with_hand: bool) -> void:
	var d := (tip - base).normalized()
	var n := d.orthogonal()
	for side in [-1.0, 1.0]:
		var a: Vector2 = base + n * side * 3.5
		var b: Vector2 = tip - d * 2.0 - n * side * 1.5
		ci.draw_line(a, b, BONE_DARK, 4.0)
		ci.draw_line(a, b, BONE, 2.2)
	ci.draw_circle(tip, 3.0, BONE)  # wrist knob
	if not with_hand:
		return
	var tex := _hand_tex(closed)
	if tex != null:
		var sc := BONE_HAND_SCALE * (1.1 if closed else 1.0)
		var tint := Color(1, 1, 1).lerp(Color(0.82, 1.0, 0.8), f)
		ci.draw_set_transform(tip, ang, Vector2(sc, sc))
		ci.draw_texture(tex, Vector2(-tex.get_width() * 0.5, -tex.get_height() * 0.92), tint)
		ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## Ripples where an arm breaks the surface at `x`; brighter and greener as `f` nears 1.
static func draw_ripples(ci: CanvasItem, x: float, y: float, f: float) -> void:
	var green := kind() == "bones"
	var col := Color(0.55, 1.0, 0.6) if green else Color(1.0, 0.8, 0.3)
	var ring := Time.get_ticks_msec() * 0.004
	for k in 2:
		var u := fposmod(ring + k * 0.5, 1.0)
		ci.draw_arc(Vector2(x, y + 0.5), 6.0 + u * 12.0, PI * 1.05, TAU * 0.975, 16,
			Color(col, (0.5 + 0.4 * f) * (1.0 - u)), 1.0)
	ci.draw_line(Vector2(x - 9, y), Vector2(x + 9, y), Color(col, 0.35 + 0.4 * f), 1.0)


const SPLASH_TICKS := 45  ## how long a splash lasts
const SPLASH_G := 0.11  ## px/tick² on the droplets and debris


## A splash where the hand breaks the surface at `at`, thrown along `dir` (the way the arm
## is moving: out of the floor, or straight up as it sinks back). `age` in ticks. `debris`:
## also fling out a couple of bones and a skull (bone river) or fat blobs (lava).
static func draw_splash(ci: CanvasItem, at: Vector2, dir: Vector2, age: float, seed: int, debris: bool) -> void:
	if age < 0.0 or age > SPLASH_TICKS:
		return
	var bones := kind() == "bones"
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var aim := atan2(dir.x, -dir.y)
	var col_a := Color(0.62, 0.92, 0.62) if bones else COL_LAVA_HI
	var col_b := Color(0.28, 0.50, 0.32) if bones else COL_LAVA
	var fade := clampf(1.3 - age / SPLASH_TICKS, 0.0, 1.0)
	# Droplets in a fan along the throw, falling back under gravity.
	for i in 16:
		var ang := aim + rng.randf_range(-0.6, 0.6)
		var v := Vector2(sin(ang), -cos(ang)) * rng.randf_range(0.9, 2.5)
		var p := at + v * age + Vector2(0, 0.5 * SPLASH_G * age * age)
		if p.y > at.y + 1.0:
			continue
		var sz := 3.0 if i % 4 == 0 else 2.0
		ci.draw_rect(Rect2((p - Vector2(sz, sz) * 0.5).round(), Vector2(sz, sz)), Color(col_a if i % 2 else col_b, fade))
	# The surface jumps up in a little crown, then settles.
	if age < 12.0:
		var u := age / 12.0
		var hgt := sin(u * PI) * 5.0
		for k in [-1.0, 1.0]:
			ci.draw_line(at + Vector2(k * 3.0, 0), at + Vector2(k * (4.0 + u * 5.0), -hgt), Color(col_a, 1.0 - u), 1.0)
	if not debris:
		return
	# A couple of bones and a skull (or fat lava blobs), heavier, spinning as they fly.
	var tex := _bone_tex() if bones else null
	for i in 3:
		var ang := aim + rng.randf_range(-0.45, 0.45)
		var v := Vector2(sin(ang), -cos(ang)) * rng.randf_range(1.5, 2.3)
		var p := at + v * age + Vector2(0, 0.5 * SPLASH_G * 1.2 * age * age)
		if p.y > at.y + 2.0:
			continue
		if not bones:
			ci.draw_circle(p, 2.5, Color(COL_LAVA_HI, fade))
		elif i == 2:
			_skull(ci, p, 1.0, seed)
		elif tex != null:
			var spin := rng.randf_range(-0.35, 0.35) * age + rng.randf() * TAU
			ci.draw_set_transform(p, spin, Vector2(0.4, 0.4))
			ci.draw_texture(tex, -tex.get_size() * 0.5)
			ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
