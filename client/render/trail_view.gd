class_name TrailView
extends Node2D
## Trails, drawn BEHIND the riders (ArenaView adds this node before the rider views).
##
##  * Movement trail ("trail" slot): a tapered ribbon that follows the rider's path over
##    the last RIBBON_TICKS ticks, so it bends with every flap and turn and shrinks away
##    when the rider slows. Each item sets its colours and style in item.json "ribbon":
##      wind    - pale ribbon with two wavy streak lines along it
##      sparkle - glowing ribbon with twinkling stars drifting along it
##  * Dash trail ("dash" slot): for the whole dash plus DASH_FADE_TICKS after it, a
##    continuous ribbon stretched from the dash's start to the rider, plus GHOSTS fading
##    afterimages tinted with the item's colour.
##
## Visual only. Positions come from game.render_pos each frame; history from "the future"
## (after a rollback or restart) is dropped.

const RIBBON_TICKS := 28
const RIBBON_W := 6.0  ## half-width at the head, game px
const RIBBON_FULL_SPEED := 2.5  ## px/tick at which the ribbon is fully opaque
const DEFAULT_RIBBON := {"outer": "#bfe9ff", "core": "#ffffff", "style": "wind"}
const DASH_FADE_TICKS := 10
const DASH_MAX_LEN := 90.0  ## game px
const GHOSTS := 3
const GHOST_SPACING_TICKS := 2

var game: Game
var arena: ArenaView
var _last_tick := -1
var _hist: Array = [[], []]  ## per player: [{tick, pos}] newest last
var _dash_seen_tick: Array[int] = [-1, -1]  ## last tick each rider was seen dashing


func _draw() -> void:
	var s := game.state
	var now := game.view_tick()
	if now < _last_tick:  # rollback / restart
		for p in 2:
			_hist[p] = (_hist[p] as Array).filter(func(h: Dictionary) -> bool: return h["tick"] <= now)
	_last_tick = now
	for p in 2:
		_track(p, now)
	for p in 2:
		if s.riders[p].lives > 0 and not _trail_hidden(p, s.riders[p], now):
			_draw_ribbon(p, now)
	for p in 2:
		_draw_dash(p, s.riders[p], now)


func _track(p: int, now: int) -> void:
	var pos := game.render_pos(p)
	var h: Array = _hist[p]
	if h.is_empty() or h[-1]["tick"] != now:
		h.append({"tick": now, "pos": pos})
		while h.size() > 40:
			h.pop_front()


# ---------------------------------------------------------------- movement ribbon

## Path points, head (the rider, this frame) first; stops at wrap teleports / respawns.
func _path(p: int, now: int) -> PackedVector2Array:
	var pts := PackedVector2Array([game.render_pos(p)])
	var h: Array = _hist[p]
	for i in range(h.size() - 1, -1, -1):
		var e: Dictionary = h[i]
		if e["tick"] >= now:
			continue
		if now - e["tick"] > RIBBON_TICKS:
			break
		if (e["pos"] as Vector2).distance_to(pts[pts.size() - 1]) > 40.0:
			break
		pts.append(e["pos"])
	return pts


func _draw_ribbon(p: int, now: int) -> void:
	draw_ribbon(self, _path(p, now), Cosmetics.item(p, "trail"), now, p)


