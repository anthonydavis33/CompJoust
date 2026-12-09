class_name HumanInputSource
extends InputSource
## One human player.
## Touch: tap the left/right screen half = flap that way, fired on touch-DOWN.
## A horizontal swipe past swipe_min_px within swipe_max_ms of touch-down also dashes.
## Keyboard (desktop dev mode):
##   P1: A / D flap, Left-Shift + A / D (or Q / E) dash
##   P2: Left / Right flap, Right-Shift + Left / Right dash

const MAX_QUEUE := 4

var player := 0
var use_touch := true
var host: Node  ## must provide ui_blocks(pos) -> bool and a `tunables` property

var _queue: Array[int] = []
var _touches := {}  ## index -> [start_pos: Vector2, start_ms: int, dashed: bool]
var _shift := false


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
	var dx: float = e.position.x - (tr[0] as Vector2).x
	if absf(dx) >= t.swipe_min_px:
		_push(SimInput.dash(1 if dx > 0.0 else -1))
		tr[2] = true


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
	if not e.pressed or e.echo:
		return
	var flap := 0
	var dash := 0
	var k := e.physical_keycode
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
	else:
		match k:
			KEY_LEFT:
				flap = -1
			KEY_RIGHT:
				flap = 1
	if flap != 0 and _shift:
		dash = flap
		flap = 0
	if flap != 0:
		_push(SimInput.flap(flap))
	if dash != 0:
		_push(SimInput.dash(dash))
