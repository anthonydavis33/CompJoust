class_name RiderShowcase
extends Control
## Profile-screen preview stage: one rider flying around a small scene with its movement
## trail, playing each of its effects. It cycles through every action by itself; the
## action buttons play one on demand. Trails and effects are drawn with the same code as
## the game (TrailView.draw_ribbon / draw_dash_ribbon, Cosmetics.draw_fx, RiderView), so
## what you see here is what opponents see. Visual only; no sim involved.

const STEP := 1.0 / 60.0
const SCALE := 1.5  ## screen px per game px inside the stage
const ACTIONS := ["dash", "hit", "bounce", "land", "death", "win"]
const LABELS := {"fly": "Flying", "dash": "Dash", "hit": "Hit", "bounce": "Bounce", "land": "Landing",
	"death": "Death", "win": "Win"}
const SLOT_FOR := {"fly": "trail", "dash": "dash", "hit": "hit", "bounce": "bounce", "death": "death", "win": "victory"}
const AUTO := ["fly", "dash", "fly", "hit", "fly", "bounce", "land", "fly", "death", "win"]
const WIN_TICKS := 240  ## glide to centre, then hover with the win aura and confetti
const FLY_TICKS := 100
const FLY_SPEED := 1.1  ## game px / tick
const DASH_SPEED := 3.6
const DASH_TICKS := 14
const HALF := 16.0  ## half the 32 px rider

var player := 0
var tunables: SimTunables
var show_lives := 3
var caption: Label  ## optional: shows the action and the item that draws it

var _world: Node2D
var _back: Node2D
var _front: Node2D
var _view: RiderView
var _r := RiderState.new()
var weapon := -1  ## SimStep.WEAPON_*: what the rider holds (-1: the player's kit weapon)
var _acc := 0.0
var _tick := 0
var _pos := Vector2.ZERO
var _vy := 0.0
var _hist: Array[Vector2] = []
var _action := "fly"
var _t := 0  ## ticks into the current action
var _auto_i := 0
var _queued := ""
var _ev := {}  ## effect name -> [start tick, position, flip]
var _dash_from := 0.0
var _dash_end := -100
var _dead := false
var _hole_parts: Array = []  ## black-hole death: chunks captured as the rider died


func _ready() -> void:
	clip_contents = true
	_world = Node2D.new()
	_world.scale = Vector2(SCALE, SCALE)
	add_child(_world)
	_back = Node2D.new()
	_back.draw.connect(_draw_back)
	_world.add_child(_back)
	_view = RiderView.new()
	_view.player = player
	_world.add_child(_view)
	_front = Node2D.new()
	_front.draw.connect(_draw_front)
	_world.add_child(_front)
	_r.facing = 1
	_pos = Vector2(_w() * 0.3, _h() * 0.4)


## Play one action now (from a button); the automatic cycle carries on after it.
func play(action: String) -> void:
	_queued = action


func _w() -> float:
	return size.x / SCALE


func _h() -> float:
	return size.y / SCALE


func _ground_y() -> float:
	return _h() - 10.0  ## surface of the landing platform


func _process(delta: float) -> void:
	_acc = minf(_acc + delta, 0.25)
	while _acc >= STEP:
		_acc -= STEP
		_step()
	_r.lives = 0 if _dead else show_lives
	Kit.ensure_loaded()
	_r.weapon = weapon if weapon >= 0 else Kit.weapon
	_view.visible = not _dead
	_view.position = _pos.round()
	_view.show_frame(_r, _tick, tunables)
	_back.queue_redraw()
	_front.queue_redraw()
	if caption != null:
		var slot: String = SLOT_FOR.get(_action, "")
		var it_name: String = Cosmetics.item(player, slot).get("name", "") if slot != "" else ""
		caption.text = LABELS[_action] + ("  -  " + it_name if it_name != "" else "")


func _start(action: String) -> void:
	_action = action
	_t = 0
	_ground_since = -1
	match action:
		"dash":
			# Dash toward the side with more room.
			_r.facing = 1 if _pos.x < _w() * 0.5 else -1
			_dash_from = _pos.x
			_r.ev_dash = _tick
		"hit":
			_r.facing = 1 if _pos.x < _w() * 0.5 else -1
		"death":
			_vy = -1.5


func _next() -> void:
	if _queued != "":
		_start(_queued)
		_queued = ""
		return
	_auto_i = (_auto_i + 1) % AUTO.size()
	_start(AUTO[_auto_i])


