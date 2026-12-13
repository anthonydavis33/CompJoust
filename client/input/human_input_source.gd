class_name HumanInputSource
extends InputSource
## One human player.
## Touch: tap the left/right screen half = flap that way, fired on touch-DOWN.
## A swipe past swipe_min_px within swipe_max_ms of touch-down also dashes: sideways,
## diagonally (up/down and sideways), or straight up/down (= 45 degrees the way you face).
## The ability button (host.ability_button_hit) uses the ability instead of flapping.
## Keyboard (desktop dev mode):
##   P1: A / D flap, Left-Shift + A / D (or Q / E) dash; hold W / S for an up / down dash
##       (Shift + W / S alone: up / down the way you face); F = ability
##   P2: Left / Right flap, Right-Shift + Left / Right dash; hold Up / Down to tilt it;
##       Enter or Right-Ctrl = ability
## A swipe is diagonal when its smaller axis is at least DIAG_RATIO of the larger.

const MAX_QUEUE := 4
const DIAG_RATIO := 0.45  ## tan(24 deg): swipes within 24 degrees of an axis count as that axis

var player := 0
var use_touch := true
var host: Node  ## must provide ui_blocks(pos) -> bool and a `tunables` property

var _queue: Array[int] = []
var _touches := {}  ## index -> [start_pos: Vector2, start_ms: int, dashed: bool]
var _shift := false
var _vert := 0  ## keyboard: -1 W/Up held, +1 S/Down held
var _up_held := false
var _down_held := false


func _init(p_player: int, p_use_touch: bool, p_host: Node) -> void:
	player = p_player
	use_touch = p_use_touch
	host = p_host


func handle_event(e: InputEvent) -> void:
	if use_touch and e is InputEventScreenTouch:
		_on_touch(e)
	elif use_touch and e is InputEventScreenDrag:
		_on_drag(e)
	elif e is InputEventKey:
		_on_key(e)


func poll(_s: MatchState, _t: SimTunables, _idx: int) -> int:
	if _queue.is_empty():
		return SimInput.NONE
	return _queue.pop_front()


func clear() -> void:
	_queue.clear()
	_touches.clear()


func _push(input: int) -> void:
	if _queue.size() < MAX_QUEUE:
		_queue.append(input)


func _on_touch(e: InputEventScreenTouch) -> void:
	if not e.pressed:
		_touches.erase(e.index)
		return
	if host.has_method("ability_button_hit") and host.ability_button_hit(e.position, player):
		_push(SimInput.ABILITY)
		return
	if host.ui_blocks(e.position):
		return
	var half: float = host.get_viewport_rect().size.x * 0.5
	_push(SimInput.flap(-1 if e.position.x < half else 1))
	_touches[e.index] = [e.position, Time.get_ticks_msec(), false]


func _on_drag(e: InputEventScreenDrag) -> void:
	var tr: Variant = _touches.get(e.index)
	if tr == null or tr[2]:
		return
	var t: SimTunables = host.tunables
	if Time.get_ticks_msec() - int(tr[1]) > t.swipe_max_ms:
		return
	var d: Vector2 = e.position - (tr[0] as Vector2)
	if d.length() >= t.swipe_min_px:
		_push(swipe_input(d))
		tr[2] = true


## The dash a swipe of `d` (screen px, +y down) asks for.
static func swipe_input(d: Vector2) -> int:
	var ax := absf(d.x)
	var ay := absf(d.y)
	var h := 0
	var v := 0
	if ax >= ay * DIAG_RATIO:
		h = 1 if d.x > 0.0 else -1
	if ay >= ax * DIAG_RATIO:
		v = 1 if d.y > 0.0 else -1
	return SimInput.dash(h, v)


func _on_key(e: InputEventKey) -> void:
	if e.keycode == KEY_SHIFT:
		var mine := false
		match e.location:
			KEY_LOCATION_LEFT:
				mine = player == 0
			KEY_LOCATION_RIGHT:
				mine = player == 1
			_:
				mine = player == 0
		if mine:
			_shift = e.pressed
		return
	var k := e.physical_keycode
	var up_key := KEY_W if player == 0 else KEY_UP
	var down_key := KEY_S if player == 0 else KEY_DOWN
	if k == up_key:
		_up_held = e.pressed
	elif k == down_key:
		_down_held = e.pressed
	_vert = (1 if _down_held else 0) - (1 if _up_held else 0)
	if not e.pressed or e.echo:
		return
	var flap := 0
	var dash := 0
	if player == 0:
		match k:
			KEY_A:
				flap = -1
			KEY_D:
				flap = 1
			KEY_Q:
				dash = -1
			KEY_E:
				dash = 1
			KEY_F:
				_push(SimInput.ABILITY)
				return
	else:
		match k:
			KEY_LEFT:
				flap = -1
			KEY_RIGHT:
				flap = 1
			KEY_ENTER, KEY_KP_ENTER, KEY_CTRL:
				if k != KEY_CTRL or e.location == KEY_LOCATION_RIGHT:
					_push(SimInput.ABILITY)
				return
	if _shift and (k == up_key or k == down_key):
		_push(SimInput.dash(0, _vert))  # straight up / down: tilted the way you face
		return
	if flap != 0 and _shift:
		dash = flap
		flap = 0
	if flap != 0:
		_push(SimInput.flap(flap))
	if dash != 0:
		_push(SimInput.dash(dash, _vert))
