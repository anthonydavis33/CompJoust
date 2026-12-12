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
## The Grave Grip hand art's own colours, so the forearm bones read as the same skeleton.
const ART_BONE := Color8(250, 244, 228)
const ART_BONE_SHADE := Color8(226, 212, 178)
const ART_OUTLINE := Color(0.04, 0.04, 0.03)
## The rotted burial wrap that binds the wrist and hides the join.
const RAG := Color(0.56, 0.51, 0.38)  ## grave-stained linen
const RAG_SHADE := Color(0.38, 0.35, 0.25)


static func kind() -> String:
	return Cosmetics.item(-1, "background").get("floor", "lava")


## The floor from `y` (its surface) down to the bottom of the screen.
static func draw_floor(ci: CanvasItem, y: float, time: float, w: float, h: float) -> void:
	if kind() == "bones":
		_bone_river(ci, y, time, w, h)
	else:
		_lava(ci, y, time, w, h)


## The hand is drawn in two layers around the rider it reaches for:
const FRONT := 0  ## arm, palm, fingers wrapped across the front, the wrist wrap
const BACK := 1  ## fingertips and thumb curled round behind the rider
## Closing frames 0 (open: the hand art) .. 3 (closed). From frame 1 the hand is drawn as
## jointed bones in the art's style: side-on to the rider, palm against them, fingers bending
## from pointing up to wrapping across the front, tips curling round behind (user reference:
## a skeleton hand gripping a candle).
const FOLD_CURL := [0.0, 0.4, 0.75, 1.0]
const FOLD_SCALE := [1.0, 1.12, 1.24, 1.3]  ## the hand lunges onto the rider as it closes
## Phalanx lengths (px at scale 1), index to little finger, and the metacarpal length.
const FINGER_LEN := [[9.0, 6.0, 4.5], [10.0, 7.0, 5.0], [9.0, 6.0, 4.5], [7.0, 5.0, 4.0]]
const PALM_LEN := 12.0


## The hand's limb from `base` (under the floor surface) to the wrist at `tip`, the hand on
## the wrist leaning along the arm. `fold`: closing frame 0 (open) .. 3 (closed round a
## rider). `f` 0..1: how close it is to grabbing (warning glow). `layer`: FRONT or BACK.
## `side`: which side of the rider the arm is on (-1 left, +1 right); the fingers wrap the
## other way. The FRONT layer must be clipped at the surface (HandFrontView does).
static func draw_limb(ci: CanvasItem, base: Vector2, tip: Vector2, fold: int, f: float, layer: int, side := 1) -> void:
	var dv := tip - base
	if dv.length() < 1.0:
		return
	fold = clampi(fold, 0, 3)
	var ang := atan2(dv.x, -dv.y)  # 0 = straight up
	if kind() == "bones":
		var tint := Color(1, 1, 1).lerp(Color(0.9, 1.0, 0.88), f)  # the same faint glow on hand and arm
		var sc: float = FOLD_SCALE[fold]
		if layer == FRONT:
			_arm_bones(ci, base, tip, tint)
		if fold == 0:
			if layer == FRONT:
				_open_hand(ci, tip, ang, tint)
		else:
			_grip_hand(ci, tip, dv.normalized(), Vector2(-side, 0), FOLD_CURL[fold], sc, tint, layer)
		if layer == FRONT:
			_wrist_rag(ci, tip, dv.normalized(), 12.0 * sc, 5)
	elif layer == FRONT:
		_troll_arm(ci, base, tip, ang, fold >= 2, COL_HAND.lerp(COL_HAND_WARN, f), true)


## Where the holding hand goes for a rider at `pos`: [rider centre, wrist (below the rider
## on the arm's side: the hand rises up that side, side-on), base (where it leaves the floor)].
static func hold_points(pos: Vector2, rider_h_px: float, side: int, lava_y: float) -> Array:
	var base := Vector2(pos.x + side * 26.0, lava_y + 4.0)
	var wrist := pos + Vector2(side * rider_h_px * 0.36, rider_h_px * 0.62)
	return [pos, wrist, base]