## Draw a movement-trail ribbon along `pts` (head first) with trail item `it`. Static so the
## Profile preview draws exactly what the game draws.
static func draw_ribbon(ci: CanvasItem, pts: PackedVector2Array, it: Dictionary, now: int, p: int) -> void:
	var n := pts.size()
	if n < 3:
		return
	# Fade with speed (average over the last few ticks), so a hovering rider has none.
	var recent := pts[0].distance_to(pts[mini(4, n - 1)]) / float(mini(4, n - 1))
	var vis := clampf(recent / RIBBON_FULL_SPEED, 0.0, 1.0)
	if vis <= 0.02:
		return
	var rb: Dictionary = it.get("ribbon", DEFAULT_RIBBON)
	var outer := Color.from_string(rb.get("outer", "#ffffff"), Color.WHITE)
	var core := Color.from_string(rb.get("core", "#ffffff"), Color.WHITE)
	var style: String = rb.get("style", "wind")
	# Side offsets per point (perpendicular to the path), tapering to nothing at the tail.
	var normals := PackedVector2Array()
	var widths := PackedFloat32Array()
	for i in n:
		var d := (pts[maxi(i - 1, 0)] - pts[mini(i + 1, n - 1)])
		var nrm := Vector2(-d.y, d.x).normalized() if d.length() > 0.01 else Vector2.UP
		normals.append(nrm)
		var u := float(i) / (n - 1)
		widths.append(RIBBON_W * pow(1.0 - u, 0.8))
	match it.get("procedural", ""):
		"void":
			var vw := PackedFloat32Array()
			for i in n:  # wider than the other ribbons, so the tear reads behind the rider
				vw.append(widths[i] * 1.7)
			_void_ribbon(ci, pts, normals, vw, now, maxf(vis, 0.6) if vis > 0.1 else vis)
			return
		"bones":
			_bone_trail(ci, pts, it, now, p, vis)
			return
	_strip(ci, pts, normals, widths, 1.0, outer, 0.6 * vis)
	_strip(ci, pts, normals, widths, 0.4, core, 0.95 * vis)
	if style == "wind":
		for side in [-1.0, 1.0]:
			var line := PackedVector2Array()
			for i in int(n * 0.75):
				var wave := sin(i * 0.9 + now * 0.35 + side) * 1.2
				line.append(pts[i] + normals[i] * side * (widths[i] + 2.5 + wave))
			if line.size() > 1:
				ci.draw_polyline(line, Color(1, 1, 1, 0.55 * vis), 1.0)
	elif style == "sparkle":
		for k in 7:
			var u := fposmod(FxView.hash01(p * 31 + k * 7) + now * 0.025, 1.0)
			var fi := u * (n - 1)
			var i := int(fi)
			var at := pts[i].lerp(pts[mini(i + 1, n - 1)], fi - i)
			at += normals[i] * (FxView.hash01(k * 13 + 5) - 0.5) * 2.0 * (widths[i] + 3.0)
			var tw := 0.5 + 0.5 * sin(now * 0.4 + k * 2.1)
			var r := (1.0 + 2.2 * tw) * (1.0 - u * 0.6)
			var c := Color(core.lerp(Color.WHITE, 0.5), (0.5 + 0.5 * tw) * vis * (1.0 - u))
			ci.draw_line(at - Vector2(r, 0), at + Vector2(r, 0), c, 1.0)
			ci.draw_line(at - Vector2(0, r), at + Vector2(0, r), c, 1.0)


## A strip of quads along the path; `wk` scales the widths. Alpha fades toward the tail.
## Void Trail: a tapering black tear that reveals a starfield fixed in world space behind it.
const VOID_CELL := 3.0  ## game px per star cell
static func _void_ribbon(ci: CanvasItem, pts: PackedVector2Array, normals: PackedVector2Array,
		widths: PackedFloat32Array, now: int, vis: float) -> void:
	var n := pts.size()
	var w2 := PackedFloat32Array()
	for i in n:
		w2.append(widths[i] * 1.15)
	_strip(ci, pts, normals, w2, 1.0, Color(0.55, 0.3, 1.0), 0.8 * vis)  # violet rim
	_strip(ci, pts, normals, widths, 1.0, Color(0.02, 0.0, 0.06), 0.97 * vis)
	# Stars: world-space cells, shown only where the tear covers them.
	var lo := pts[0]
	var hi := pts[0]
	for q in pts:
		lo = lo.min(q)
		hi = hi.max(q)
	lo -= Vector2.ONE * RIBBON_W
	hi += Vector2.ONE * RIBBON_W
	for cy in range(int(floor(lo.y / VOID_CELL)), int(ceil(hi.y / VOID_CELL)) + 1):
		for cx in range(int(floor(lo.x / VOID_CELL)), int(ceil(hi.x / VOID_CELL)) + 1):
			var h := FxView.hash01(cx * 73856093 ^ cy * 19349663)
			if h < 0.5:
				continue
			var sp := Vector2((cx + FxView.hash01(cx * 31 + cy * 17)) * VOID_CELL,
				(cy + FxView.hash01(cx * 13 + cy * 41)) * VOID_CELL).floor()
			var best := 99.0
			var bi := 0
			for i in n - 1:
				var d := Geometry2D.get_closest_point_to_segment(sp, pts[i], pts[i + 1]).distance_to(sp)
				if d < best:
					best = d
					bi = i
			if best > widths[bi] * 0.9:
				continue
			var tw := 0.55 + 0.45 * sin(now * 0.3 + h * 40.0)
			var a := tw * vis * (1.0 - float(bi) / n)
			var col := Color(1, 1, 1, a) if h > 0.75 else (Color(0.75, 0.6, 1.0, a) if h > 0.62 else Color(0.55, 0.8, 1.0, a))
			ci.draw_rect(Rect2(sp, Vector2.ONE), col)
			if h > 0.95:
				ci.draw_rect(Rect2(sp + Vector2(-1, 0), Vector2(3, 1)), Color(col, a * 0.6))
				ci.draw_rect(Rect2(sp + Vector2(0, -1), Vector2(1, 3)), Color(col, a * 0.6))


