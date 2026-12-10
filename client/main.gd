extends Node
## App entry: menus and screen switching. UI is built in code to keep scenes trivial.

const AUTOTEST_TRIGGER := "user://autotest"
const TEST_REPORT_PATH := "user://determinism_report.txt"

var tunables: SimTunables
var bot_level := 1

var _screen: Node = null
var _ui: CanvasLayer


func _ready() -> void:
	var th := Theme.new()
	th.default_font_size = 13
	get_tree().root.theme = th
	tunables = _load_tunables()
	_ui = CanvasLayer.new()
	add_child(_ui)
	# Dev shortcuts: godot --path . -- --autostart=bot|local2p|botbot [--overlay] [--short]
	# --short compresses the timeline (sink at 10 s, sudden death at 25 s, cap at 40 s).
	if OS.get_cmdline_user_args().has("--short"):
		tunables = tunables.copy()
		tunables.normal_ticks = 600
		tunables.sudden_death_tick = 1500
		tunables.hard_cap_tick = 2400
	# Autotest: run the determinism suite at launch, print every line prefixed "CJTEST "
	# (visible in `adb logcat -s godot`), write user://determinism_report.txt, then quit.
	# Desktop: `-- --autotest`. Android (launch args aren't forwarded): create the trigger
	# file user://autotest - see tools/android_test.ps1.
	var trigger := FileAccess.file_exists(AUTOTEST_TRIGGER)
	if trigger or OS.get_cmdline_user_args().has("--autotest"):
		if trigger:
			DirAccess.remove_absolute(AUTOTEST_TRIGGER)
		var suite := DeterminismSuite.new()
		var ok := suite.run_all(false)
		save_test_report(suite.report)
		for line in suite.report:
			print("CJTEST ", line)
		get_tree().quit(0 if ok else 1)
		return
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--autostart="):
			start_game(arg.get_slice("=", 1))
			if OS.get_cmdline_user_args().has("--overlay"):
				(_screen as Game).overlay.visible = true
			return
	if OS.get_cmdline_user_args().has("--cosmetics"):
		show_cosmetics()
		return
	show_main_menu()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST and _screen is Game:
		(_screen as Game).quit_to_menu()


func _load_tunables() -> SimTunables:
	if ResourceLoader.exists(DebugMenu.TUNABLES_PATH):
		var t := ResourceLoader.load(DebugMenu.TUNABLES_PATH, "", ResourceLoader.CACHE_MODE_IGNORE) as SimTunables
		if t != null:
			return t
	return SimTunables.new()


func _clear() -> void:
	if _screen != null:
		_screen.queue_free()
		_screen = null


func _make_screen(title: String) -> VBoxContainer:
	_clear()
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_ui.add_child(root)
	_screen = root
	var bg := ColorRect.new()
	bg.color = Color(0.06, 0.06, 0.12)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(bg)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(center)
	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(300, 0)
	center.add_child(box)
	var lbl := Label.new()
	lbl.text = title
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.add_theme_font_size_override("font_size", 20)
	box.add_child(lbl)
	return box


func _button(parent: Control, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 30)
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


# ---------------------------------------------------------------- screens

func show_main_menu() -> void:
	var box := _make_screen("COMPJOUST  (prototype)")
	_button(box, "Play vs Bot", func() -> void: start_game("bot"))
	_button(box, "Local 2P (keyboard)", func() -> void: start_game("local2p"))
	_button(box, "Watch Bot vs Bot", func() -> void: start_game("botbot"))
	var lvl := OptionButton.new()
	for n in ["Bot: easy", "Bot: normal", "Bot: hard"]:
		lvl.add_item(n)
	lvl.selected = bot_level
	lvl.item_selected.connect(func(i: int) -> void: bot_level = i)
	box.add_child(lvl)
	_button(box, "Cosmetics", show_cosmetics)
	_button(box, "Replays", show_replays)
	_button(box, "Determinism tests", show_tests)
	var help := Label.new()
	help.add_theme_font_size_override("font_size", 9)
	help.text = ("Touch: tap left/right half = flap, swipe = dash\n"
		+ "P1: A/D flap, L-Shift+A/D or Q/E dash   P2: arrows, R-Shift+arrows dash\n"
		+ "F1 overlay  F2 tunables  F3 pause  F4 step  F5 restart  Esc menu")
	help.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(help)
	if ResourceLoader.exists(DebugMenu.TUNABLES_PATH):
		var note := Label.new()
		note.add_theme_font_size_override("font_size", 9)
		note.text = "Using saved tunables (user://tunables.tres)"
		note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		box.add_child(note)


