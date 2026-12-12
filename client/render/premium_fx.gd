class_name PremiumFx
extends RefCounted
## Procedural premium effects (item.json "procedural"), drawn in code so they can do things a
## sprite sheet can't. Static, so the game (FxView, VictoryView, TrailView) and the Profile
## preview (RiderShowcase) draw exactly the same thing. Visual only.
##
##   black_hole (death): the rider shatters into chunks of its own sprites, a black hole opens
##       where it died and swirls every chunk in, then collapses with a flash. ~1.2 s.
##   sonic (dash): breaking the sound barrier: a blue streak with a white core from where the
##       dash started, a shock ring there, Mach rings left along the path and a vapor cone at
##       the nose. Its item has hides_trail, so the movement trail is off while it plays.

const BH_TICKS := 72
const BH_BURST := 10  ## chunks fly out for this long before the hole pulls them in
const BH_OPEN := 6
const BH_COLLAPSE := 58
const BH_RADIUS := 9.0  ## game px
const BH_RING := Color(0.62, 0.35, 1.0)
const SONIC_CORE := Color(1, 1, 1)
const SONIC_GLOW := Color(0.45, 0.82, 1.0)
const SONIC_RING_EVERY := 16.0  ## game px between Mach rings


## Chunks of a rider's current layers (RiderView.layer_parts + FxView.chunks_for).
static func capture(view: RiderView) -> Array:
	var out: Array = []
	if view == null:
		return out
	for part in view.layer_parts():
		part["chunks"] = FxView.chunks_for(part["tex"])
		out.append(part)
	return out


## Black-hole death at `origin` (game px), `age` ticks in. False once it has finished.
static func draw_black_hole(ci: CanvasItem, parts: Array, origin: Vector2, age: float, seed: int) -> bool:
	if age < 0.0 or age >= BH_TICKS:
		return false
	# Hole radius: opens, holds, collapses.
	var r := 0.0
	if age >= BH_OPEN and age < BH_COLLAPSE:
		r = BH_RADIUS * clampf((age - BH_OPEN) / 10.0, 0.0, 1.0)
	elif age >= BH_COLLAPSE:
		r = BH_RADIUS * (1.0 - (age - BH_COLLAPSE) / float(BH_TICKS - BH_COLLAPSE))
	if r > 0.3:
		# Glow, accretion ring (rotating dashes) and the black core.
		ci.draw_circle(origin, r * 2.2, Color(BH_RING, 0.10))
		ci.draw_circle(origin, r * 1.6, Color(BH_RING, 0.18))
		for j in 12:
			var a0 := TAU * j / 12.0 + age * 0.22
			ci.draw_arc(origin, r * 1.35, a0, a0 + 0.32, 4, Color(0.85, 0.7, 1.0, 0.9), 1.2)
		for j in 7:
			var a0 := TAU * j / 7.0 - age * 0.15
			ci.draw_arc(origin, r * 1.75, a0, a0 + 0.25, 4, Color(BH_RING, 0.6), 1.0)
		ci.draw_circle(origin, r, Color(0, 0, 0))
		ci.draw_arc(origin, r, 0.0, TAU, 24, Color(1, 0.9, 1.0, 0.8), 1.0)
	# Chunks: burst out, then spiral in and shrink as they cross the event horizon.
	var k := Cosmetics.ART_SCALE
	var i := 0
	for part in parts:
		var tex: Texture2D = part["tex"]
		var flip: bool = part["flip"]
		var center: Vector2 = part["center"]
		for c in part["chunks"]:
			var off: Vector2 = c["off"] * k
			if flip:
				off.x = -off.x
			var rel := center + off
			var rnd := FxView.hash01(seed * 7919 + i * 31 + 3)
			var rnd2 := FxView.hash01(seed * 131 + i * 97 + 11)
			var dir := rel.normalized() if rel.length() > 0.5 else Vector2(rnd - 0.5, -1).normalized()
			var burst := minf(age, BH_BURST)
			var out := rel + dir * (1.0 + 1.6 * rnd) * burst * (1.0 - burst / (2.4 * BH_BURST))
			var pos := origin + out
			var sc := 1.0
			if age > BH_BURST:
				# Pull in: each chunk takes a slightly different time and swirls around.
				var pull := clampf((age - BH_BURST) / (28.0 + 14.0 * rnd2), 0.0, 1.0)
				var e := pull * pull
				var ang := e * (2.2 + 1.5 * rnd)
				pos = origin + out.rotated(ang) * (1.0 - e)
				sc = 1.0 - e
				if sc <= 0.05:
					i += 1
					continue
			var src: Rect2 = c["src"]
			var spin := (rnd2 - 0.5) * 0.5 * age
			ci.draw_set_transform(pos, spin, Vector2((-k if flip else k) * sc, k * sc))
			ci.draw_texture_rect_region(tex, Rect2(-src.size * 0.5, src.size), src)
			i += 1
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	# Collapse flash.
	if age >= BH_COLLAPSE:
		var fk := (age - BH_COLLAPSE) / float(BH_TICKS - BH_COLLAPSE)
		ci.draw_arc(origin, 3.0 + fk * 26.0, 0.0, TAU, 32, Color(0.9, 0.8, 1.0, 1.0 - fk), 2.0)
		ci.draw_circle(origin, 3.0 * (1.0 - fk), Color(1, 1, 1, 1.0 - fk))
	return true


