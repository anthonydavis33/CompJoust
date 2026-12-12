class_name DeathFloor
extends RefCounted
## The deadly floor and what rises out of it to grab a rider, themed per background (the
## background item's "floor" and "grab" keys). Visual only: the sim's lava surface and hand
## zone are the same for all.
##   lava   molten lava; a hand of cracked lava rock            (Dusk Peaks)
##   bones  a murky river of drifting bones; a skeletal hand    (Necropolis Temple)
##   void   a river of stars and nebula; a shadowy void hand    (Deep Space)
##   sea    dark storm water and wreckage; an anchor on a chain (Storm Sea)
## The grabber art (grab_open.png reaching, grip_0..2.png closing round the rider) lives in
## the background's folder, made by tools/art/make_grip.py, which also measures "grab".

const COL_LAVA := Color(0.95, 0.32, 0.05)
const COL_LAVA_HI := Color(1.0, 0.75, 0.2)
const COL_LAVA_DEEP := Color(0.55, 0.10, 0.03)
const COL_HAND := Color(0.30, 0.42, 0.22)
const COL_HAND_WARN := Color(0.85, 0.15, 0.1)

const RIVER_DEEP := Color(0.05, 0.08, 0.06)
const RIVER := Color(0.10, 0.17, 0.12)
const RIVER_HI := Color(0.45, 0.70, 0.45)
const VOID := Color(0.08, 0.04, 0.15)
const VOID_DEEP := Color(0.02, 0.01, 0.05)
const VOID_HI := Color(0.80, 0.60, 1.0)
const SEA := Color(0.07, 0.17, 0.21)
const SEA_DEEP := Color(0.02, 0.05, 0.08)
const SEA_BACK := Color(0.12, 0.26, 0.30)
const SEA_FOAM := Color(0.85, 0.95, 1.0)
const BONE := Color(0.86, 0.82, 0.70)
const BONE_DARK := Color(0.45, 0.40, 0.32)
const BONE_DEBRIS := 36  ## bones and skulls drifting in the river
## The skeletal hand art's own colours, so the forearm bones read as the same skeleton.
const ART_BONE := Color8(250, 244, 228)
const ART_BONE_SHADE := Color8(226, 212, 178)
const ART_OUTLINE := Color(0.04, 0.04, 0.03)
## The rotted burial wrap that binds the skeleton's wrist and hides the join.
const RAG := Color(0.56, 0.51, 0.38)  ## grave-stained linen
const RAG_SHADE := Color(0.38, 0.35, 0.25)
const ROCK := Color(0.13, 0.11, 0.11)
const CHAIN := Color(0.42, 0.29, 0.20)
const CHAIN_HI := Color(0.62, 0.45, 0.30)


static func _bg() -> Dictionary:
	return Cosmetics.item(-1, "background")


static func kind() -> String:
	return _bg().get("floor", "lava")


## Placement of the grabber art (see tools/art/make_grip.py measure()); empty: no art.
static func _geo() -> Dictionary:
	return _bg().get("grab", {})


static func _v(a) -> Vector2:
	return Vector2(float(a[0]), float(a[1]))


## Theme colours: surface highlight, splash droplets (light, dark), the reach line, and the
## glow the grabber takes on as it closes in.
static func _pal() -> Dictionary:
	match kind():
		"bones":
			return {"hi": Color(0.55, 1.0, 0.6), "a": Color(0.62, 0.92, 0.62), "b": Color(0.28, 0.50, 0.32),
				"zone": Color(0.5, 1.0, 0.55, 0.4), "glow": Color(0.9, 1.0, 0.88)}
		"void":
			return {"hi": VOID_HI, "a": Color(0.88, 0.75, 1.0), "b": Color(0.42, 0.22, 0.72),
				"zone": Color(0.78, 0.55, 1.0, 0.45), "glow": Color(0.95, 0.88, 1.0)}
		"sea":
			return {"hi": SEA_FOAM, "a": Color(0.9, 0.97, 1.0), "b": Color(0.35, 0.60, 0.70),
				"zone": Color(0.6, 0.9, 1.0, 0.4), "glow": Color(1, 1, 1)}
	return {"hi": COL_LAVA_HI, "a": COL_LAVA_HI, "b": COL_LAVA, "zone": Color(1, 0.2, 0.1, 0.45),
		"glow": Color(1.0, 0.92, 0.85)}


