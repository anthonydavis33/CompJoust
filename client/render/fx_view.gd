class_name FxView
extends Node2D
## Short-lived effects driven by the event ticks stored in state (so they survive
## rollback re-sims and replays), drawn from each player's cosmetic effects:
##   hit    - the ATTACKER's hit effect, on the rider who got hit
##   bounce - each rider's own bounce effect, on their side of the clash (and ceiling bounces)
##   death  - the dying rider's death effect, at the lava/hand death spot
##   trail  - the rider's own trail puffs while dashing or flying near top speed
## Procedural fallbacks are used for any slot without art.

const PX := 1.0 / SimConst.SUB
const TRAIL_DASH_EVERY := 2  ## ticks between trail puffs while dashing
const TRAIL_FAST_EVERY := 8  ## ticks between puffs at >= 85% of max horizontal speed

var game: Game
var _puffs: Array[Dictionary] = []  ## {p, pos, born, flip}
var _last_puff_tick := [-100, -100]


func _draw() -> void:
	var s := game.state
	var t := game.tunables
	var last := s.tick - 1
	_update_trail(s, t)
	_draw_trail(s)
	for p in 2:
		var r := s.riders[p]
		var pos := game.render_pos(p)
		# Ceiling bounce.
		var age := last - r.ev_ceiling
		if r.ev_ceiling >= 0 and age < 30:
			if not Cosmetics.draw_fx(self, Cosmetics.item(p, "bounce"), age, Vector2(pos.x, 3)):
				_fallback_ceiling(pos, age)
		# Hit on rider p, drawn with the attacker's effect.
		age = last - r.ev_hit
		if r.ev_hit >= 0 and age < 60:
			if not Cosmetics.draw_fx(self, Cosmetics.item(1 - p, "hit"), age, pos, s.riders[1 - p].facing < 0):
				if age < 18:
					draw_arc(pos, 6.0 + age * 2.0, 0, TAU, 20, Color(1, 1, 1, 1.0 - age / 18.0), 2.0)
		# Death (lava or hand grab) with the dying rider's own effect.
		var dt := maxi(r.ev_lava, r.ev_grab)
		age = last - dt
		if dt >= 0 and age < 90:
			var at := Vector2(r.death_x * PX, s.lava_y * PX)
			if not Cosmetics.draw_fx(self, Cosmetics.item(p, "death"), age, at):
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
				drew = Cosmetics.draw_fx(self, Cosmetics.item(p, "bounce"), bage, side, p == 1) or drew
			if not drew and bage < 10:
				_fallback_clash(mid, bage)


# ---------------------------------------------------------------- trail

func _update_trail(s: MatchState, t: SimTunables) -> void:
	var now := s.tick
	# Rollback/restart moved time backwards: drop puffs "from the future".
	_puffs = _puffs.filter(func(d: Dictionary) -> bool: return d["born"] <= now)
	for p in 2:
		if _last_puff_tick[p] > now:
			_last_puff_tick[p] = -100
		var r := s.riders[p]
		if r.lives <= 0:
			continue
		var every := 0
		if r.dash_ticks > 0:
			every = TRAIL_DASH_EVERY
		elif absi(r.vx) * 100 >= t.max_speed_x * 85 and r.grounded == 0:
			every = TRAIL_FAST_EVERY
		if every > 0 and now - _last_puff_tick[p] >= every:
			_last_puff_tick[p] = now
			var dir := signi(r.vx) if r.vx != 0 else r.facing
			var pos := game.render_pos(p) - Vector2(dir * 8.0, 0)
			_puffs.append({"p": p, "pos": pos, "born": now, "flip": dir < 0})
	if _puffs.size() > 64:
		_puffs = _puffs.slice(_puffs.size() - 64)


func _draw_trail(s: MatchState) -> void:
	var keep: Array[Dictionary] = []
	for d in _puffs:
		var it := Cosmetics.item(d["p"], "trail")
		var age: int = s.tick - d["born"]
		if it.is_empty():
			if age < 10:
				var y: float = d["pos"].y
				var x: float = d["pos"].x
				var dir := -1.0 if d["flip"] else 1.0
				draw_line(Vector2(x, y), Vector2(x - dir * (6 + age), y), Color(1, 1, 1, 0.6 * (1.0 - age / 10.0)), 1.0)
				keep.append(d)
		elif Cosmetics.draw_fx(self, it, age, d["pos"], d["flip"], 0.85):
			keep.append(d)
	_puffs = keep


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