## The open hand art, its wrist (bottom edge, centred at 48% of its width) on the tip.
static func _open_hand(ci: CanvasItem, tip: Vector2, ang: float, tint: Color) -> void:
	var tex := _hand_tex(false)
	if tex == null:
		return
	ci.draw_set_transform(tip, ang, Vector2(BONE_HAND_SCALE, BONE_HAND_SCALE))
	ci.draw_texture(tex, Vector2(-tex.get_width() * 0.48, -tex.get_height() + 4.0), tint)
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## The gripping hand as bones: `d` up the arm, `across` the way the fingers wrap, `c` 0..1
## how far they have curled, `sc` its size.
static func _grip_hand(ci: CanvasItem, wrist: Vector2, d: Vector2, across: Vector2, c: float, sc: float, tint: Color, layer: int) -> void:
	var n := d.orthogonal()
	var a := n if n.dot(across) >= 0.0 else -n
	var segs: Array = []  # [from, to, width] for this layer
	var front := layer == FRONT
	var w := 1.7 * sc  # about the art's finger width
	tint = Color(1, 1, 1).lerp(tint, 0.5)  # flat fills show the glow more than the art does
	# Wrist bones and a thumb tucked round behind the rider.
	if front:
		for k in 3:
			segs.append([wrist + d * (1.5 + k * 1.2) * sc - a * (1.5 - k * 1.5) * sc, wrist + d * (2.5 + k * 1.2) * sc - a * (1.5 - k * 1.5) * sc, w * 1.2])
	elif c > 0.3:
		var t0 := wrist + d * 4.0 * sc + a * 1.0 * sc
		var t1 := t0 + (d * 0.55 + a * 0.83) * 8.0 * sc
		segs.append([t0, t1, w])
		segs.append([t1, t1 + (d * 0.1 + a * 0.99) * 6.0 * sc, w])
	for i in 4:
		# Knuckles: a row across the hand when open, stacked up its side when closed.
		var ku := lerpf(PALM_LEN, PALM_LEN - 5.0 + (3 - i) * 5.0, c) * sc  # gaps: the rider shows between
		var kv := lerpf((i - 1.5) * 4.2, -2.0 + i * 0.6, c) * sc
		var k := wrist + d * ku + a * kv
		if front:
			segs.append([wrist + d * 3.0 * sc + a * kv * 0.4, k, w])  # metacarpal
		var th := lerpf(0.0, deg_to_rad(58.0 + i * 5.0), c)  # rising across the rider, like the reference
		var bend := lerpf(deg_to_rad(8.0), deg_to_rad(34.0), c)  # then curling down round them
		var p := k
		var lens: Array = FINGER_LEN[i]
		for j in 3:
			var dir := d * cos(th) + a * sin(th)
			var q: Vector2 = p + dir * float(lens[j]) * sc
			# The fingertips go round behind the rider once the grip is closing.
			var behind := j == 2 and c >= 0.7
			if behind != front:
				segs.append([p, q, w * (1.0 - 0.18 * j)])  # tapering to the tip
			p = q
			th += bend
	_bones(ci, segs, tint)


## Bone segments in the hand art's style: black outline (all first, so they merge), cream
## fill, a shaded edge and knobbly joints.
static func _bones(ci: CanvasItem, segs: Array, tint: Color) -> void:
	for sg in segs:
		var wd: float = sg[2]
		ci.draw_line(sg[0], sg[1], ART_OUTLINE, wd + 1.6)
		ci.draw_circle(sg[0], wd * 0.5 + 1.1, ART_OUTLINE)
		ci.draw_circle(sg[1], wd * 0.5 + 1.1, ART_OUTLINE)
	for sg in segs:
		var wd: float = sg[2]
		var u := ((sg[1] as Vector2) - (sg[0] as Vector2)).normalized()
		# Pulled in at both ends so the outline shows as a dark line at every joint.
		var p0: Vector2 = sg[0] + u * 0.8
		var p1: Vector2 = sg[1] - u * 0.8
		var nn := u.orthogonal()
		ci.draw_line(p0, p1, ART_BONE * tint, wd * 0.7)  # slim shaft
		ci.draw_circle(p0, wd * 0.5 + 0.2, ART_BONE * tint)  # knobbly ends
		ci.draw_circle(p1, wd * 0.5 + 0.2, ART_BONE * tint)
		ci.draw_line(p0 + nn * wd * 0.25, p1 + nn * wd * 0.25, ART_BONE_SHADE * tint, 1.0)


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


