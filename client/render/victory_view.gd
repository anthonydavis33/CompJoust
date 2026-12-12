class_name VictoryView
extends Node2D
## Client-only match-end sequence ("juice"), driven by Game.post_ticks (the sim is frozen).
##
## Timeline (ticks after the final death):
##   0 .. BLINK_TICKS     loser rises out of the lava and blinks white/red, faster and faster
##   BLINK_TICKS          loser shatters: every layer's sprite breaks into chunks, flash,
##                        screen shake, and the loser's own death cosmetic plays there
##   ZOOM_START ..        camera eases in on the winner, who hovers with light rays behind
##   BANNER_AT            "P1 WINS!" slams in with confetti (Hud draws the screen-space parts)
##   PANEL_AT             results panel
## Two instances: `front = false` sits behind the riders (rays), `front = true` on top (shatter).

const BLINK_TICKS := 40
const LIFT_PX := 18.0
const SHATTER_TICKS := 75
const SHATTER_GRAVITY := 0.1
const ZOOM_START := 30
const ZOOM_TICKS := 50
const ZOOM := 2.0
const BANNER_AT := 60
const SHAKE_TICKS := 16
const SHAKE_PX := 6.0
const PANEL_AT := 160

var game: Game
var arena: ArenaView
var front := false
var _parts: Dictionary = {}  ## loser player -> Array of {tex, center, flip, chunks}
var _parts_end := -1  ## sim tick of the match these parts belong to


## 0 or 1 for a win, -1 for a draw or no result.
static func winner(s: MatchState) -> int:
	if s.result == MatchState.RESULT_P1:
		return 0
	if s.result == MatchState.RESULT_P2:
		return 1
	return -1


static func losers(s: MatchState) -> Array[int]:
	match s.result:
		MatchState.RESULT_P1: return [1]
		MatchState.RESULT_P2: return [0]
		MatchState.RESULT_DRAW: return [0, 1]
	return []


## Where the loser is drawn while blinking: lifted out of the lava so it can be seen.
static func loser_pos(g: Game, p: int, t: float) -> Vector2:
	var base := g.render_pos(p)
	var top := g.state.lava_y / float(SimConst.SUB) - g.tunables.rider_h / float(SimConst.SUB) * 0.5 - LIFT_PX
	var target := Vector2(base.x, minf(base.y, top))
	var k := clampf(t / (BLINK_TICKS * 0.6), 0.0, 1.0)
	return base.lerp(target, 1.0 - pow(1.0 - k, 3.0))


## Blink colour for the loser at epilogue tick t (null = hidden).
static func blink_modulate(t: float) -> Variant:
	if t >= BLINK_TICKS:
		return null
	var phase := int(t / 3.0 + t * t / 90.0)  # speeds up toward the shatter
	return Color(4, 4, 4) if phase % 2 == 0 else Color(1, 0.35, 0.35)


static func ease_out(t: float, start: float, length: float) -> float:
	var k := clampf((t - start) / length, 0.0, 1.0)
	return 1.0 - pow(1.0 - k, 3.0)


## Camera zoom/centre/shake for the arena at epilogue time t.
static func camera(g: Game, t: float) -> Dictionary:
	var z := 1.0
	var c := Vector2(ArenaView.W, ArenaView.H) * 0.5
	var w := winner(g.state)
	if w >= 0:
		var k := ease_out(t, ZOOM_START, ZOOM_TICKS)
		z = lerpf(1.0, ZOOM, k)
		# Winner sits a little above centre: banner above, results panel below.
		c = c.lerp(g.render_pos(w) + Vector2(0, 14), k)
	var shake := Vector2.ZERO
	var st := t - BLINK_TICKS
	if not losers(g.state).is_empty() and st >= 0.0 and st < SHAKE_TICKS:
		var amp := SHAKE_PX * (1.0 - st / SHAKE_TICKS)
		shake = Vector2(sin(st * 13.7), cos(st * 9.1)) * amp
	return {"zoom": z, "center": c, "shake": shake}


func _draw() -> void:
	if not game.is_over():
		_parts.clear()
		return
	var t := game.post_time()
	if front:
		_draw_shatter(t)
	else:
		_draw_rays(t)


# ---------------------------------------------------------------- winner rays (behind)

