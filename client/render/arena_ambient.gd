class_name ArenaAmbient
extends RefCounted
## Background motion, by the background item's "ambient" key, drawn just over the background
## and behind everything else. Visual only and driven by wall-clock time (not the sim), so
## it never touches determinism. Kept soft so it never competes with the riders.
##
##   leaves    (Dusk Peaks)  leaves drift down from the big tree, swaying
##   lightning (Storm Sea)   now and then the sky flashes and a forked bolt strikes the sea
##   necro     (Necropolis)  green souls rise from the necromancer's beam into the sky
##   space     (Deep Space)  twinkling stars and the odd shooting star

const W := 640.0
const H := 360.0


static func draw(ci: CanvasItem, it: Dictionary, t: float, scale := 1.0) -> void:
	match it.get("ambient", ""):
		"leaves":
			_leaves(ci, t, scale)
		"lightning":
			_lightning(ci, t, scale)
		"necro":
			_necro(ci, it, t, scale)
		"space":
			_space(ci, t, scale)


static func _h(i: int) -> float:
	return FxView.hash01(i)


# ---------------------------------------------------------------- leaves

const LEAF_COLS := [Color(0.55, 0.72, 0.28), Color(0.9, 0.66, 0.22), Color(0.92, 0.42, 0.16), Color(0.72, 0.82, 0.32)]

static func _leaves(ci: CanvasItem, t: float, k: float) -> void:
	for i in 22:
		var period := 7.0 + 5.0 * _h(i * 7 + 1)
		var tt := t + _h(i * 13 + 2) * period
		var cyc := int(tt / period)
		var u := fposmod(tt, period) / period
		var seed := i * 1000 + cyc
		# Born in the canopy of the big tree (left half), falls to the ground line.
		var x0 := 20.0 + 400.0 * _h(seed * 3 + 5)
		var y0 := 30.0 + 110.0 * _h(seed * 5 + 7)
		var fall := 220.0 + 60.0 * _h(seed * 11)
		var y := y0 + u * fall
		var x := x0 + sin(u * TAU * 1.5 + _h(seed) * 6.0) * 10.0 + u * 30.0  # sway + breeze
		var a := minf(1.0, u * 6.0) * minf(1.0, (1.0 - u) * 4.0) * 0.95
		var col: Color = LEAF_COLS[int(_h(seed * 17) * 4.0) % 4]
		var flip := sin(u * TAU * 3.0 + i)
		var p := Vector2(x, y) * k
		var s := maxf(1.0, k)
		# A small leaf that flips as it tumbles: 2-4 px wide, 2 px tall, dark edge, light vein.
		var lw := (1.0 + 3.0 * absf(flip)) * s
		ci.draw_rect(Rect2((p - Vector2(lw * 0.5, 0)).floor(), Vector2(lw, 2.0 * s)), Color(col.darkened(0.35), a))
		ci.draw_rect(Rect2((p - Vector2(lw * 0.5 - s * 0.5, 0)).floor(), Vector2(maxf(s, lw - s), s)), Color(col, a))
		ci.draw_rect(Rect2((p + Vector2(lw * 0.5, -s)).floor(), Vector2(s, s)), Color(col.lightened(0.25), a * 0.9))


# ---------------------------------------------------------------- lightning

const STRIKE_MIN := 3.5  ## seconds between strikes, at least
const STRIKE_SPREAD := 6.0
const STRIKE_LEN := 0.45
const BOLT_HORIZON := 270.0  ## game px: where Storm Sea's sea meets the sky

static func _lightning(ci: CanvasItem, t: float, k: float) -> void:
	# Strike n happens at a hashed time inside its own slot, so strikes are irregular.
	var slot := STRIKE_MIN + STRIKE_SPREAD
	var n := int(t / slot)
	for mi in 2:
		var m := n - 1 + mi
		var at := m * slot + _h(m * 7 + 3) * STRIKE_SPREAD
		var age := t - at
		if age < 0.0 or age > STRIKE_LEN:
			continue
		var seed := m * 31 + 5
		# Flicker: on, off, on, then a fading afterglow.
		var fl := 0.0
		if age < 0.06:
			fl = 1.0
		elif age > 0.1 and age < 0.16:
			fl = 0.7
		else:
			fl = maxf(0.0, 0.35 - (age - 0.16) * 1.2)
		# Far away, over the sea: it lights up the clouds around it, not the whole screen.
		var x := (60.0 + 520.0 * _h(seed)) * k
		var top := (30.0 + 30.0 * _h(seed + 2)) * k
		var horizon := (BOLT_HORIZON - 10.0 * _h(seed + 1)) * k
		for ring in 4:
			ci.draw_circle(Vector2(x, top + 10.0 * k), (40.0 + ring * 28.0) * k,
				Color(0.7, 0.72, 1.0, 0.07 * fl))
		ci.draw_rect(Rect2(0, 0, W * k, horizon), Color(0.6, 0.65, 0.95, 0.05 * fl))
		if age > 0.22:
			continue
		# A thin forked bolt from the cloud base down to the horizon (small jags: it is distant).
		var y := top
		var pts := PackedVector2Array([Vector2(x, y)])
		var j := 0
		while y < horizon:
			y += (5.0 + 6.0 * _h(seed * 3 + j)) * k
			x += (_h(seed * 5 + j) - 0.5) * 9.0 * k
			pts.append(Vector2(x, minf(y, horizon)))
			if _h(seed * 9 + j) > 0.78 and pts.size() > 2:  # a branch
				var b := Vector2(x, y)
				var bd := Vector2((_h(seed * 11 + j) - 0.5) * 2.0, 1.0).normalized()
				var bp := PackedVector2Array([b])
				for q in 3:
					b += (bd * 5.0 + Vector2((_h(seed * 13 + j * 4 + q) - 0.5) * 4.0, 0)) * k
					bp.append(b)
				ci.draw_polyline(bp, Color(0.8, 0.82, 1.0, 0.35 * fl), maxf(1.0, k))
			j += 1
		ci.draw_polyline(pts, Color(0.6, 0.6, 1.0, 0.25 * fl), 2.5 * k)
		ci.draw_polyline(pts, Color(0.92, 0.92, 1.0, 0.75 * fl), maxf(1.0, k))


