class_name DebugMenu
extends PanelContainer
## F2 / DBG button. Live-edit every tunable. Editing a sim tunable mid-match marks
## the match "tainted" (its replay can't reproduce the change, so it isn't saved).
## "Save" persists tunables to user://tunables.tres; they load at next launch.

const TUNABLES_PATH := "user://tunables.tres"

var game: Game
var _spins := {}
var _overlay_check: CheckBox
var _interp_check: CheckBox


func _ready() -> void:
	position = Vector2(372, 40)
	size = Vector2(264, 316)
	custom_minimum_size = size
	var th := Theme.new()
	th.default_font_size = 9
	theme = th

	var v := VBoxContainer.new()
	add_child(v)
	var row1 := HBoxContainer.new()
	v.add_child(row1)
	_button(row1, "Pause", func() -> void: game.paused = not game.paused)
	_button(row1, "Step", game.step_once)
	_button(row1, "Restart", game.start_match)
	_button(row1, "Menu", game.quit_to_menu)
	_button(row1, "X", func() -> void: visible = false)

	var row2 := HBoxContainer.new()
	v.add_child(row2)
	_overlay_check = CheckBox.new()
	_overlay_check.text = "Overlay"
	_overlay_check.toggled.connect(func(on: bool) -> void: game.overlay.visible = on)
	row2.add_child(_overlay_check)
	_interp_check = CheckBox.new()
	_interp_check.text = "Interp"
	_interp_check.toggled.connect(func(on: bool) -> void: game.interpolate = on)
	row2.add_child(_interp_check)
	_button(row2, "Defaults", _on_defaults)
	_button(row2, "Save", _on_save)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(scroll)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(grid)
	for key: String in SimTunables.SIM_KEYS + SimTunables.CLIENT_KEYS:
		var lbl := Label.new()
		lbl.text = key if key in SimTunables.SIM_KEYS else key + " (client)"
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(lbl)
		var spin := SpinBox.new()
		var rng: Array = SimTunables.RANGES.get(key, [-100000, 100000])
		spin.min_value = rng[0]
		spin.max_value = rng[1]
		spin.step = 1
		spin.rounded = true
		spin.custom_minimum_size = Vector2(84, 0)
		spin.value_changed.connect(_on_value.bind(key))
		grid.add_child(spin)
		_spins[key] = spin
	refresh_values()


func refresh_values() -> void:
	if game == null or game.tunables == null:
		return
	for key in _spins:
		(_spins[key] as SpinBox).set_value_no_signal(game.tunables.get(key))
	if _overlay_check:
		_overlay_check.set_pressed_no_signal(game.overlay.visible)
		_interp_check.set_pressed_no_signal(game.interpolate)


func _on_value(value: float, key: String) -> void:
	game.tunables.set(key, int(value))
	if key in SimTunables.SIM_KEYS:
		game.tainted = true


func _on_defaults() -> void:
	game.tunables.reset_defaults()
	game.tainted = true
	refresh_values()


func _on_save() -> void:
	var err := ResourceSaver.save(game.tunables, TUNABLES_PATH)
	print("tunables saved: ", error_string(err))


func _button(parent: Control, text: String, cb: Callable) -> void:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(cb)
	parent.add_child(b)
