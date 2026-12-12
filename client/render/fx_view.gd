class_name FxView
extends Node2D
## Short-lived effects driven by the event ticks stored in state (so they survive
## rollback re-sims and replays), drawn from each player's cosmetic effects:
##   hit    - the ATTACKER's hit effect, on the rider who got hit
##   bounce - each rider's own bounce effect, on their side of the clash (and ceiling bounces)
##   death  - the dying rider's death effect, at the lava/hand death spot
##   armor burst - when a hit costs the chest piece (lives 3->2) or the helmet (2->1),
##          that piece's own sprite shatters into chunks that fly off with gravity
## Trails live in TrailView (drawn behind the riders). Procedural fallbacks are used for
## any slot without art.

const PX := 1.0 / SimConst.SUB
const BURST_CELL := 7  ## art px per chunk side
const BURST_TICKS := 60
const BURST_FLASH_TICKS := 8
const BURST_GRAVITY := 0.09  ## game px / tick^2

var game: Game
var _bursts: Dictionary = {}  ## "p:tick" -> {p, tick, tex, origin, flip, push, chunks}
var _holes: Dictionary = {}  ## "p:tick" -> captured rider chunks for a black-hole death
static var _chunk_cache: Dictionary = {}  ## texture rid -> Array of {src: Rect2, off: Vector2}


func _draw() -> void:
	var s := game.state
	var now := game.view_tick()
	var last := now - 1
	_update_bursts(s, now)
	for key in _holes.keys():  # forget finished / rolled-back black holes
		var t := int(String(key).get_slice(":", 1))
		if t > now or now - t > PremiumFx.BH_TICKS + 60:
			_holes.erase(key)
	_draw_bursts(now)
	for p in 2:
		var r := s.riders[p]
		var pos := game.render_pos(p)
		# Ceiling bounce.
		var age := last - r.ev_ceiling
		if r.ev_ceiling >= 0 and age < 40:
			var cb := Cosmetics.item(p, "bounce")
			if PremiumFx.draw_bounce(self, cb, Vector2(pos.x, 3), Vector2.DOWN, age):
				pass
			elif age < 30 and not Cosmetics.draw_fx(self, cb, age, Vector2(pos.x, 3)):
				_fallback_ceiling(pos, age)
		# Hit on rider p, drawn with the attacker's effect.
		age = last - r.ev_hit
		if r.ev_hit >= 0 and age < 60:
			var hit := Cosmetics.item(1 - p, "hit")
			var proc: String = hit.get("procedural", "")
			if proc != "":
				# Pinned where the hit happened (the loser flies off), cached per hit event.
				var key := "h%d:%d" % [p, r.ev_hit]
				if not _holes.has(key):
					var away := signf(pos.x - game.render_pos(1 - p).x)
					_holes[key] = [pos, away if away != 0.0 else 1.0]
				var hp: Vector2 = _holes[key][0]
				if proc == "slash":
					PremiumFx.draw_slash(self, hp, age, r.ev_hit * 3 + p)
				else:
					PremiumFx.draw_explosion(self, hp, _holes[key][1], age, r.ev_hit * 3 + p)
			elif not Cosmetics.draw_fx(self, hit, age, pos, s.riders[1 - p].facing < 0):
				if age < 18:
					draw_arc(pos, 6.0 + age * 2.0, 0, TAU, 20, Color(1, 1, 1, 1.0 - age / 18.0), 2.0)
		# Death (lava or hand grab) with the dying rider's own effect.
		# Held by the hand: its fist closes over the rider (the arm is drawn by ArenaView).
		if r.grabbed != 0 and r.lives > 0 and not game.is_over():
			var hp := DeathFloor.hold_points(pos, game.tunables.rider_h * PX, r.grab_side, s.lava_y * PX)
			DeathFloor.draw_fist(self, hp[0], hp[1])
		var dt := r.ev_lava
		age = last - dt
		# (The match-ending death is shown by VictoryView's shatter instead.)
		if dt >= 0 and age < 90 and not (game.is_over() and r.lives <= 0):
			var at := Vector2(r.death_x * PX, s.lava_y * PX)
			var death := Cosmetics.item(p, "death")
			var dproc: String = death.get("procedural", "")
			if dproc != "":
				var key := "%d:%d" % [p, dt]
				if not _holes.has(key):
					_holes[key] = PremiumFx.capture(game.arena.rider_view(p) if game.arena != null else null)
				if dproc == "bone_hand":
					PremiumFx.draw_bone_hand(self, death, _holes[key], at - Vector2(0, 14), age, p * 17 + dt)
				else:
					PremiumFx.draw_black_hole(self, _holes[key], at - Vector2(0, 14), age, p * 17 + dt)
			elif not Cosmetics.draw_fx(self, death, age, at):
				if r.ev_lava == dt and age < 30:
					_fallback_splash(at, age)
		# Respawn shimmer (not a cosmetic slot).
		age = last - r.ev_respawn
		if r.ev_respawn >= 0 and age < 20:
			draw_arc(pos, 20.0 - age, 0, TAU, 20, Color(0.6, 0.9, 1, 1.0 - age / 20.0), 1.5)
	# Equal-height clash: each rider's own bounce effect on their side of the contact.
	var bage := last - s.ev_bounce
	if s.ev_bounce >= 0 and bage < 60:
		var a := game.render_pos(0)
		var b := game.render_pos(1)
		if a.distance_to(b) < 80.0:
			var mid := (a + b) * 0.5
			var drew := false
			for p in 2:
				var side := mid + ((a if p == 0 else b) - mid).limit_length(4.0)
				var bit := Cosmetics.item(p, "bounce")
				var push := Vector2(signf((a if p == 0 else b).x - mid.x), 0)
				if push.x == 0.0:
					push.x = -1.0 if p == 0 else 1.0
				if PremiumFx.draw_bounce(self, bit, side, push, bage):
					drew = true
					continue
				drew = Cosmetics.draw_fx(self, bit, bage, side, p == 1) or drew
			if not drew and bage < 10:
				_fallback_clash(mid, bage)