## The floor from `y` (its surface) down to the bottom of the screen.
static func draw_floor(ci: CanvasItem, y: float, time: float, w: float, h: float) -> void:
	match kind():
		"bones":
			_bone_river(ci, y, time, w, h)
		"void":
			_void_river(ci, y, time, w, h)
		"sea":
			_sea(ci, y, time, w, h)
		_:
			_lava(ci, y, time, w, h)


## The grabber is drawn in two layers around the rider it reaches for:
const FRONT := 0  ## arm and grabber, in front of the rider
const BACK := 1  ## nothing behind the rider at the moment (kept for themes that need it)


## The grabber's limb from `base` (under the floor surface) to the wrist at `tip`, the
## grabber on the wrist. `fold`: closing frame 0 (reaching: grab_open.png, leaning along the
## arm) .. 3 (closed round the rider: grip_2.png). `f` 0..1: how close it is to grabbing
## (glow). `layer`: FRONT or BACK. `side`: which side of the rider the arm is on (-1 left,
## +1 right): the grip art is drawn for the left and mirrored. The FRONT layer must be
## clipped at the surface (HandFrontView does).
static func draw_limb(ci: CanvasItem, base: Vector2, tip: Vector2, fold: int, f: float, layer: int, side := 1) -> void:
	var dv := tip - base
	if dv.length() < 1.0 or layer != FRONT:
		return
	fold = clampi(fold, 0, 3)
	var ang := atan2(dv.x, -dv.y)  # 0 = straight up
	var g := _geo()
	var open_tex := Cosmetics.tex(_bg(), "grab_open.png")
	if g.is_empty() or open_tex == null:
		_troll_arm(ci, base, tip, ang, fold >= 2, COL_HAND.lerp(COL_HAND_WARN, f), true)
		return
	var tint := Color(1, 1, 1).lerp(_pal()["glow"], f)
	var grip := Cosmetics.tex(_bg(), "grip_%d.png" % (fold - 1)) if fold > 0 else null
	var width: float = float(g.get("arm_w", 10.0)) if grip != null else float(g.get("open_w", 10.0))
	_arm(ci, base, tip, width, tint)
	if grip != null:
		# The grip art, placed by its forearm's exit point on the arm's end (the tip).
		var sc := float(g["scale"])
		var sx := sc * (1.0 if side < 0 else -1.0)
		var anchor := _v(g["anchor"])
		var ex := _v(g["exit"])
		var centre := tip - Vector2((ex.x - anchor.x) * sx, (ex.y - anchor.y) * sc)
		ci.draw_set_transform(centre, 0.0, Vector2(sx, sc))
		ci.draw_texture(grip, -anchor, Color(1, 1, 1).lerp(tint, 0.5))  # the art shows the glow strongly
		ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	else:
		var osc := float(g["open_scale"])
		ci.draw_set_transform(tip, ang, Vector2(osc, osc))
		ci.draw_texture(open_tex, -_v(g["open_wrist"]), tint)
		ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	if kind() == "bones":
		_wrist_rag(ci, tip, dv.normalized(), maxf(12.0, width), 5)