func start_game(mode: String, playback: Replay = null) -> void:
	_clear()
	var g := Game.new()
	g.setup(mode, tunables, playback, bot_level)
	g.exit_requested.connect(show_main_menu)
	add_child(g)
	_screen = g


func show_cosmetics() -> void:
	var box := _make_screen("Cosmetics")
	box.custom_minimum_size = Vector2(600, 0)
	var scr := CosmeticsScreen.new()
	scr.tunables = tunables
	scr.back_requested.connect(show_main_menu)
	box.add_child(scr)


func show_replays() -> void:
	var box := _make_screen("Replays")
	var files := DeterminismSuite.list_replays(Game.REPLAY_DIR)
	files.reverse()  # newest first
	files.append_array(DeterminismSuite.list_replays(DeterminismSuite.GOLDEN_DIR))
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(560, 230)
	box.add_child(scroll)
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(list)
	if files.is_empty():
		var l := Label.new()
		l.text = "No replays yet. Finish a match and it is saved automatically."
		list.add_child(l)
	var status_labels: Array[Label] = []
	for path in files:
		var row := HBoxContainer.new()
		list.add_child(row)
		var name_lbl := Label.new()
		name_lbl.text = path.get_file() + ("  [golden]" if path.begins_with(DeterminismSuite.GOLDEN_DIR) else "")
		name_lbl.add_theme_font_size_override("font_size", 10)
		name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_lbl.clip_text = true
		row.add_child(name_lbl)
		var status := Label.new()
		status.add_theme_font_size_override("font_size", 10)
		status.custom_minimum_size = Vector2(150, 0)
		row.add_child(status)
		status_labels.append(status)
		_button(row, "Play", func() -> void:
			var r := Replay.load_file(path)
			if r != null:
				start_game("replay", r)
			else:
				status.text = "unreadable")
		_button(row, "Verify", func() -> void: status.text = _verify_text(path))
	var bottom := HBoxContainer.new()
	box.add_child(bottom)
	_button(bottom, "Verify all", func() -> void:
		for i in files.size():
			status_labels[i].text = _verify_text(files[i]))
	_button(bottom, "Back", show_main_menu)


func _verify_text(path: String) -> String:
	var r := Replay.load_file(path)
	if r == null:
		return "unreadable"
	var res := ReplayRunner.verify(r)
	return ("OK " if res.ok else "FAIL ") + SimHash.to_hex(res.hash)


func show_tests() -> void:
	var box := _make_screen("Determinism tests")
	var out := TextEdit.new()
	out.editable = false
	out.custom_minimum_size = Vector2(600, 240)
	out.add_theme_font_size_override("font_size", 9)
	out.text = "Runs the same suite as tools/run_tests (golden replays, rollback, purity, benchmark)."
	box.add_child(out)
	var row := HBoxContainer.new()
	box.add_child(row)
	_button(row, "Run", func() -> void:
		out.text = "Running..."
		await get_tree().process_frame
		await get_tree().process_frame
		var suite := DeterminismSuite.new()
		suite.run_all(false)
		out.text = "\n".join(suite.report)
		save_test_report(suite.report)
		print(out.text))
	_button(row, "Back", show_main_menu)


func save_test_report(lines: PackedStringArray) -> void:
	var f := FileAccess.open(TEST_REPORT_PATH, FileAccess.WRITE)
	if f:
		f.store_string("\n".join(lines) + "\n")