## Radius and ulna, in the hand art's colours and black outline, spaced to meet the two
## forearm stubs at the bottom of the art. Outlines first so the pair reads as one shape.
static func _arm_bones(ci: CanvasItem, base: Vector2, tip: Vector2, tint: Color) -> void:
	var d := (tip - base).normalized()
	var n := d.orthogonal()
	var ends: Array = []
	for side in [-1.0, 1.0]:
		ends.append([base + n * side * 2.4, tip + n * side * 2.7])
	for e in ends:
		ci.draw_line(e[0], e[1], ART_OUTLINE, 5.0)
		ci.draw_circle(e[1], 2.4, ART_OUTLINE)  # the knobbly wrist end
	for e in ends:
		ci.draw_line(e[0], e[1], ART_BONE * tint, 3.0)
		ci.draw_circle(e[1], 1.6, ART_BONE * tint)
		ci.draw_line(e[0] + n * 0.9, e[1] + n * 0.9, ART_BONE_SHADE * tint, 1.0)  # shaded side


## A strip of rotted burial linen wound round the wrist (two turns, ragged edges) with a
## couple of tatters hanging off it that sway, so the hand and forearm read as one bound limb.
static func _wrist_rag(ci: CanvasItem, at: Vector2, d: Vector2, width: float, seed: int) -> void:
	var n := d.orthogonal()
	var hw := width * 0.5
	var c := at - d * 1.0  # centred just below the join
	var top := PackedVector2Array()
	var bottom := PackedVector2Array()
	var steps := 5
	for i in steps + 1:
		var u := -hw + width * i / steps
		top.append(c + n * u + d * (3.0 - 0.9 * FxView.hash01(seed * 13 + i)))
		bottom.append(c + n * u - d * (2.6 + 1.3 * FxView.hash01(seed * 29 + i)))
	var poly := top.duplicate()
	for i in range(steps, -1, -1):
		poly.append(bottom[i])
	# Tatters first (behind the wrap): flat strips hanging down under their own weight.
	var t := Time.get_ticks_msec() * 0.001
	for k in 2:
		var u := (-0.45 + 0.9 * k) * hw
		var p0 := c + n * u - d * 2.0
		var len := 6.0 + 3.0 * FxView.hash01(seed * 3 + k)
		var sway := sin(t * 2.6 + k * 2.1 + seed) * 1.5
		var down := (Vector2(0, 1) - d * 0.6).normalized()
		var p1 := p0 + down * len + Vector2(sway, 0)
		var side := Vector2(1.6, 0)
		var strip := PackedVector2Array([p0 - side, p0 + side, p1 + side * 0.4, p1 - side * 0.6])
		ci.draw_colored_polygon(strip, RAG_SHADE)
		var edge := strip.duplicate()
		edge.append(strip[0])
		ci.draw_polyline(edge, ART_OUTLINE, 1.0)
	ci.draw_colored_polygon(poly, RAG)
	# Two turns of the wrap: diagonal folds, a shaded band and a lit top edge.
	for k in 2:
		var off := -1.2 + 2.6 * k
		ci.draw_line(c + n * (-hw + 0.5) + d * (off - 1.2), c + n * (hw - 0.5) + d * (off + 0.8), RAG_SHADE, 1.0)
	ci.draw_polyline(top, RAG.lightened(0.22), 1.0)
	var outline := poly.duplicate()
	outline.append(poly[0])
	ci.draw_polyline(outline, ART_OUTLINE, 1.0)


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