## Where the holding grabber goes for a rider at `pos`: [rider centre, wrist (where the grip
## art's forearm meets the arm, low on the arm's side), base (where the arm leaves the floor:
## straight on along the art's forearm, so the wrist doesn't bend)].
static func hold_points(pos: Vector2, _rider_h_px: float, side: int, lava_y: float) -> Array:
	var g := _geo()
	if g.is_empty():
		var b := Vector2(pos.x + side * 26.0, lava_y + 4.0)
		return [pos, pos + Vector2(side * 6.0, 14.0), b]
	var sc := float(g["scale"])
	var sx := sc * (1.0 if side < 0 else -1.0)
	var anchor := _v(g["anchor"])
	var ex := _v(g["exit"])
	var fa := _v(g["forearm"])
	var wrist := pos + Vector2((ex.x - anchor.x) * sx, (ex.y - anchor.y) * sc)
	var down := Vector2(fa.x * signf(sx), fa.y).normalized()
	var t := maxf(4.0, (lava_y + 4.0 - wrist.y) / down.y)
	return [pos, wrist, wrist + down * t]


## The arm from the floor up to the grabber, in the theme's own material, `w` wide at the top.
static func _arm(ci: CanvasItem, base: Vector2, tip: Vector2, w: float, tint: Color) -> void:
	match kind():
		"bones":
			_arm_bones(ci, base, tip, tint)
		"void":
			_arm_void(ci, base, tip, minf(w, 22.0))  # its measured trail is very wide
		"sea":
			_arm_chain(ci, base, tip)
		_:
			_arm_rock(ci, base, tip, w)


## A forearm of black lava rock, wider at the bottom, with glowing cracks.
static func _arm_rock(ci: CanvasItem, base: Vector2, tip: Vector2, w: float) -> void:
	var d := (tip - base).normalized()
	var n := d.orthogonal()
	var hw := w * 0.5
	var poly := PackedVector2Array([base + n * hw * 1.15, tip + n * hw, tip - n * hw, base - n * hw * 1.15])
	ci.draw_colored_polygon(poly, ROCK)
	var edge := poly.duplicate()
	edge.append(poly[0])
	ci.draw_polyline(edge, ART_OUTLINE, 1.0)
	var t := Time.get_ticks_msec() * 0.001
	var glow := Color(COL_LAVA_HI, 0.75 + 0.25 * sin(t * 4.0))
	var length := (tip - base).length()
	for k in 2:
		var pts := PackedVector2Array()
		var u := 0.0
		var off := (-0.35 + 0.7 * k) * hw
		while u < length:
			pts.append(base + d * u + n * (off + (FxView.hash01(int(u) * 7 + k) - 0.5) * hw * 0.5))
			u += 5.0
		pts.append(tip + n * off * 0.8)
		ci.draw_polyline(pts, glow, 1.0)


## A trail of shadowy void stuff with a violet rim and a few stars drifting in it.
static func _arm_void(ci: CanvasItem, base: Vector2, tip: Vector2, w: float) -> void:
	var d := (tip - base).normalized()
	var n := d.orthogonal()
	var t := Time.get_ticks_msec() * 0.001
	var length := (tip - base).length()
	var left := PackedVector2Array()
	var right := PackedVector2Array()
	var steps := maxi(2, int(length / 4.0))
	for i in steps + 1:
		var u := float(i) / steps
		var p := base.lerp(tip, u)
		var hw := w * 0.5 * (1.15 - 0.15 * u)
		var wob := sin(t * 3.0 + u * 9.0) * 1.2
		left.append(p + n * (hw + wob))
		right.append(p - n * (hw - wob))
	var poly := left.duplicate()
	for i in range(right.size() - 1, -1, -1):
		poly.append(right[i])
	ci.draw_colored_polygon(poly, Color(0.20, 0.09, 0.34))
	ci.draw_polyline(left, Color(VOID_HI, 0.9), 1.0)
	ci.draw_polyline(right, Color(VOID_HI, 0.6), 1.0)
	for k in 8:
		var u := fposmod(FxView.hash01(k * 13) + t * 0.15, 1.0)
		var p := base.lerp(tip, u) + n * (FxView.hash01(k * 31) - 0.5) * w * 0.7
		var a := 0.5 + 0.5 * sin(t * 5.0 + k)
		ci.draw_rect(Rect2(p.round(), Vector2.ONE), Color(1, 1, 1, a))