# ---------------------------------------------------------------- necromancer

static func _necro(ci: CanvasItem, it: Dictionary, t: float, k: float) -> void:
	var f: Array = it.get("focus", [320, 110])
	var c := Vector2(f[0], f[1]) * k
	# Pulsing glow at the necromancer's hands and a faint flickering beam into the sky.
	var pulse := 0.5 + 0.5 * sin(t * 3.0)
	ci.draw_circle(c, (6.0 + 3.0 * pulse) * k, Color(0.45, 1.0, 0.5, 0.18 + 0.1 * pulse))
	ci.draw_circle(c, 2.5 * k, Color(0.8, 1.0, 0.8, 0.5 + 0.3 * pulse))
	var beam_a := 0.08 + 0.05 * sin(t * 11.0) * sin(t * 3.7)
	ci.draw_rect(Rect2(c.x - 2.0 * k, 0, 4.0 * k, c.y), Color(0.5, 1.0, 0.55, beam_a))
	# Souls: green wisps rising and swirling up the beam, fading out high in the sky.
	for i in 18:
		var period := 3.0 + 2.0 * _h(i * 5 + 1)
		var tt := t + _h(i * 7 + 2) * period
		var cyc := int(tt / period)
		var u := fposmod(tt, period) / period
		var seed := i * 977 + cyc
		var rise := u * (c.y / k - 8.0) * (0.6 + 0.4 * _h(seed))
		var sway := sin(u * TAU * (1.0 + _h(seed * 3)) + i) * (4.0 + 14.0 * u)
		var p := c + Vector2(sway, -rise) * k
		var a := minf(1.0, u * 5.0) * (1.0 - u) * 0.7
		var r := (1.0 + 1.5 * (1.0 - u)) * k
		ci.draw_circle(p, r + k, Color(0.3, 0.9, 0.4, a * 0.35))
		ci.draw_rect(Rect2(p.floor(), Vector2.ONE * maxf(1.0, k)), Color(0.75, 1.0, 0.75, a))


# ---------------------------------------------------------------- space

static func _space(ci: CanvasItem, t: float, k: float) -> void:
	for i in 46:
		var p := Vector2(W * _h(i * 3 + 11), H * 0.85 * _h(i * 5 + 13)) * k
		var tw := 0.5 + 0.5 * sin(t * (1.0 + 2.5 * _h(i * 7)) + i * 1.7)
		var a := tw * tw * 0.8
		var col := Color(1, 1, 1, a) if _h(i * 9) > 0.3 else Color(0.7, 0.8, 1.0, a)
		var s := maxf(1.0, k)
		ci.draw_rect(Rect2(p.floor(), Vector2(s, s)), col)
		if _h(i * 19) > 0.85 and tw > 0.8:
			ci.draw_rect(Rect2(p + Vector2(-s, 0), Vector2(3.0 * s, s)), Color(col, a * 0.5))
			ci.draw_rect(Rect2(p + Vector2(0, -s), Vector2(s, 3.0 * s)), Color(col, a * 0.5))
	# A shooting star every few seconds.
	var slot := 5.0
	var m := int(t / slot)
	var age := t - m * slot - _h(m * 3) * 2.0
	if age >= 0.0 and age < 0.7:
		var s0 := Vector2(W * (0.2 + 0.7 * _h(m * 5)), H * 0.1 + H * 0.3 * _h(m * 7)) * k
		var d := Vector2(-1.0, 0.45).normalized()
		var head := s0 + d * age * 260.0 * k
		var a := 1.0 - age / 0.7
		ci.draw_line(head - d * 30.0 * k, head, Color(0.8, 0.9, 1.0, 0.25 * a), 2.0 * k)
		ci.draw_line(head - d * 14.0 * k, head, Color(1, 1, 1, 0.8 * a), 1.0 * k)