# ---------------------------------------------------------------- armor burst

func _update_bursts(s: MatchState, now: int) -> void:
	# Drop bursts from "the future" (rollback / restart) and finished ones.
	for key in _bursts.keys():
		var b: Dictionary = _bursts[key]
		if b["tick"] > now or now - b["tick"] > BURST_TICKS:
			_bursts.erase(key)
	for p in 2:
		var r := s.riders[p]
		if r.ev_hit < 0 or now - r.ev_hit > 10:
			continue
		var key := "%d:%d" % [p, r.ev_hit]
		if _bursts.has(key):
			continue
		var slot := "chest" if r.lives == 2 else ("helmet" if r.lives == 1 else "")
		if slot == "":
			continue
		var info := RiderView.piece_info(p, slot, r.facing)
		if info.is_empty():
			continue
		var att := s.riders[1 - p]
		var push := signf(game.render_pos(p).x - game.render_pos(1 - p).x)
		if push == 0.0:
			push = float(att.facing)  # same x: knocked the way the attacker faces
		_bursts[key] = {"p": p, "tick": r.ev_hit, "tex": info["tex"], "flip": info["flip"],
			"origin": game.render_pos(p) + info["center"], "push": push,
			"chunks": chunks_for(info["tex"])}


## Split a piece texture into BURST_CELL-sized chunks that contain opaque pixels.
static func chunks_for(tex: Texture2D) -> Array:
	var id := tex.get_rid().get_id()
	if _chunk_cache.has(id):
		return _chunk_cache[id]
	var out: Array = []
	var img := tex.get_image()
	if img != null:
		if img.is_compressed():
			img.decompress()
		var w := img.get_width()
		var h := img.get_height()
		for cy in range(0, h, BURST_CELL):
			for cx in range(0, w, BURST_CELL):
				var n := 0
				for y in range(cy, mini(cy + BURST_CELL, h)):
					for x in range(cx, mini(cx + BURST_CELL, w)):
						if img.get_pixel(x, y).a > 0.1:
							n += 1
				if n >= 3:
					var src := Rect2(cx, cy, mini(BURST_CELL, w - cx), mini(BURST_CELL, h - cy))
					out.append({"src": src, "off": src.get_center() - Vector2(w, h) * 0.5})
	_chunk_cache[id] = out
	return out