## The anchor's iron chain: links alternating face-on (rings) and edge-on (bars).
static func _arm_chain(ci: CanvasItem, base: Vector2, tip: Vector2) -> void:
	var d := (tip - base).normalized()
	var ang := atan2(d.x, -d.y)
	var length := (tip - base).length()
	var u := 0.0
	var i := 0
	while u < length:
		var p := base + d * (u + 3.0)
		ci.draw_set_transform(p, ang, Vector2.ONE)
		if i % 2 == 0:
			ci.draw_rect(Rect2(-3, -4, 6, 8), ART_OUTLINE, false, 1.0)
			ci.draw_rect(Rect2(-2, -3, 4, 6), CHAIN, false, 1.0)
			ci.draw_line(Vector2(-2, -3), Vector2(-2, 2), CHAIN_HI, 1.0)
		else:
			ci.draw_rect(Rect2(-1.5, -4.5, 3, 9), ART_OUTLINE)
			ci.draw_rect(Rect2(-0.5, -3.5, 1, 7), CHAIN_HI)
		ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		u += 6.0
		i += 1


## The dashed line marking the hand's reach.
static func draw_zone_line(ci: CanvasItem, y: float, w: float) -> void:
	var col: Color = _pal()["zone"]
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
	# Cooler and darker with depth, in bands.
	var band := 0
	while y + 5.0 + band * 6.0 < h:
		ci.draw_rect(Rect2(0, y + 5.0 + band * 6.0, w, 6.0), COL_LAVA.lerp(COL_LAVA_DEEP, minf(1.0, 0.2 + band * 0.18)))
		band += 1
	# Dark crust plates drifting on the surface, with glowing seams.
	for i in 9:
		var cx := fposmod(FxView.hash01(i * 17) * (w + 60.0) + time * (4.0 + 3.0 * FxView.hash01(i)), w + 60.0) - 30.0
		var cw := 10.0 + 14.0 * FxView.hash01(i * 5)
		var cy := y + 1.0 + sin(time * 2.0 + i) * 0.6
		ci.draw_rect(Rect2(cx, cy, cw, 2.0), Color(0.25, 0.07, 0.03))
		ci.draw_rect(Rect2(cx + 1, cy + 2.0, cw - 2, 1.0), Color(0.45, 0.10, 0.03))
	ci.draw_polyline(pts.slice(1, pts.size() - 1), COL_LAVA_HI, 1.0)
	# Bubbles that swell and pop.
	for j in 5:
		var period := 1.8 + j * 0.7
		var u := fposmod(time + j * 0.9, period) / period
		if u < 0.3:
			var bx := FxView.hash01(int(time / period) * 11 + j) * w
			ci.draw_arc(Vector2(bx, y), 1.0 + u * 8.0, PI, TAU, 8, Color(COL_LAVA_HI, 1.0 - u * 3.0), 1.0)


# ---------------------------------------------------------------- void river