func _step() -> void:
	_tick += 1
	_t += 1
	if _queued != "" and _action == "fly":
		_next()
	var tip := Vector2(float(_r.facing) * (HALF + RiderView.LANCE_REACH), tunables.lance_tip_offset_y / 256.0)
	_r.grounded = 0
	_r.dash_ticks = 0
	_r.vx = 256 * _r.facing  # moving: RiderView plays the gallop (0 when standing still)
	match _action:
		"fly":
			_fly()
			if _t >= FLY_TICKS:
				_next()
		"dash":
			if _t <= DASH_TICKS:
				_r.dash_ticks = DASH_TICKS - _t + 1
				_r.dash_dir = _r.facing
				_pos.x += DASH_SPEED * _r.facing
				_dash_end = _tick
			else:
				_fly()
			if _t >= DASH_TICKS + 30:
				_next()
		"hit":
			# Lunge, then your hit effect lands at the lance tip (on whoever you hit).
			if _t < 10:
				_pos.x += 2.4 * _r.facing
			if _t == 10:
				_ev["hit"] = [_tick, _pos + tip, _r.facing < 0]
			if _t > 10:
				_fly(0.3)
			if _t >= 70:
				_next()
		"bounce":
			# Equal-height clash: your bounce effect at the lance tip and a recoil.
			if _t < 8:
				_pos.x += 2.0 * _r.facing
			if _t == 8:
				_ev["bounce"] = [_tick, _pos + tip, _r.facing < 0]
			if _t > 8 and _t < 26:
				_pos.x -= 2.2 * _r.facing * (1.0 - (_t - 8) / 18.0)
			if _t >= 60:
				_next()
		"land":
			var gy := _ground_y() - HALF
			if _pos.y < gy - 0.5 and _t < 200:
				_pos.y = minf(gy, _pos.y + 1.2)
				_pos.x = lerpf(_pos.x, _w() * 0.5, 0.04)
				_r.vy = 100
			else:
				_pos.y = gy
				_r.grounded = 1
				_r.vx = 0
				if _t > 200 or _land_wait():
					_vy = -2.2
					_next()
		"win":
			# As at the end of a match: the winner hovers mid-stage, aura behind, confetti over.
			_r.vx = 0
			_pos = _pos.lerp(Vector2(_w() * 0.5, _h() * 0.45 + sin(_t * 0.1) * 2.5), 0.08)
			if _t >= WIN_TICKS:
				_next()
		"death":
			# A short stagger, then the death effect where the rider was (pivot at its base,
			# as on the lava surface in a match).
			if not _dead:
				_r.ev_hit = _tick - 1 if _t == 1 else _r.ev_hit
				_vy += 0.12
				_pos.y += _vy
				_r.vy = int(_vy * 256)
				if _t >= 24:
					_dead = true
					_ev["death"] = [_tick, _pos + Vector2(0, HALF), false]
					_hole_parts = PremiumFx.capture(_view)
					_ev["hole"] = [_tick, _pos, false]
					_t = 0
			elif _t > 100:
				_dead = false
				_pos = Vector2(_w() * 0.5, _h() * 0.4)
				_r.ev_respawn = _tick
				_ev["respawn"] = [_tick, _pos, false]
				_next()
	_wrap()
	_hist.push_front(_pos)
	if _hist.size() > 40:
		_hist.pop_back()


var _ground_since := -1


func _land_wait() -> bool:
	if _ground_since < 0:
		_ground_since = _tick
	if _tick - _ground_since > 70:
		_ground_since = -1
		return true
	return false


## Free flight: glide across, flapping to hold height, turning at the edges.
func _fly(speed_k := 1.0) -> void:
	_pos.x += FLY_SPEED * speed_k * _r.facing
	if _pos.x > _w() - 24.0 and _r.facing > 0:
		_r.facing = -1
	elif _pos.x < 24.0 and _r.facing < 0:
		_r.facing = 1
	_vy += 0.08
	var target := _h() * 0.5 + sin(_tick * 0.03) * 6.0
	if _vy > 0.0 and _pos.y > target:
		_vy = -1.6
		_r.ev_flap = _tick + 1
	_vy = clampf(_vy, -2.0, 1.6)
	_pos.y += _vy
	_r.vy = int(_vy * 256)


func _wrap() -> void:
	if _pos.x > _w() + HALF:
		_pos.x -= _w() + HALF * 2
		_hist.clear()
	elif _pos.x < -HALF:
		_pos.x += _w() + HALF * 2
		_hist.clear()