## Bone Trail: bones drop out the back, tumble where they were dropped and fade over the same
## distance as the other trails. One big bone every BONE_EVERY ticks (it fades on an ease-out,
## staying solid most of the way), plus three smaller streams off to the sides at other phases.
const BONE_EVERY := 7
const BONE_STREAMS := [  # [scale, side offset px, phase ticks, fade power]
	[0.45, 0.0, 0, 3.0],
	[0.3, -5.0, 2, 1.2],
	[0.26, 4.0, 4, 1.2],
	[0.2, -1.5, 5, 1.0],
]
static func _bone_trail(ci: CanvasItem, pts: PackedVector2Array, it: Dictionary, now: int, p: int,
		vis: float) -> void:
	var tex := Cosmetics.tex(it, "bone.png")
	var n := pts.size()
	for si in BONE_STREAMS.size():
		var st: Array = BONE_STREAMS[si]
		var age := posmod(now - int(st[2]), BONE_EVERY)
		while age < n:
			var u := float(age) / (n - 1)
			var born := now - age
			var h := FxView.hash01(born * 7 + p * 3 + si * 101)
			var spin := h * TAU + age * (0.12 + 0.1 * FxView.hash01(born + si))
			var i0 := mini(age, n - 1)
			var d := pts[maxi(i0 - 1, 0)] - pts[mini(i0 + 1, n - 1)]
			var nrm := Vector2(-d.y, d.x).normalized() if d.length() > 0.01 else Vector2.UP
			var at := pts[i0] + nrm * float(st[1]) + Vector2(0, age * age * 0.006 + (h - 0.5) * 4.0)
			var a := vis * (1.0 - pow(u, float(st[3]))) * minf(1.0, age / 2.0)
			var sc := float(st[0]) * (1.0 - 0.25 * u)
			if tex != null:
				ci.draw_set_transform(at, spin, Vector2(sc, sc))
				ci.draw_texture(tex, -tex.get_size() * 0.5, Color(1, 1, 1, a))
				ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
			else:
				var v := Vector2.from_angle(spin) * 9.0 * sc
				ci.draw_line(at - v, at + v, Color(0.95, 0.92, 0.8, a), 2.0)
			age += BONE_EVERY


static func _strip(ci: CanvasItem, pts: PackedVector2Array, normals: PackedVector2Array, widths: PackedFloat32Array,
		wk: float, col: Color, alpha: float) -> void:
	var n := pts.size()
	for i in n - 1:
		var a0 := alpha * (1.0 - float(i) / (n - 1))
		var a1 := alpha * (1.0 - float(i + 1) / (n - 1))
		var o0 := normals[i] * widths[i] * wk
		var o1 := normals[i + 1] * widths[i + 1] * wk
		ci.draw_primitive(PackedVector2Array([pts[i] + o0, pts[i + 1] + o1, pts[i + 1] - o1, pts[i] - o0]),
			PackedColorArray([Color(col, a0), Color(col, a1), Color(col, a1), Color(col, a0)]),
			PackedVector2Array())


# ---------------------------------------------------------------- dash trail