static func _void_river(ci: CanvasItem, y: float, time: float, w: float, h: float) -> void:
	var pts := PackedVector2Array()
	pts.append(Vector2(0, h))
	var x := 0.0
	while x <= w:
		pts.append(Vector2(x, _surface(x, y, time)))
		x += 6.0
	pts.append(Vector2(w, h))
	ci.draw_colored_polygon(pts, VOID)
	var band := 0
	while y + 6.0 + band * 7.0 < h:
		ci.draw_rect(Rect2(0, y + 6.0 + band * 7.0, w, 7.0), VOID.lerp(VOID_DEEP, minf(1.0, 0.3 + band * 0.2)))
		band += 1
	# Slow nebula clouds in the flow.
	for i in 7:
		var nx := fposmod(FxView.hash01(i * 41) * (w + 80.0) + time * (3.0 + 2.0 * FxView.hash01(i * 3)), w + 80.0) - 40.0
		var ny := y + 8.0 + FxView.hash01(i * 7) * maxf(0.0, minf(26.0, h - y - 8.0))
		var col := Color(0.55, 0.25, 0.85, 0.035) if i % 2 == 0 else Color(0.20, 0.55, 0.75, 0.03)
		var rad := 9.0 + 10.0 * FxView.hash01(i * 13)
		for k in 3:  # soft: stacked fading discs
			ci.draw_circle(Vector2(nx, ny), rad * (1.0 - k * 0.3), col)
	# Stars drifting in it, twinkling; a few bright ones get a cross.
	for i in 60:
		var r1 := FxView.hash01(i * 31 + 2)
		var sx := fposmod(r1 * (w + 20.0) + time * (2.0 + 6.0 * FxView.hash01(i * 7)), w + 20.0) - 10.0
		var sy := _surface(sx, y, time) + 2.0 + FxView.hash01(i * 19) * maxf(0.0, h - y - 4.0)
		var a := 0.35 + 0.65 * absf(sin(time * (1.5 + r1 * 2.0) + i))
		ci.draw_rect(Rect2(Vector2(sx, sy).round(), Vector2.ONE), Color(1, 1, 1, a))
		if i % 12 == 0:
			ci.draw_rect(Rect2(Vector2(sx - 1, sy).round(), Vector2(3, 1)), Color(VOID_HI, a * 0.7))
			ci.draw_rect(Rect2(Vector2(sx, sy - 1).round(), Vector2(1, 3)), Color(VOID_HI, a * 0.7))
	# A glowing violet surface.
	var line := pts.slice(1, pts.size() - 1)
	ci.draw_polyline(line, Color(VOID_HI, 0.25), 3.0)
	ci.draw_polyline(line, Color(VOID_HI, 0.85), 1.0)


# ---------------------------------------------------------------- storm sea

static func _sea_surface(x: float, y: float, time: float) -> float:
	return y + sin(x * 0.06 + time * 1.6) * 1.8 + sin(x * 0.15 - time * 2.3) * 0.7


static func _sea(ci: CanvasItem, y: float, time: float, w: float, h: float) -> void:
	# A darker swell behind, then the near water.
	var back := PackedVector2Array()
	back.append(Vector2(0, h))
	var x := 0.0
	while x <= w:
		back.append(Vector2(x, y - 2.0 + sin(x * 0.045 - time * 1.1) * 2.0))
		x += 6.0
	back.append(Vector2(w, h))
	ci.draw_colored_polygon(back, SEA_BACK)
	var pts := PackedVector2Array()
	pts.append(Vector2(0, h))
	x = 0.0
	while x <= w:
		pts.append(Vector2(x, _sea_surface(x, y, time)))
		x += 4.0
	pts.append(Vector2(w, h))
	ci.draw_colored_polygon(pts, SEA)
	var band := 0
	while y + 5.0 + band * 7.0 < h:
		ci.draw_rect(Rect2(0, y + 5.0 + band * 7.0, w, 7.0), SEA.lerp(SEA_DEEP, minf(1.0, 0.25 + band * 0.2)))
		band += 1
	# Light glancing off the chop.
	for j in 12:
		var sy := y + 6.0 + FxView.hash01(j * 23 + 4) * maxf(0.0, minf(40.0, h - y - 8.0))
		var sx := fposmod(FxView.hash01(j * 29 + 6) * w - time * (8.0 + j), w + 40.0) - 20.0
		ci.draw_line(Vector2(sx, sy), Vector2(sx + 6.0 + 6.0 * FxView.hash01(j), sy), Color(0.55, 0.80, 0.85, 0.12), 1.0)
	# Wreckage bobbing on the swell: planks and a barrel.
	for i in 4:
		var wx := fposmod(FxView.hash01(i * 37) * (w + 60.0) + time * (3.0 + 2.0 * i), w + 60.0) - 30.0
		var wy := _sea_surface(wx, y, time) + 1.0
		var tilt := sin(time * 1.3 + i * 2.0) * 0.25
		ci.draw_set_transform(Vector2(wx, wy), tilt, Vector2.ONE)
		if i == 3:  # barrel, half sunk
			ci.draw_rect(Rect2(-5, -4, 10, 7), ART_OUTLINE)
			ci.draw_rect(Rect2(-4, -3, 8, 5), Color(0.42, 0.27, 0.15))
			ci.draw_rect(Rect2(-2, -3, 1, 5), Color(0.25, 0.22, 0.20))
			ci.draw_rect(Rect2(2, -3, 1, 5), Color(0.25, 0.22, 0.20))
		else:  # plank
			var pl := 10.0 + 6.0 * FxView.hash01(i * 3)
			ci.draw_rect(Rect2(-pl * 0.5 - 1, -2, pl + 2, 4), ART_OUTLINE)
			ci.draw_rect(Rect2(-pl * 0.5, -1, pl, 2), Color(0.45, 0.32, 0.20))
		ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	# Foam on the crests.
	var line := pts.slice(1, pts.size() - 1)
	ci.draw_polyline(line, Color(SEA_FOAM, 0.45), 1.0)
	x = 0.0
	while x <= w:
		if sin(x * 0.06 + time * 1.6) < -0.75:
			var fy := _sea_surface(x, y, time)
			ci.draw_rect(Rect2(Vector2(x, fy - 1.0).round(), Vector2(3, 1)), Color(SEA_FOAM, 0.85))
			ci.draw_rect(Rect2(Vector2(x + 1, fy).round(), Vector2(2, 1)), Color(SEA_FOAM, 0.5))
		x += 3.0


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