## Sound-barrier dash: rider at `head`, dashing along `dir` (+1/-1), `length` game px since the
## dash began, `age` ticks since it began, `dashing` while it lasts, `fade` 1 -> 0 after.
static func draw_sonic(ci: CanvasItem, head: Vector2, dir: float, length: float, age: int,
		dashing: bool, fade: float) -> void:
	var start := head - Vector2(dir * length, 0)
	# Streak: glow, then a white core, thinning toward the start.
	if length > 2.0:
		var steps := 8
		for s in steps:
			var u0 := float(s) / steps
			var u1 := float(s + 1) / steps
			var a := start.lerp(head, u0)
			var b := start.lerp(head, u1)
			var k := 0.25 + 0.75 * u1
			var w := 1.5 + 4.5 * u1
			ci.draw_line(a, b, Color(SONIC_GLOW, 0.3 * fade * k), w + 6.0)
			ci.draw_line(a, b, Color(SONIC_GLOW, 0.9 * fade * k), w)
			ci.draw_line(a, b, Color(SONIC_CORE, fade * k), maxf(1.0, w * 0.45))
	# Shock ring where the dash broke the barrier.
	if age < 22:
		var t := age / 22.0
		_ellipse(ci, start, 2.0 + t * 10.0, 5.0 + t * 22.0, Color(1, 1, 1, (1.0 - t) * 0.9), 2.0)
		_ellipse(ci, start, 1.0 + t * 6.0, 3.0 + t * 14.0, Color(SONIC_GLOW, (1.0 - t) * 0.8), 1.5)
	# Mach rings along the path, each a little younger toward the rider.
	var n := int(length / SONIC_RING_EVERY)
	for i in range(1, n + 1):
		var x := SONIC_RING_EVERY * i
		var ring_age := float(age) * (1.0 - x / maxf(length, 1.0))
		var t := clampf(ring_age / 16.0, 0.0, 1.0)
		if t >= 1.0:
			continue
		_ellipse(ci, start + Vector2(dir * x, 0), 2.0 + t * 3.0, 5.0 + t * 12.0,
			Color(SONIC_GLOW, (1.0 - t) * fade), 1.5)
	# Vapor cone at the nose while dashing.
	if dashing:
		var nose := head + Vector2(dir * 22.0, -2.0)
		ci.draw_circle(nose, 3.0, Color(1, 1, 1, 0.8))
		for layer in 2:
			var pts := PackedVector2Array()
			var spread := 13.0 + layer * 5.0
			for j in 11:
				var y := (j / 10.0 - 0.5) * 2.0 * spread
				var x := (y * y) / (spread * 1.6)
				pts.append(nose + Vector2(-dir * (x + layer * 3.0), y))
			ci.draw_polyline(pts, Color(1, 1, 1, 0.95 - layer * 0.35), 2.0 - layer * 0.5)


static func _ellipse(ci: CanvasItem, c: Vector2, rx: float, ry: float, col: Color, w: float) -> void:
	var pts := PackedVector2Array()
	for j in 21:
		var a := TAU * j / 20.0
		pts.append(c + Vector2(cos(a) * rx, sin(a) * ry))
	ci.draw_polyline(pts, col, w)
