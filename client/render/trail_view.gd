class_name TrailView
extends Node2D
## Trails, drawn BEHIND the riders (ArenaView adds this node before the rider views).
##
##  * Movement trail ("trail" slot): a puff from the rider's trail sheet every
##    MOVE_PUFF_EVERY_PX of distance travelled, so it is always there while moving and
##    denser at speed. Not spawned while dashing (the dash trail takes over).
##  * Dash trail ("dash" slot): for the whole dash plus DASH_FADE_TICKS after it, a
##    continuous ribbon stretched from the dash's start to the rider, plus GHOSTS fading
##    afterimages tinted with the item's colour. Consistent every frame - no puffs.
##
## Visual only. Positions come from game.render_pos each frame; history from "the future"
## (after a rollback or restart) is dropped.

const MOVE_PUFF_EVERY_PX := 9.0
const MOVE_PUFF_ALPHA := 0.7
const DASH_FADE_TICKS := 10
const DASH_MAX_LEN := 90.0  ## game px
const GHOSTS := 3
const GHOST_SPACING_TICKS := 2

var game: Game
var arena: ArenaView
var _puffs: Array[Dictionary] = []  ## {p, pos, born, flip}
var _travel: Array[float] = [0.0, 0.0]
var _last_pos: Array = [null, null]
var _last_tick := -1
var _hist: Array = [[], []]  ## per player: [{tick, pos}] newest last
var _dash_seen_tick: Array[int] = [-1, -1]  ## last tick each rider was seen dashing


func _draw() -> void:
	var s := game.state
	var now := game.view_tick()
	if now < _last_tick:  # rollback / restart
		_puffs = _puffs.filter(func(d: Dictionary) -> bool: return d["born"] <= now)
		for p in 2:
			_hist[p] = (_hist[p] as Array).filter(func(h: Dictionary) -> bool: return h["tick"] <= now)
			_last_pos[p] = null
	_last_tick = now
	for p in 2:
		_track(p, s.riders[p], now)
	_draw_puffs(now)
	for p in 2:
		_draw_dash(p, s.riders[p], now)


func _track(p: int, r: RiderState, now: int) -> void:
	var pos := game.render_pos(p)
	var h: Array = _hist[p]
	if h.is_empty() or h[-1]["tick"] != now:
		h.append({"tick": now, "pos": pos})
		while h.size() > 40:
			h.pop_front()
	if r.lives <= 0:
		_last_pos[p] = null
		return
	if _last_pos[p] != null:
		var d: Vector2 = pos - _last_pos[p]
		if d.length() < 64.0:  # ignore wrap teleports and respawns
			_travel[p] += d.length()
	_last_pos[p] = pos
	if r.dash_ticks > 0:
		_travel[p] = 0.0
		return
	if _travel[p] >= MOVE_PUFF_EVERY_PX:
		_travel[p] = fmod(_travel[p], MOVE_PUFF_EVERY_PX)
		var dir := signi(r.vx) if r.vx != 0 else r.facing
		_puffs.append({"p": p, "pos": pos - Vector2(dir * 9.0, 0), "born": now, "flip": dir < 0})
		if _puffs.size() > 80:
			_puffs.pop_front()


func _draw_puffs(now: int) -> void:
	var keep: Array[Dictionary] = []
	for d in _puffs:
		var it := Cosmetics.item(d["p"], "trail")
		var age: int = now - d["born"]
		if it.is_empty():
			if age < 10:  # fallback: short fading streak
				var dir := -1.0 if d["flip"] else 1.0
				var a: Vector2 = d["pos"]
				draw_line(a, a - Vector2(dir * (4 + age), 0), Color(1, 1, 1, 0.5 * (1.0 - age / 10.0)), 1.0)
				keep.append(d)
		elif Cosmetics.draw_fx(self, it, age, d["pos"], d["flip"], MOVE_PUFF_ALPHA):
			keep.append(d)
	_puffs = keep


func _draw_dash(p: int, r: RiderState, now: int) -> void:
	if r.ev_dash < 0 or r.lives <= 0:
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
	if length > 2.0:
		var rib := Cosmetics.tex(it, "ribbon.png")
		var head := pos - Vector2(dir * 4.0, 0)
		if rib != null:
			var h := rib.get_height() * Cosmetics.ART_SCALE
			# Ribbon art points right (bright head on the right); mirror for left dashes.
			draw_set_transform(head, 0.0, Vector2(dir, 1.0))
			draw_texture_rect(rib, Rect2(-length, -h * 0.5, length, h), false, Color(1, 1, 1, 0.9 * fade))
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		else:
			draw_line(head, head - Vector2(dir * length, 0), Color(tint, 0.5 * fade), 6.0)
			draw_line(head, head - Vector2(dir * length, 0), Color(1, 1, 1, 0.8 * fade), 2.0)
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