func _draw_back() -> void:
	# The selected arena background at game scale (the part around its centre), dimmed.
	var bg := Cosmetics.tex(Cosmetics.item(-1, "background"), "background.png")
	if bg != null:
		var src := Rect2(bg.get_width() * 0.5 - _w() * 0.5, bg.get_height() * 0.62 - _h() * 0.5, _w(), _h())
		_back.draw_texture_rect_region(bg, Rect2(0, 0, _w(), _h()), src, Color(0.75, 0.75, 0.8))
		_back.draw_set_transform(-src.position, 0.0, Vector2.ONE)  # same motion as in the arena
		ArenaAmbient.draw(_back, Cosmetics.item(-1, "background"), _tick / 60.0)
		_back.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	# Landing platform from the selected arena, centred at the bottom.
	var plat := Cosmetics.item(-1, "platform")
	var tex := Cosmetics.tex(plat, "platform.png")
	if tex != null:
		var sy: float = plat.get("surface_y", 0)
		_back.draw_texture(tex, Vector2(_w() * 0.5 - tex.get_width() * 0.5, _ground_y() - sy))
	if _action == "win":
		var k := clampf(_t / 30.0, 0.0, 1.0)
		VictoryFx.draw_aura(_back, Cosmetics.item(player, "victory"), _pos, _t, 1.0 - pow(1.0 - k, 3.0),
			RiderView.COLORS[player])
	if _dead:
		return
	var pts := PackedVector2Array([_pos])
	for i in mini(_hist.size(), TrailView.RIBBON_TICKS):
		if i > 0 and _hist[i].distance_to(_hist[i - 1]) > 40.0:
			break
		pts.append(_hist[i])
	var dash_it := Cosmetics.item(player, "dash")
	var hide_trail: bool = dash_it.get("hides_trail", false) and _r.ev_dash >= 0 and _tick - _r.ev_dash < DASH_TICKS + 30
	if (_action != "land" or _r.grounded == 0) and not hide_trail:
		TrailView.draw_ribbon(_back, pts, Cosmetics.item(player, "trail"), _tick, player)
	# Dash: ribbon from where it started, then afterimages.
	var ago := _tick - _dash_end
	if _r.ev_dash >= 0 and (_r.dash_ticks > 0 or ago < TrailView.DASH_FADE_TICKS):
		var fade := 1.0 if _r.dash_ticks > 0 else 1.0 - float(ago) / TrailView.DASH_FADE_TICKS
		var it := dash_it
		var length := minf(absf(_pos.x - _dash_from), TrailView.DASH_MAX_LEN) * (0.4 + 0.6 * fade)
		if it.get("procedural", "") == "sonic":
			PremiumFx.draw_sonic(_back, _pos, float(_r.facing), length, _tick - _r.ev_dash, _r.dash_ticks > 0, fade)
			return
		TrailView.draw_dash_ribbon(_back, it, _pos, float(_r.facing), length, fade)
		var tint := Color.from_string(it.get("tint", "#ffffff"), Color.WHITE)
		for g in range(TrailView.GHOSTS, 0, -1):
			var k := g * TrailView.GHOST_SPACING_TICKS
			if k < _hist.size() and absf(_hist[k].x - _pos.x) < 64.0:
				_view.draw_ghost(_back, _hist[k].round(), Color(tint.r, tint.g, tint.b, (0.5 - 0.12 * g) * fade))


func _draw_front() -> void:
	if _action == "win" and _t > 20:
		VictoryFx.draw_confetti(_front, Cosmetics.item(player, "confetti"), _t - 20, RiderView.COLORS[player],
			Vector2(_w(), _h()))
	for name in _ev:
		var e: Array = _ev[name]
		var age: int = _tick - int(e[0])
		var at: Vector2 = e[1]
		if name == "hole":
			var dit := Cosmetics.item(player, "death")
			match dit.get("procedural", ""):
				"black_hole":
					PremiumFx.draw_black_hole(_front, _hole_parts, at, age, 7)
				"bone_hand":
					PremiumFx.draw_bone_hand(_front, dit, _hole_parts, at, age, 7)
			continue
		if name == "bounce" and PremiumFx.draw_bounce(_front, Cosmetics.item(player, "bounce"), at,
				Vector2(1.0 if e[2] else -1.0, 0), age):
			continue
		if name == "hit" and Cosmetics.item(player, "hit").has("procedural"):
			var hproc: String = Cosmetics.item(player, "hit")["procedural"]
			if hproc == "slash":
				PremiumFx.draw_slash(_front, at, age, int(e[0]))
			else:
				PremiumFx.draw_explosion(_front, at, -1.0 if e[2] else 1.0, age, int(e[0]))
			continue
		if name == "death" and Cosmetics.item(player, "death").has("procedural"):
			continue
		if name == "respawn":
			if age < 20:
				_front.draw_arc(at, 20.0 - age, 0, TAU, 20, Color(0.6, 0.9, 1, 1.0 - age / 20.0), 1.5)
			continue
		var it := Cosmetics.item(player, name)
		if not Cosmetics.draw_fx(_front, it, age, at, e[2]) and age < 18:
			_front.draw_arc(at, 4.0 + age * 1.5, 0, TAU, 20, Color(1, 1, 1, 1.0 - age / 18.0), 2.0)
