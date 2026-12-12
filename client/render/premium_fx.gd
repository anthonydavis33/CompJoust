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


# ---------------------------------------------------------------- hits
## Both play in the moment right after the hit, while the loser is knocked back.

const SLASH_TICKS := 34
const EXPLO_TICKS := 46
const SCREEN := Rect2(0, 0, 640, 360)


## Iaido Slash: the screen dims for an instant and one razor-straight cut crosses the whole
## screen through the hit point at a random angle, then splits apart and fades.
static func draw_slash(ci: CanvasItem, at: Vector2, age: float, seed: int) -> bool:
	if age < 0.0 or age >= SLASH_TICKS:
		return false
	var ang := (FxView.hash01(seed * 977 + 13) - 0.5) * 1.6  # within about +-45 degrees of level
	if FxView.hash01(seed * 31 + 7) < 0.5:
		ang += PI * 0.5 * (1.0 if ang < 0.0 else -1.0) * 0.6
	var d := Vector2.from_angle(ang)
	var nrm := Vector2(-d.y, d.x)
	# The moment: a quick dim of the whole screen.
	if age < 8:
		ci.draw_rect(SCREEN, Color(0, 0, 0.05, 0.45 * (1.0 - age / 8.0)))
	# The cut draws across in 3 ticks, holds, then the two edges part and fade.
	var reach := 760.0 * clampf((age + 1.0) / 3.0, 0.0, 1.0)
	var a := at - d * 380.0
	var b := a + d * reach
	var t := clampf((age - 6.0) / (SLASH_TICKS - 6.0), 0.0, 1.0)
	var part := 1.0 + t * 5.0
	var fade := 1.0 - t
	var w := lerpf(5.0, 1.0, t)
	for side in [-1.0, 1.0]:
		var o: Vector2 = nrm * side * part * (0.0 if age < 6 else 1.0)
		ci.draw_line(a + o, b + o, Color(0.55, 0.85, 1.0, 0.35 * fade), w + 4.0)
		ci.draw_line(a + o, b + o, Color(1, 1, 1, 0.95 * fade), w * (0.5 if age >= 6 else 1.0))
	# Thin speed lines alongside, and a flash at the hit point.
	for k in 3:
		var off := (FxView.hash01(seed * 7 + k) - 0.5) * 40.0
		var ln := 60.0 + 80.0 * FxView.hash01(seed * 11 + k)
		var c := at + nrm * off + d * (FxView.hash01(seed * 5 + k) - 0.5) * 120.0 + d * age * 6.0
		ci.draw_line(c - d * ln * 0.5, c + d * ln * 0.5, Color(1, 1, 1, 0.5 * fade), 1.0)
	if age < 6:
		ci.draw_circle(at, 9.0 - age, Color(1, 1, 1, 0.9 - age * 0.15))
	return true