func _draw_rays(t: float) -> void:
	var w := winner(game.state)
	if w < 0:
		return
	var k := ease_out(t, ZOOM_START, ZOOM_TICKS)
	if k < 0.05:  # tiny rays are degenerate triangles: Godot refuses to triangulate them
		return
	var at := game.render_pos(w) + Vector2(0, bob(t))
	var col: Color = RiderView.COLORS[w]
	var rot := t * 0.012
	for i in 12:
		var a0 := rot + TAU * i / 12.0
		var a1 := a0 + TAU / 34.0
		var r := 46.0 * k
		var c := Color(1, 0.85, 0.35, 0.13 * k) if i % 2 == 0 else Color(col, 0.10 * k)
		draw_colored_polygon(PackedVector2Array([at, at + Vector2(cos(a0), sin(a0)) * r,
			at + Vector2(cos(a1), sin(a1)) * r]), c)
	draw_circle(at, 18.0 * k, Color(1, 0.9, 0.5, 0.10 * k))


## Winner's hover offset (y) during the zoom.
static func bob(t: float) -> float:
	return sin(t * 0.1) * 2.5 * ease_out(t, ZOOM_START, 20.0)


# ---------------------------------------------------------------- loser shatter (front)

func _draw_shatter(t: float) -> void:
	if _parts_end != game.state.tick:
		_parts.clear()
		_parts_end = game.state.tick
	var age := t - BLINK_TICKS
	if age < 0.0:
		_parts.clear()  # (re)captured at the moment of the shatter
		return
	for p in losers(game.state):
		if not _parts.has(p):
			_parts[p] = _capture(p)
		var origin := loser_pos(game, p, BLINK_TICKS)
		# Flash + starburst.
		if age < 12.0:
			var fk := 1.0 - age / 12.0
			draw_circle(origin, 6.0 + age * 3.0, Color(1, 1, 0.9, 0.5 * fk))
			draw_arc(origin, 8.0 + age * 4.5, 0.0, TAU, 32, Color(1, 1, 1, fk), 3.0)
			for j in 14:
				var ang := TAU * j / 14.0 + 0.2
				var d := Vector2(cos(ang), sin(ang))
				draw_line(origin + d * (6.0 + age * 3.0), origin + d * (16.0 + age * 5.0), Color(1, 0.9, 0.6, fk), 2.0)
		# The loser's own death cosmetic, at the shatter point. A black hole replaces the
		# falling chunks: it swallows them.
		var death := Cosmetics.item(p, "death")
		if death.get("procedural", "") == "black_hole":
			PremiumFx.draw_black_hole(self, _parts[p], origin, age, p * 17)
			continue
		if death.get("procedural", "") == "bone_hand":
			PremiumFx.draw_bone_hand(self, death, _parts[p], origin, age, p * 17)
			continue
		Cosmetics.draw_fx(self, death, int(age), origin)
		if age < SHATTER_TICKS:
			_draw_chunks(p, origin, age)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _capture(p: int) -> Array:
	var out: Array = []
	var view := arena.rider_view(p)
	if view == null:
		return out
	for part in view.layer_parts():
		part["chunks"] = FxView.chunks_for(part["tex"])
		out.append(part)
	return out


func _draw_chunks(p: int, origin: Vector2, age: float) -> void:
	var k := Cosmetics.ART_SCALE
	var fade := clampf((SHATTER_TICKS - age) / 20.0, 0.0, 1.0)
	var i := 0
	for part in _parts[p]:
		var tex: Texture2D = part["tex"]
		var flip: bool = part["flip"]
		var sx := -k if flip else k
		var center: Vector2 = part["center"]
		for c in part["chunks"]:
			var off: Vector2 = c["off"] * k
			if flip:
				off.x = -off.x
			var rel := center + off  # chunk position relative to the rider centre
			var rnd := FxView.hash01(p * 7919 + i * 31 + 3)
			var rnd2 := FxView.hash01(p * 131 + i * 97 + 11)
			var dir := rel.normalized() if rel.length() > 0.5 else Vector2(rnd - 0.5, -1).normalized()
			var v := dir * (1.6 + 2.6 * rnd) + Vector2((rnd2 - 0.5) * 1.5, -1.8 - 1.6 * rnd2)
			var pos := origin + rel + v * age + Vector2(0, 0.5 * SHATTER_GRAVITY * age * age)
			var src: Rect2 = c["src"]
			draw_set_transform(pos, (rnd2 - 0.5) * 0.6 * age, Vector2(k, k))
			draw_rect(Rect2(-src.size * 0.5 - Vector2.ONE, src.size + Vector2(2, 2)), Color(0, 0, 0, 0.25 * fade))
			draw_set_transform(pos, (rnd2 - 0.5) * 0.6 * age, Vector2(sx, k))
			draw_texture_rect_region(tex, Rect2(-src.size * 0.5, src.size), src, Color(1, 1, 1, fade))
			i += 1