## Ripples where an arm breaks the surface at `x`; brighter as `f` nears 1.
static func draw_ripples(ci: CanvasItem, x: float, y: float, f: float) -> void:
	var col: Color = _pal()["hi"]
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
## also fling out a couple of bones and a skull (bone river), fat blobs (lava), stars (void)
## or foam (sea).
static func draw_splash(ci: CanvasItem, at: Vector2, dir: Vector2, age: float, seed: int, debris: bool) -> void:
	if age < 0.0 or age > SPLASH_TICKS:
		return
	var fk := kind()
	var bones := fk == "bones"
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var aim := atan2(dir.x, -dir.y)
	var pal := _pal()
	var col_a: Color = pal["a"]
	var col_b: Color = pal["b"]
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
	# A couple of bones and a skull (or fat lava blobs, stars, foam), heavier, spinning as they fly.
	var tex := _bone_tex() if bones else null
	for i in 3:
		var ang := aim + rng.randf_range(-0.45, 0.45)
		var v := Vector2(sin(ang), -cos(ang)) * rng.randf_range(1.5, 2.3)
		var p := at + v * age + Vector2(0, 0.5 * SPLASH_G * 1.2 * age * age)
		if p.y > at.y + 2.0:
			continue
		if fk == "void":
			ci.draw_rect(Rect2((p - Vector2(1.5, 0)).round(), Vector2(3, 1)), Color(1, 1, 1, fade))
			ci.draw_rect(Rect2((p - Vector2(0, 1.5)).round(), Vector2(1, 3)), Color(1, 1, 1, fade))
		elif fk == "sea":
			ci.draw_circle(p, 2.0, Color(SEA_FOAM, fade))
		elif not bones:
			ci.draw_circle(p, 2.5, Color(COL_LAVA_HI, fade))
		elif i == 2:
			_skull(ci, p, 1.0, seed)
		elif tex != null:
			var spin := rng.randf_range(-0.35, 0.35) * age + rng.randf() * TAU
			ci.draw_set_transform(p, spin, Vector2(0.4, 0.4))
			ci.draw_texture(tex, -tex.get_size() * 0.5)
			ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