## Backblast: the hit blows up BEHIND the loser (the side away from the attacker): a white
## flash, a fireball that rolls outward, flame jets pushed away, sparks and rising smoke.
static func draw_explosion(ci: CanvasItem, at: Vector2, away: float, age: float, seed: int) -> bool:
	if age < 0.0 or age >= EXPLO_TICKS:
		return false
	var c := at + Vector2(away * 16.0, -2.0)
	var t := age / EXPLO_TICKS
	if age < 4:
		ci.draw_rect(SCREEN, Color(1, 0.9, 0.7, 0.25 * (1.0 - age / 4.0)))
	# Shock ring.
	if age < 16:
		var rt := age / 16.0
		ci.draw_arc(c, 6.0 + rt * 34.0, 0, TAU, 32, Color(1, 0.95, 0.8, 0.8 * (1.0 - rt)), 2.0)
	# Smoke puffs (drawn first, behind the fire), rising and growing.
	for k in 7:
		var h := FxView.hash01(seed * 13 + k)
		var st := clampf((age - 6.0 - k) / 36.0, 0.0, 1.0)
		if st <= 0.0 or st >= 1.0:
			continue
		var dir := Vector2(away * (0.4 + h), -0.6 - h * 0.5).normalized()
		var sp := c + dir * (8.0 + st * 22.0) + Vector2(0, -st * 10.0)
		ci.draw_circle(sp, 4.0 + st * 7.0, Color(0.18, 0.15, 0.17, 0.55 * (1.0 - st)))
	# Fireball: layered circles, hot core shrinking first.
	var grow := clampf(age / 6.0, 0.0, 1.0)
	var die := clampf((age - 10.0) / 20.0, 0.0, 1.0)
	var r := 14.0 * grow * (1.0 - die * 0.6)
	if r > 0.5 and die < 1.0:
		var lobes := 6
		for k in lobes:
			var la := TAU * k / lobes + seed
			var lp := c + Vector2.from_angle(la) * r * 0.55 + Vector2(away * r * 0.3, 0)
			ci.draw_circle(lp, r * 0.6, Color(0.85, 0.2, 0.05, 0.9 * (1.0 - die)))
		ci.draw_circle(c, r, Color(1.0, 0.45, 0.08, 0.95 * (1.0 - die)))
		ci.draw_circle(c, r * 0.65 * (1.0 - die), Color(1.0, 0.85, 0.3, 1.0 - die))
		ci.draw_circle(c, r * 0.35 * (1.0 - die * 1.5), Color(1, 1, 0.9, 1.0 - die))
	# Flame jets blasting away from the attacker.
	for k in 5:
		var h := FxView.hash01(seed * 29 + k * 3)
		var jt := clampf(age / (10.0 + 8.0 * h), 0.0, 1.0)
		if jt >= 1.0:
			continue
		var dir := Vector2(away, (h - 0.5) * 1.4).normalized()
		var tip := c + dir * (10.0 + jt * (26.0 + 16.0 * h))
		ci.draw_line(c + dir * 6.0, tip, Color(1, 0.6 * (1.0 - jt) + 0.2, 0.1, 0.9 * (1.0 - jt)), 3.0 * (1.0 - jt) + 1.0)
	# Sparks with gravity.
	for k in 10:
		var h := FxView.hash01(seed * 53 + k * 7)
		var h2 := FxView.hash01(seed * 71 + k * 11)
		var v := Vector2(away * (0.6 + 1.6 * h), -1.2 - 1.4 * h2) * 1.6
		var sp := c + v * age + Vector2(0, 0.06 * age * age)
		var a := 1.0 - t
		ci.draw_rect(Rect2(sp.floor(), Vector2(2, 2) if h > 0.6 else Vector2.ONE), Color(1, 0.8 + 0.2 * h2, 0.3, a))
	return true


# ---------------------------------------------------------------- Grave Grip death

const GRIP_TICKS := 70
const GRIP_OPEN := 8  ## the rip tears open
const GRIP_REACH := 20  ## the open hand comes out of the rip until here
const GRIP_CLOSE := 26  ## fist closed: the rider is gone
const GRIP_BACK := 48  ## the fist is back through the rip
const GRIP_SEAL := 62  ## the rip has closed