func _draw_bursts(now: int) -> void:
	var k := Cosmetics.ART_SCALE
	for b in _bursts.values():
		var age: int = now - b["tick"]
		if age < 0:
			continue
		var tex: Texture2D = b["tex"]
		var flip: bool = b["flip"]
		var sx := -k if flip else k
		# 1) the piece flashes where it was knocked off, with a bright starburst
		if age < BURST_FLASH_TICKS:
			var fk := 1.0 - float(age) / BURST_FLASH_TICKS
			var o: Vector2 = b["origin"]
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
			draw_arc(o, 3.0 + age * 2.4, 0.0, TAU, 24, Color(1, 1, 0.85, fk), 2.0)
			for j in 10:
				var ang := TAU * j / 10.0 + 0.3
				var d := Vector2(cos(ang), sin(ang))
				draw_line(o + d * (2.0 + age * 2.0), o + d * (7.0 + age * 3.2), Color(1, 1, 1, fk), 2.0)
			draw_set_transform(o, 0.0, Vector2(sx, k))
			draw_texture(tex, -tex.get_size() * 0.5, Color(2, 2, 2, fk))
		# 2) chunks fly outward (away from the attacker), arc down and spin
		var fade := clampf(float(BURST_TICKS - age) / 15.0, 0.0, 1.0)
		var i := 0
		for c in b["chunks"]:
			var off: Vector2 = c["off"] * k
			if flip:
				off.x = -off.x
			var rnd := hash01(b["tick"] * 131 + b["p"] * 7919 + i * 31)
			var rnd2 := hash01(b["tick"] * 17 + i * 97 + 5)
			var dir := off.normalized() if off.length() > 0.5 else Vector2(rnd - 0.5, -1).normalized()
			var v := dir * (1.4 + 2.0 * rnd) + Vector2(b["push"] * (0.8 + 1.0 * rnd2), -1.6 - 1.2 * rnd2)
			var t := float(age)
			var pos: Vector2 = b["origin"] + off + v * t + Vector2(0, 0.5 * BURST_GRAVITY * t * t)
			var rot := (rnd2 - 0.5) * 0.5 * t
			var src: Rect2 = c["src"]
			# dark backing so chunks read on any background
			draw_set_transform(pos, rot, Vector2(k, k))
			draw_rect(Rect2(-src.size * 0.5 - Vector2.ONE, src.size + Vector2(2, 2)), Color(0, 0, 0, 0.55 * fade))
			draw_set_transform(pos, rot, Vector2(sx, k))
			draw_texture_rect_region(tex, Rect2(-src.size * 0.5, src.size), src, Color(1, 1, 1, fade))
			i += 1
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


static func hash01(n: int) -> float:
	var x := (n * 2654435761) & 0xFFFFFFFF
	x = ((x >> 16) ^ x) * 0x45d9f3b & 0xFFFFFFFF
	x = (x >> 16) ^ x
	return float(x & 0xFFFF) / 65535.0


# ---------------------------------------------------------------- fallbacks

func _fallback_ceiling(pos: Vector2, age: int) -> void:
	if age >= 14:
		return
	var k := 1.0 - age / 14.0
	draw_rect(Rect2(pos.x - 24, 0, 48, 3), Color(1, 1, 1, k))
	for i in 7:
		var ang := PI * (0.15 + 0.7 * i / 6.0)
		var d := Vector2(cos(ang), sin(ang))
		draw_line(Vector2(pos.x, 2) + d * age * 1.2, Vector2(pos.x, 2) + d * (age * 1.2 + 8 * k),
			Color(1, 0.95, 0.6, k), 1.5)


func _fallback_splash(at: Vector2, age: int) -> void:
	var k3 := 1.0 - age / 30.0
	for i in 6:
		var dx := (i - 2.5) * 5.0
		var h := (age * (2.4 - 0.1 * age)) * (1.0 - absf(dx) / 20.0) * 4.0
		draw_circle(Vector2(at.x + dx * (1 + age * 0.08), at.y - maxf(h, 0.0)), 2.0, Color(1, 0.6, 0.1, k3))


func _fallback_clash(mid: Vector2, bage: int) -> void:
	var k4 := 1.0 - bage / 10.0
	for i in 8:
		var ang := TAU * i / 8.0
		draw_line(mid, mid + Vector2(cos(ang), sin(ang)) * (4 + bage * 1.5), Color(1, 1, 0.5, k4), 1.5)