func _draw_dash(p: int, r: RiderState, now: int) -> void:
	if r.ev_dash < 0 or r.lives <= 0 or r.weapon == SimStep.WEAPON_CHAKRAM:  # a throw is no dash
		return
	# Fade starts when the dash really ended (it can be flap-cancelled early).
	if r.dash_ticks > 0 or _dash_seen_tick[p] < r.ev_dash or _dash_seen_tick[p] > now:
		_dash_seen_tick[p] = now if r.dash_ticks > 0 else r.ev_dash
	var ended_ago: int = now - int(_dash_seen_tick[p])
	if r.dash_ticks <= 0 and ended_ago >= DASH_FADE_TICKS:
		return
	var fade := 1.0 if r.dash_ticks > 0 else 1.0 - float(ended_ago) / DASH_FADE_TICKS
	var it := Cosmetics.item(p, "dash")
	var tint := Color.from_string(it.get("tint", "#ffffff"), Color.WHITE)
	var pos := game.render_pos(p)
	var dir := float(r.dash_dir if r.dash_dir != 0 else r.facing)
	# Ribbon length = distance actually travelled since the dash began (wrap-safe sum).
	var length := minf(_travelled_since(p, r.ev_dash), DASH_MAX_LEN) * (0.4 + 0.6 * fade)
	if it.get("procedural", "") == "sonic":
		PremiumFx.draw_sonic(self, pos, dir, length, now - r.ev_dash, r.dash_ticks > 0, fade)
		return  # no afterimages: the streak and rings are the whole effect
	draw_dash_ribbon(self, it, pos, dir, length, fade)
	# Afterimages at the rider's recent positions.
	var view: RiderView = arena.rider_view(p) if arena != null else null
	if view == null:
		return
	for g in range(GHOSTS, 0, -1):
		var at: Variant = _pos_at(p, now - g * GHOST_SPACING_TICKS, r.ev_dash)
		if at == null:
			continue
		var al := (0.5 - 0.12 * g) * fade
		view.draw_ghost(self, at, Color(tint.r, tint.g, tint.b, al))


## Dash ribbon of dash item `it` ending at the rider at `pos`, `length` px long behind it.
static func draw_dash_ribbon(ci: CanvasItem, it: Dictionary, pos: Vector2, dir: float, length: float, fade: float) -> void:
	if length <= 2.0:
		return
	var tint := Color.from_string(it.get("tint", "#ffffff"), Color.WHITE)
	var rib := Cosmetics.tex(it, "ribbon.png")
	var head := pos - Vector2(dir * 4.0, 0)
	if rib != null:
		var h := rib.get_height() * Cosmetics.FX_SCALE
		# Ribbon art points right (bright head on the right); mirror for left dashes.
		ci.draw_set_transform(head, 0.0, Vector2(dir, 1.0))
		ci.draw_texture_rect(rib, Rect2(-length, -h * 0.5, length, h), false, Color(1, 1, 1, 0.9 * fade))
		ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	else:
		ci.draw_line(head, head - Vector2(dir * length, 0), Color(tint, 0.5 * fade), 6.0)
		ci.draw_line(head, head - Vector2(dir * length, 0), Color(1, 1, 1, 0.8 * fade), 2.0)


## A dash item with hides_trail (sound barrier) turns the movement trail off while it plays.
func _trail_hidden(p: int, r: RiderState, now: int) -> bool:
	if not Cosmetics.item(p, "dash").get("hides_trail", false) or r.ev_dash < 0 or r.weapon == SimStep.WEAPON_CHAKRAM:
		return false
	return r.dash_ticks > 0 or now - r.ev_dash < 30


func _travelled_since(p: int, start_tick: int) -> float:
	var h: Array = _hist[p]
	var total := 0.0
	for i in range(h.size() - 1, 0, -1):
		if h[i - 1]["tick"] < start_tick:
			break
		var d: Vector2 = h[i]["pos"] - h[i - 1]["pos"]
		if d.length() < 64.0:
			total += absf(d.x)
	return total


func _pos_at(p: int, tick: int, not_before: int) -> Variant:
	if tick < not_before:
		return null
	for h in _hist[p]:
		if h["tick"] == tick:
			var cur := game.render_pos(p)
			return null if (h["pos"] as Vector2).distance_to(cur) > 64.0 else h["pos"]
	return null