## A torn hole rips open in the background behind the rider, a giant bone hand reaches out,
## closes around the rider and pulls back through, and the rip seals.
static func draw_bone_hand(ci: CanvasItem, it: Dictionary, parts: Array, origin: Vector2, age: float,
		seed: int) -> bool:
	if age < 0.0 or age >= GRIP_TICKS:
		return false
	var rip_c := origin + Vector2(0, -4)
	# Rip size: tears open fast, holds, seals.
	var open := 0.0
	if age < GRIP_OPEN:
		open = age / GRIP_OPEN
	elif age < GRIP_BACK:
		open = 1.0
	elif age < GRIP_SEAL:
		open = 1.0 - (age - GRIP_BACK) / float(GRIP_SEAL - GRIP_BACK)
	if open > 0.02:
		_rip(ci, rip_c, open, seed, age)
	# The hand: grows out of the rip (from far away), grabs, shrinks back into it.
	var open_tex := Cosmetics.tex(it, "hand_open.png")
	var fist_tex := Cosmetics.tex(it, "hand_fist.png")
	var closed := age >= GRIP_CLOSE - 3
	var sc := 0.0
	var pos := rip_c
	if age < GRIP_REACH:
		var t := clampf((age - 3.0) / (GRIP_REACH - 3.0), 0.0, 1.0)
		sc = lerpf(0.08, 0.5, t * t * (3.0 - 2.0 * t))
	elif age < GRIP_CLOSE + 4:
		sc = 0.5 + 0.03 * sin((age - GRIP_REACH) * 1.3)  # squeeze
	elif age < GRIP_BACK:
		var t := (age - GRIP_CLOSE - 4.0) / float(GRIP_BACK - GRIP_CLOSE - 4)
		sc = lerpf(0.5, 0.05, t * t)
		pos = rip_c + Vector2(sin(age * 2.1) * (1.0 - t) * 1.5, 0)  # struggles
	# Rider: whole until the fist closes, drawn over the open hand (it's being reached for).
	var hand_tex := fist_tex if closed else open_tex
	if sc > 0.0 and hand_tex != null and not closed:
		_draw_hand(ci, hand_tex, pos, sc, seed)
	if not closed:
		var k := Cosmetics.ART_SCALE
		var shake := Vector2(sin(age * 3.0), 0) * (age / GRIP_CLOSE) * 1.5
		for part in parts:
			var tex: Texture2D = part["tex"]
			ci.draw_set_transform(origin + part["center"] + shake, 0.0,
				Vector2(-k if part["flip"] else k, k))
			ci.draw_texture(tex, -tex.get_size() * 0.5)
		ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	if sc > 0.0 and hand_tex != null and closed:
		_draw_hand(ci, hand_tex, pos, sc, seed)
	elif hand_tex == null and sc > 0.0:  # art missing: a plain bony claw
		ci.draw_circle(pos, 20.0 * sc, Color(0.92, 0.88, 0.76))
	# Puff of grave dust as the rip seals.
	if age >= GRIP_SEAL - 2 and age < GRIP_TICKS:
		var t := (age - GRIP_SEAL + 2.0) / float(GRIP_TICKS - GRIP_SEAL + 2)
		for j in 8:
			var a := TAU * j / 8.0 + seed
			ci.draw_circle(rip_c + Vector2.from_angle(a) * (3.0 + t * 14.0), 2.5 * (1.0 - t),
				Color(0.55, 0.5, 0.45, 0.7 * (1.0 - t)))
	return true


static func _draw_hand(ci: CanvasItem, tex: Texture2D, pos: Vector2, sc: float, seed: int) -> void:
	var tilt := (FxView.hash01(seed * 17 + 3) - 0.5) * 0.4
	ci.draw_set_transform(pos, tilt, Vector2(sc, sc))
	ci.draw_texture(tex, -tex.get_size() * 0.5)
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## A torn hole in the world: a jagged black opening with a pale torn edge and a red glow.
static func _rip(ci: CanvasItem, c: Vector2, open: float, seed: int, age: float) -> void:
	var rx := 17.0 * open
	var ry := 24.0 * minf(1.0, open * 1.4)
	var outer := PackedVector2Array()
	var inner := PackedVector2Array()
	var steps := 22
	for j in steps:
		var a := TAU * j / steps
		var jag := 0.7 + 0.45 * FxView.hash01(seed * 101 + j * 7)
		var p := c + Vector2(cos(a) * rx, sin(a) * ry) * jag
		outer.append(p + (p - c).normalized() * 2.5)
		inner.append(p)
	ci.draw_colored_polygon(outer, Color(0.82, 0.76, 0.66))  # torn edge (paper-like)
	ci.draw_colored_polygon(inner, Color(0.03, 0.0, 0.02))
	# Red glow from inside and a few embers.
	ci.draw_circle(c, minf(rx, ry) * 0.7, Color(0.45, 0.02, 0.05, 0.35))
	for j in 5:
		var h := FxView.hash01(seed * 7 + j)
		var e := c + Vector2((h - 0.5) * rx, (FxView.hash01(seed + j * 13) - 0.5) * ry - fposmod(age * 0.4 + h * 20, ry))
		ci.draw_rect(Rect2(e.floor(), Vector2.ONE), Color(1, 0.35, 0.2, 0.8 * open))
	inner.append(inner[0])
	ci.draw_polyline(inner, Color(0.35, 0.05, 0.08), 1.0)


# ---------------------------------------------------------------- bounces
## Equal-height clash: each rider's own bounce effect, drawn on their side of the contact.
## `dir` points from the contact toward that rider (the way they get pushed). For a ceiling
## bounce `dir` is Vector2.DOWN from the ceiling.

const SPRING_TICKS := 36
const PARRY_TICKS := 34


## Spring: a coil spring pops out of the contact point and shoves the rider away, then
## wobbles (boing) and fades.
static func draw_spring(ci: CanvasItem, at: Vector2, dir: Vector2, age: float) -> bool:
	if age < 0.0 or age >= SPRING_TICKS:
		return false
	var fade := 1.0 - clampf((age - 22.0) / 14.0, 0.0, 1.0)
	# Length: snaps out in 4 ticks, then a damped wobble.
	var ext := clampf(age / 4.0, 0.0, 1.0)
	var length := 3.0 + 17.0 * ext + 5.0 * sin(age * 0.9) * exp(-age * 0.12) * ext
	var nrm := Vector2(-dir.y, dir.x)
	var coils := 5
	var pts := PackedVector2Array([at])
	for j in coils * 2:
		var u := (j + 0.5) / (coils * 2)
		pts.append(at + dir * length * u + nrm * (4.0 if j % 2 == 0 else -4.0))
	var tip := at + dir * length
	pts.append(tip)
	var metal := Color(0.75, 0.78, 0.85, fade)
	ci.draw_polyline(pts, Color(0.2, 0.2, 0.26, fade), 3.0)  # dark outline
	ci.draw_polyline(pts, metal, 1.5)
	# Base plate at the contact and a pad on the end that does the shoving.
	ci.draw_line(at - nrm * 5.0, at + nrm * 5.0, Color(0.35, 0.35, 0.42, fade), 2.0)
	ci.draw_line(tip - nrm * 6.0, tip + nrm * 6.0, Color(0.95, 0.35, 0.3, fade), 3.0)
	ci.draw_line(tip - nrm * 6.0, tip + nrm * 6.0, Color(1, 0.75, 0.7, fade), 1.0)
	# "Boing" lines out of the pad.
	if age > 2.0 and age < 14.0:
		var a := 1.0 - (age - 2.0) / 12.0
		for side in [-1.0, 1.0]:
			var b0: Vector2 = tip + nrm * side * 8.0 + dir * 2.0
			ci.draw_line(b0, b0 + (dir + nrm * side * 0.8).normalized() * 6.0, Color(1, 1, 1, a), 1.0)
	return true


## Parry Cut: like the Iaido Slash, but one clean cut straight up and down between the two
## riders (or along the ceiling), splitting apart as they bounce off.
static func draw_parry(ci: CanvasItem, at: Vector2, dir: Vector2, age: float) -> bool:
	if age < 0.0 or age >= PARRY_TICKS:
		return false
	var line_dir := Vector2(-dir.y, dir.x).abs()  # across the push: vertical for a clash
	if age < 5:
		ci.draw_rect(SCREEN, Color(0, 0, 0.05, 0.3 * (1.0 - age / 5.0)))
	var reach := 150.0 * clampf((age + 1.0) / 3.0, 0.0, 1.0)
	var t := clampf((age - 8.0) / (PARRY_TICKS - 8.0), 0.0, 1.0)
	var fade := 1.0 - t
	var w := lerpf(4.0, 1.0, t)
	# Holds as one bright cut, then splits into two edges that part with the riders.
	for side in [-1.0, 1.0]:
		var o: Vector2 = dir * side * (t * 6.0)
		var a := at - line_dir * reach + o
		var b := at + line_dir * reach + o
		ci.draw_line(a, b, Color(0.55, 0.85, 1.0, 0.35 * fade), w + 4.0)
		ci.draw_line(a, b, Color(1, 1, 1, 0.95 * fade), w * (1.0 if age < 8 else 0.6))
	if age < 5:
		ci.draw_circle(at, 6.0 - age, Color(1, 1, 1, 0.9 - age * 0.15))
		for k in 4:
			var sp := Vector2.from_angle(TAU * k / 4.0 + 0.6) * (3.0 + age * 3.0)
			ci.draw_line(at + sp * 0.6, at + sp, Color(1, 0.95, 0.7, 1.0 - age / 5.0), 1.0)
	return true


## Either bounce effect by its item's "procedural" key; false if the item has none.
static func draw_bounce(ci: CanvasItem, it: Dictionary, at: Vector2, dir: Vector2, age: float) -> bool:
	match it.get("procedural", ""):
		"spring":
			draw_spring(ci, at, dir, age)
			return true
		"parry":
			draw_parry(ci, at, dir, age)
			return true
	return false
