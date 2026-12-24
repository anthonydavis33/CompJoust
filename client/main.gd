extends Node
## App entry: menus and screen switching. UI is built in code to keep scenes trivial.

const AUTOTEST_TRIGGER := "user://autotest"
const TEST_REPORT_PATH := "user://determinism_report.txt"

var tunables: SimTunables
var bot_level := BotInputSource.MEDIUM  ## chosen on the bot picker; remembered in BOT_CFG_PATH

var _screen: Node = null
var _ui: CanvasLayer
var net: NetClient  ## one connection for the app, kept across screens
var finder: ServerFinder  ## LAN beacon / built-in server lookup for Play Online
## server "" = find one automatically; otherwise "host" or "host:port" typed in Settings.
var account: AccountClient  ## automatic account; only exists when an account server is set
var pages: AccountPages  ## its screens; null without an account
var guilds: GuildPages  ## the Guild tab; null without an account
var _tourney := -1  ## the weapon, while looking for a Grand Tourney match
var _event := false  ## while looking for an Event match
var _friendly := {}  ## the friendly match we're joining: {room, name, asked: we challenged them}; {} = Quick Match
var _refused_name := ""  ## see AccountClient.name_refused
var _join_no := 0  ## counts attempts to join, so a cancelled one stops
var _net_rematches := 0  ## dev: --rematches=N
var _net_matches := 0
var net_cfg := {"server": "", "delay": 2, "latency": 0, "jitter": 0, "loss": 0}
var _net_bot := false  ## dev: a bot plays our side online
var _net_auto := false  ## dev: quit after the match (tools/net_test)

const NET_CFG_PATH := "user://net.cfg"
const BOT_CFG_PATH := "user://bot.cfg"
const BOT_BLURBS := [
	"Slow to react, taps gently, makes mistakes.",
	"A fair fight: reacts, climbs, takes openings.",
	"Quick, precise, punishes every opening.",
]


func _ready() -> void:
	get_tree().root.theme = UiStyle.theme()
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
	# Dedicated server: godot --headless --path . -- --server [--port=7777] [--short]
	if OS.get_cmdline_user_args().has("--server"):
		_start_server()
		return
	net = NetClient.new()
	add_child(net)
	net.match_started.connect(_on_match_started)
	finder = ServerFinder.new()
	add_child(finder)
	_load_net_cfg()
	_start_account()
	# Dev: auto-join a server (or --online=auto to find one), e.g. -- --online=127.0.0.1 --bot --netsim=50,10,5 --delay=2
	# (tools/net_test runs two of these against a local server and compares the hashes).
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--online="):
			_auto_online(arg.get_slice("=", 1))
			return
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
	var cf := ConfigFile.new()
	if cf.load(BOT_CFG_PATH) == OK:
		bot_level = clampi(int(cf.get_value("bot", "level", bot_level)), 0, BotInputSource.NAMES.size() - 1)
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--botlevel="):  # dev: 0 easy, 1 medium, 2 hard, 3 aggressive
			bot_level = int(arg.get_slice("=", 1))
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--autostart="):
			start_game(arg.get_slice("=", 1))
			if OS.get_cmdline_user_args().has("--overlay"):
				(_screen as Game).overlay.visible = true
			return
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--playreplay="):  # dev: watch a replay file (e.g. tools/make_grab_replay.gd)
			var rp := Replay.load_file(arg.get_slice("=", 1))
			if rp != null:
				start_game("replay", rp)
				return
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--floorpreview="):  # dev: review a background's death floor and hand
			Cosmetics.ensure_loaded()
			Cosmetics.arena["background"] = arg.get_slice("=", 1)
			_clear()
			var fp := FloorPreview.new()
			add_child(fp)
			_screen = fp
			return
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--page=") and pages != null:  # dev: open an account screen (screenshots)
			match arg.get_slice("=", 1):
				"welcome": pages.show_names()
				"names": pages.show_names("Taken Name")
				"stats": pages.show_stats()
				"mail": pages.show_mail()
				"online": show_online()
				"message": pages.show_message({"id": "", "title": "A warning about your name", "text": "This is a warning.", "sent": 0, "read": true})
				"code": pages.show_code()
				"remind": pages.show_code(true)
				"enter": pages.show_enter_code()
				"delete": pages.show_delete()
				"sure": pages.show_delete(true)
			return
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--home="):  # dev: open the home screen on a tab (screenshots)
			show_home(arg.get_slice("=", 1))
			return
	if OS.get_cmdline_user_args().has("--cosmetics"):
		show_cosmetics()
		return
	if OS.get_cmdline_user_args().has("--profile"):
		show_profile()
		return
	if OS.get_cmdline_user_args().has("--tutorial"):  # dev
		start_game("tutorial")
		return
	if account != null and account.needs_name():
		pages.show_names()
		return
	if not Profile.has_name():
		show_profile(true)  # first launch: pick a name before anything else
		return
	if not TutorialView.is_done():
		start_game("tutorial")  # once, for everyone (testers who already had a name too)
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
	_join_no += 1
	if _screen != null:
		_screen.queue_free()
		_screen = null


func _make_screen(title: String) -> VBoxContainer:
	_clear()
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.theme = UiStyle.theme()
	_ui.add_child(root)
	_screen = root
	Sfx.music("menu")
	var bg := ColorRect.new()
	bg.color = UiStyle.NAVY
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
	if account != null and account.needs_name():  # refused while a match was on
		pages.show_names(_refused_name)
		return
	show_home("home")


## The home screen (client/ui/home_screen.gd) on tab `t`: home, profile, replays or settings.
func show_home(t := "home") -> void:
	if _screen is HomeScreen:
		(_screen as HomeScreen).select_tab(t)
		return
	_clear()
	var home := HomeScreen.new()
	home.tunables = tunables
	home.bot_level = bot_level
	home.tab = t
	if account != null:
		home.unread = account.unread()
		home.guild = int(account.guild_news())
		home.call_answered.connect(_answer_call)
		account.look_for_mail()
		home.mail_pressed.connect(pages.show_mail)
	home.tab_selected.connect(_on_tab)
	home.play_pressed.connect(func(m: String) -> void:
		if m == "online":
			show_online()
		elif m == "event":
			show_online("", true, {}, -1, true)
		elif m == "bot":
			_pick_bot("bot", home.bot_level))
	home.events_pressed.connect(show_events)
	_ui.add_child(home)
	_screen = home
	if account != null:
		home.show_call(account.guild.get("call"))
	Sfx.music("menu")


func _on_tab(t: String) -> void:
	match t:
		"guild":
			var home := _screen as HomeScreen if _screen is HomeScreen else _ui.get_child(_ui.get_child_count() - 1) as HomeScreen
			guilds.show_tab(home.content)
		"profile":
			_profile_page(_page(""), false)
		"replays":
			_replays_page(_page(""))
		"settings":
			_settings_page(_page(""))


## A scrolling, centred column inside the home screen's tab area.
func _page(title: String) -> VBoxContainer:
	var home := _screen as HomeScreen
	if home == null:  # the signal fires from HomeScreen._ready, before _screen is set
		home = _ui.get_child(_ui.get_child_count() - 1) as HomeScreen
	var scroll := ScrollContainer.new()
	scroll.size = home.content.size
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	home.content.add_child(scroll)
	var center := CenterContainer.new()
	center.custom_minimum_size = home.content.size
	scroll.add_child(center)
	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(300, 0)
	center.add_child(box)
	if title != "":
		var lbl := Label.new()
		lbl.text = title
		lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		lbl.add_theme_font_size_override("font_size", 18)
		box.add_child(lbl)
	return box


func _section(box: Control, text: String) -> void:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 12)
	l.add_theme_color_override("font_color", UiStyle.GOLD)
	box.add_child(l)


## Settings tab: audio and vibration, online options, controls, and the developer tools that used to be on the menu.
func _settings_page(box: VBoxContainer) -> void:
	box.custom_minimum_size = Vector2(460, 0)
	box.add_theme_constant_override("separation", 4)
	_section(box, "AUDIO & FEEL")
	var agrid := GridContainer.new()
	agrid.columns = 2
	box.add_child(agrid)
	for pair in [["music", "Music volume", Sfx.music_volume], ["sfx", "Sound effects volume", Sfx.sfx_volume]]:
		var sl := HSlider.new()
		sl.min_value = 0.0
		sl.max_value = 1.0
		sl.step = 0.05
		sl.value = pair[2]
		sl.custom_minimum_size = Vector2(220, 24)
		var key: String = pair[0]
		sl.value_changed.connect(func(v: float) -> void: Sfx.set_setting(key, v))
		if key == "sfx":
			sl.drag_ended.connect(func(_c: bool) -> void: Sfx.play("hit"))
		_grid_row(agrid, pair[1], sl)
	var hap := CheckButton.new()
	hap.text = "On" if Sfx.haptics else "Off"
	hap.button_pressed = Sfx.haptics
	hap.toggled.connect(func(on: bool) -> void:
		hap.text = "On" if on else "Off"
		Sfx.set_setting("haptics", on)
		Sfx.buzz(40))
	_grid_row(agrid, "Vibration (phones)", hap)
	var phr := CheckButton.new()
	phr.text = "On" if PhraseView.enabled() else "Off"
	phr.button_pressed = PhraseView.enabled()
	phr.toggled.connect(func(on: bool) -> void:
		phr.text = "On" if on else "Off"
		PhraseView.set_enabled(on))
	_grid_row(agrid, "Phrases and emotes", phr)
	if account != null:
		_section(box, "ACCOUNT")
		var acc := HBoxContainer.new()
		box.add_child(acc)
		_button(acc, "Move to a new phone", pages.show_code)
		_button(acc, "Use a recovery code", pages.show_enter_code)
		_button(acc, "Delete account", pages.show_delete)
		var chat := CheckButton.new()
		chat.text = "Hidden" if AccountClient.chat_hidden() else "Shown"
		chat.button_pressed = not AccountClient.chat_hidden()
		chat.toggled.connect(func(on: bool) -> void:
			chat.text = "Shown" if on else "Hidden"
			AccountClient.set_chat_hidden(not on))
		var ggrid := GridContainer.new()
		ggrid.columns = 2
		box.add_child(ggrid)
		_grid_row(ggrid, "Guild chat", chat)
		_button(acc, "Blocked players", guilds.show_blocks)
	_section(box, "ONLINE")
	var grid := GridContainer.new()
	grid.columns = 2
	box.add_child(grid)
	var host := LineEdit.new()
	host.text = str(net_cfg["server"])
	host.placeholder_text = "automatic"
	host.custom_minimum_size = Vector2(220, 0)
	_grid_row(grid, "Server (blank = automatic)", host)
	var delay := _choice([0, 1, 2, 3, 4], int(net_cfg["delay"]), "%d ticks")
	_grid_row(grid, "Input delay", delay)
	var lat := _choice([0, 25, 50, 100, 150, 250], int(net_cfg["latency"]), "+%d ms")
	_grid_row(grid, "Sim latency (each way)", lat)
	var jit := _choice([0, 5, 15, 30, 60], int(net_cfg["jitter"]), "±%d ms")
	_grid_row(grid, "Sim jitter", jit)
	var loss := _choice([0, 1, 3, 5, 10, 20], int(net_cfg["loss"]), "%d%% loss")
	_grid_row(grid, "Sim packet loss", loss)
	var save := func(_x = null) -> void:
		net_cfg["server"] = host.text.strip_edges()
		net_cfg["delay"] = [0, 1, 2, 3, 4][delay.selected]
		net_cfg["latency"] = [0, 25, 50, 100, 150, 250][lat.selected]
		net_cfg["jitter"] = [0, 5, 15, 30, 60][jit.selected]
		net_cfg["loss"] = [0, 1, 3, 5, 10, 20][loss.selected]
		_save_net_cfg()
	host.text_changed.connect(save)
	for ob in [delay, lat, jit, loss]:
		(ob as OptionButton).item_selected.connect(save)
	_section(box, "CONTROLS")
	_button(box, "Play the tutorial", func() -> void: start_game("tutorial"))
	var help := Label.new()
	help.add_theme_font_size_override("font_size", 10)
	help.text = ("Touch: tap left/right half = flap, swipe = dash\n"
		+ "P1: A/D flap, L-Shift+A/D or Q/E dash   P2: arrows, R-Shift+arrows dash\n"
		+ "F1 overlay  F2 tunables  F3 pause  F4 step  F5 restart  Esc menu")
	box.add_child(help)
	_section(box, "DEVELOPER")
	var row1 := HBoxContainer.new()
	box.add_child(row1)
	_button(row1, "Local 2P (keyboard)", func() -> void: start_game("local2p"))
	_button(row1, "Watch Bot vs Bot", func() -> void: show_bot_select("botbot"))
	_button(row1, "Aggressive bot", func() -> void: _pick_bot("bot", BotInputSource.AGGRESSIVE))
	var row2 := HBoxContainer.new()
	box.add_child(row2)
	_button(row2, "Determinism tests", show_tests)
	_button(row2, "Player 2 look (local 2P)", show_cosmetics)
	if ResourceLoader.exists(DebugMenu.TUNABLES_PATH):
		var note := Label.new()
		note.add_theme_font_size_override("font_size", 9)
		note.text = "Using saved tunables (user://tunables.tres)"
		box.add_child(note)


## Pick the bot's difficulty before a vs-Bot (or bot-vs-bot) game. The last pick is remembered.
func show_bot_select(mode: String) -> void:
	var box := _make_screen("Choose your opponent" if mode == "bot" else "Bot vs Bot: difficulty")
	for lv in [BotInputSource.EASY, BotInputSource.MEDIUM, BotInputSource.HARD]:
		var b := _button(box, "%s%s" % [BotInputSource.NAMES[lv], "   (last pick)" if lv == bot_level else ""],
			func() -> void: _pick_bot(mode, lv))
		b.custom_minimum_size = Vector2(0, 40)
		var d := Label.new()
		d.text = BOT_BLURBS[lv]
		d.add_theme_font_size_override("font_size", 9)
		d.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		box.add_child(d)
	var test := _button(box, "Aggressive (test bot: relentless, not human-like)",
		func() -> void: _pick_bot(mode, BotInputSource.AGGRESSIVE))
	test.add_theme_font_size_override("font_size", 9)
	test.custom_minimum_size = Vector2(0, 22)
	_button(box, "Back", func() -> void: show_home("settings"))


func _pick_bot(mode: String, lv: int) -> void:
	bot_level = lv
	var cf := ConfigFile.new()
	cf.set_value("bot", "level", lv)
	cf.save(BOT_CFG_PATH)
	start_game(mode)


func start_game(mode: String, playback: Replay = null, event := "") -> void:
	_clear()
	var g := Game.new()
	g.event = event
	g.setup(mode, tunables, playback, bot_level)
	g.exit_requested.connect(show_main_menu)
	add_child(g)
	_screen = g
	Sfx.music("battle")


## What the Event is, what comes next, and a bot to try each one against.
func show_events() -> void:
	if _screen is HomeScreen:
		bot_level = (_screen as HomeScreen).bot_level
	var box := _make_screen("The Event")
	box.custom_minimum_size = Vector2(560, 0)
	box.add_theme_constant_override("separation", 6)
	_note(box, "One match type whose rules change every %d days." % Events.DAYS, 11)
	var now := Events.now()
	var id: String = now[0]
	for i in Events.ORDER.size():
		var e := id
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		box.add_child(row)
		var name_col := VBoxContainer.new()
		name_col.add_theme_constant_override("separation", 0)
		name_col.custom_minimum_size = Vector2(440, 0)
		row.add_child(name_col)
		var wait: int = now[1] + (i - 1) * Events.DAYS * 86400
		var l := Label.new()
		l.text = "%s   %s" % [Events.title(e), "on now, for %s" % _span(now[1]) if i == 0 else "in %s" % _span(wait)]
		l.add_theme_font_size_override("font_size", 14)
		l.add_theme_color_override("font_color", UiStyle.GOLD if i == 0 else UiStyle.TEXT)
		name_col.add_child(l)
		var d := Label.new()
		d.text = Events.TEXT[e][2]
		d.add_theme_font_size_override("font_size", 11)
		d.add_theme_color_override("font_color", UiStyle.MUTED)
		name_col.add_child(d)
		var b := _button(row, "Practice", func() -> void: start_game("bot", null, e))
		b.custom_minimum_size = Vector2(100, 34)
		id = Events.next(id)
	_note(box, "Practice is against a bot (%s). Change its level under VS BOTS." % BotInputSource.NAMES[bot_level], 10)
	var foot := HBoxContainer.new()
	foot.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_child(foot)
	var play := _button(foot, "Play %s online" % Events.title(now[0]), func() -> void: show_online("", true, {}, -1, true))
	play.custom_minimum_size = Vector2(220, 34)
	_button(foot, "Back", show_main_menu).custom_minimum_size = Vector2(100, 34)


func _note(box: Control, text: String, font_size: int) -> void:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", UiStyle.MUTED)
	box.add_child(l)


static func _span(sec: int) -> String:
	if sec >= 86400:
		return "%d d %d h" % [sec / 86400, sec % 86400 / 3600]
	return "%d h %d min" % [sec / 3600, sec % 3600 / 60]


# ---------------------------------------------------------------- online

## `friendly`: see _friendly. Answered with Play, or asked from the guild's member list.
## `tourney`: the weapon for a Grand Tourney match, or -1. `event`: join the Event's queue.
func show_online(status := "", auto_search := true, friendly := {}, tourney := -1, event := false) -> void:
	_event = event
	_friendly = friendly
	_tourney = tourney
	if net != null:
		net.leave()
	finder.stop()
	var box := _make_screen("Grand Tourney" if tourney >= 0 else "Event: " + Events.title(Events.now()[0]) if event else "Quick Match" if friendly.is_empty() else "Friendly match")
	box.custom_minimum_size = Vector2(420, 0)
	var status_lbl := Label.new()
	status_lbl.text = status
	status_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_lbl.custom_minimum_size = Vector2(400, 40)
	status_lbl.add_theme_font_size_override("font_size", 14)
	box.add_child(status_lbl)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_child(row)
	var again := _button(row, "Find a match", func() -> void: pass)
	again.custom_minimum_size = Vector2(150, 30)
	var back := _button(row, "Cancel", func() -> void:
		if not friendly.is_empty():
			account.ask("friendly_end", {"room": friendly["room"]})
		finder.stop()
		net.leave()
		if _tourney >= 0:
			guilds.show_tourney()
		else:
			show_main_menu())
	back.custom_minimum_size = Vector2(90, 30)
	if not friendly.is_empty():
		again.visible = false
	if tourney >= 0 or event:
		var hint := Label.new()
		hint.text = "Rivals from your group come first. If nobody is free within 30 seconds, you play a bot for half the points." if tourney >= 0 \
			else Events.TEXT[Events.now()[0]][2] + " If nobody is free within 30 seconds, you play a bot, which doesn't count as a win."
		hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		hint.custom_minimum_size = Vector2(400, 0)
		hint.add_theme_font_size_override("font_size", 11)
		hint.add_theme_color_override("font_color", UiStyle.MUTED)
		box.add_child(hint)
	# While queued: "Searching for an opponent ... 0:12", ticking.
	var since := [0]
	var tick := Timer.new()
	tick.wait_time = 0.5
	tick.autostart = true
	box.add_child(tick)
	tick.timeout.connect(func() -> void:
		if since[0] > 0:
			var s: int = (Time.get_ticks_msec() - int(since[0])) / 1000
			var dots := ".".repeat(1 + (Time.get_ticks_msec() / 500) % 3)
			status_lbl.text = "%s %s  %d:%02d" % ["Searching for an opponent" if friendly.is_empty() else "Waiting for %s" % friendly["name"], dots, s / 60, s % 60])
	if friendly.get("asked", false):
		_wait_for_answer(box, friendly, func(t: String) -> void:
			since[0] = 0
			finder.stop()
			net.leave()
			status_lbl.text = t
			back.text = "Back")
	var on_waiting := func() -> void: since[0] = Time.get_ticks_msec()
	var search := func() -> void:
		net.leave()
		again.disabled = true
		var fixed := str(net_cfg["server"])
		for a in AccountClient.dev_args():
			if a.begins_with("--matchserver="):  # dev: this run only
				fixed = a.substr("--matchserver=".length())
		if fixed != "":
			var hp := _split_host(fixed)
			_join(hp[0], hp[1])
		else:
			status_lbl.text = "Looking for a server ..."
			finder.start()
	again.pressed.connect(search)
	var on_found := func(h: String, port: int, where: String) -> void:
		status_lbl.text = "Found a server on this Wi-Fi" if where == "lan" else "Connecting ..."
		_join(h, port)
	var on_failed := func(why: String) -> void:
		status_lbl.text = why
		again.disabled = false
	var on_status := func(t: String) -> void:
		if since[0] == 0:
			status_lbl.text = t
	var on_lost := func(why: String) -> void:
		since[0] = 0
		status_lbl.text = "Not connected: " + why
		again.disabled = false
	finder.found.connect(on_found)
	finder.failed.connect(on_failed)
	net.status_changed.connect(on_status)
	net.connection_lost.connect(on_lost)
	net.waiting.connect(on_waiting)
	box.tree_exiting.connect(func() -> void:
		net.waiting.disconnect(on_waiting)
		finder.found.disconnect(on_found)
		finder.failed.disconnect(on_failed)
		net.status_changed.disconnect(on_status)
		net.connection_lost.disconnect(on_lost))
	if auto_search:
		search.call()
	elif status == "":
		status_lbl.text = "Tap Find a match to play again."


## Ask every 2 s whether the player we challenged said no.
func _wait_for_answer(box: Control, friendly: Dictionary, no: Callable) -> void:
	while true:
		await get_tree().create_timer(2.0).timeout
		if not is_instance_valid(box) or not box.is_inside_tree():
			return
		var r := await account.ask("friendly_get", {"room": friendly["room"]})
		if not is_instance_valid(box) or not box.is_inside_tree():
			return
		if r["ok"] and r["data"]["state"] == "no":
			no.call("%s can't play right now." % friendly["name"])
			return


func _answer_call(call: Dictionary, yes: bool) -> void:
	account.guild["call"] = null
	if yes:
		show_online("", true, {"room": call["room"], "name": str(call["name"]) if str(call["name"]) != "" else "your opponent", "asked": false})
		return
	(_screen as HomeScreen).show_call(null)
	account.ask("friendly_end", {"room": call["room"]})


func _grid_row(grid: GridContainer, label: String, ctl: Control) -> void:
	var l := Label.new()
	l.text = label
	l.add_theme_font_size_override("font_size", 11)
	grid.add_child(l)
	grid.add_child(ctl)


func _choice(values: Array, current: int, fmt: String) -> OptionButton:
	var ob := OptionButton.new()
	for v in values:
		ob.add_item(fmt % v)
	ob.selected = maxi(0, values.find(current))
	return ob


static func _split_host(text: String) -> Array:
	if text.count(":") == 1:
		return [text.get_slice(":", 0), int(text.get_slice(":", 1))]
	return [text if text != "" else "127.0.0.1", NetProtocol.DEFAULT_PORT]


func _join(host: String, port: int) -> void:
	net.set_conditions(int(net_cfg["latency"]), int(net_cfg["jitter"]), float(net_cfg["loss"]))
	Cosmetics.ensure_loaded()
	if account != null:
		net.status_changed.emit("Signing in ...")
		_join_no += 1
		var n := _join_no
		var ticket := await account.match_ticket(str(_friendly.get("room", "")), _tourney, _event)
		if n != _join_no:
			return  # cancelled, or started again, while we were asking
		if ticket == "" and account.stopped != "":
			pages.show_stopped()
			return
		if ticket == "" and account.over:
			net.connection_lost.emit("that challenge is over" if _tourney < 0 else "you can't play that match any more")
			return
		if ticket == "":
			net.connection_lost.emit("can't reach the account server")
			return
		net.join(host, port, {"protocol": NetProtocol.PROTOCOL, "sim_version": SimConst.SIM_VERSION, "ticket": ticket})
		return
	net.join(host, port, {
		"protocol": NetProtocol.PROTOCOL, "sim_version": SimConst.SIM_VERSION,
		"name": Profile.player_name, "loadout": Cosmetics.resolved_loadout(0),
		"arena": Cosmetics.arena.duplicate(), "kit": Kit.mine(), "event": _event,
	})


func _on_match_started(info: Dictionary) -> void:
	_clear()
	var g := Game.new()
	g.setup_online(net, info, int(net_cfg["delay"]), _net_bot)
	g.pages = pages
	g.auto_quit = _net_auto
	_net_matches += 1
	g.auto_rematch = _net_auto and _net_matches <= _net_rematches
	g.exit_requested.connect(func() -> void:
		if info.get("tourney", false):
			guilds.show_tourney()
		elif account != null and account.should_remind():
			pages.show_code(true)
		else:
			show_main_menu())
	g.search_requested.connect(func() -> void: show_online("", true, {}, -1, g.event_id() != ""))
	add_child(g)
	_screen = g
	Sfx.music("battle")
	if OS.get_cmdline_user_args().has("--overlay"):
		g.overlay.visible = true


func _auto_online(target: String) -> void:
	var hp := _split_host(target)
	_net_bot = OS.get_cmdline_user_args().has("--bot")
	_net_auto = true
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--delay="):
			net_cfg["delay"] = int(arg.get_slice("=", 1))
		elif arg.begins_with("--rematches="):  # dev: ask for N rematches before quitting
			_net_rematches = int(arg.get_slice("=", 1))
		elif arg == "--joinevent":  # dev: the Event's queue
			_event = true
		elif arg.begins_with("--name="):  # this run only; not saved
			Profile.ensure_loaded()
			Profile.player_name = Profile.sanitize(arg.get_slice("=", 1))
		elif arg.begins_with("--netsim="):
			var parts := arg.get_slice("=", 1).split(",")
			net_cfg["latency"] = int(parts[0])
			net_cfg["jitter"] = int(parts[1]) if parts.size() > 1 else 0
			net_cfg["loss"] = int(parts[2]) if parts.size() > 2 else 0
	net.connection_lost.connect(func(why: String) -> void:
		print("NETRESULT error=", why)
		get_tree().quit(2))
	net.status_changed.connect(func(t: String) -> void: print("NET ", t))
	if target == "auto":  # find the server like the Play Online button does
		net_cfg["server"] = ""
		show_online()
		finder.failed.connect(func(why: String) -> void:
			print("NETRESULT error=", why)
			get_tree().quit(2))
		return
	show_online("Auto-joining %s ..." % target, false, {}, -1, _event)
	_join(hp[0], hp[1])


func _start_server() -> void:
	var port := NetProtocol.DEFAULT_PORT
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--port="):
			port = int(arg.get_slice("=", 1))
	var srv := MatchServer.new()
	add_child(srv)
	if not srv.start(port, tunables):
		get_tree().quit(1)


## Dev for now: --account=URL --accountkey=KEY (`python tools/backend.py play` passes them).
func _start_account() -> void:
	var c := AccountClient.config()
	if c.is_empty():
		return
	account = AccountClient.new()
	account.url = c["url"]
	account.server_key = c["key"]
	account.can_apply = func() -> bool: return not (_screen is Game)
	var redraw := func(tabs: Array) -> void:
		if _screen is HomeScreen:
			var t := (_screen as HomeScreen).tab
			if t in tabs:
				_clear()
				show_home(t)
			else:
				(_screen as HomeScreen).show_name()
	account.setup_applied.connect(redraw.bind(["home", "profile"]))
	account.name_changed.connect(redraw.bind(["profile"]))
	account.mail_changed.connect(func() -> void:
		if _screen is HomeScreen:
			(_screen as HomeScreen).show_unread(account.unread()))
	account.guild_changed.connect(func() -> void:
		if _screen is HomeScreen:
			(_screen as HomeScreen).show_guild(int(account.guild_news()))
			(_screen as HomeScreen).show_call(account.guild.get("call")))
	account.name_refused.connect(func(n: String) -> void:
		_refused_name = n
		if account.needs_name() and not (_screen is Game):
			pages.show_names(n))
	add_child(account)
	pages = AccountPages.new()
	pages.main = self
	pages.account = account
	add_child(pages)
	guilds = GuildPages.new()
	guilds.main = self
	guilds.pages = pages
	guilds.account = account
	add_child(guilds)


func _load_net_cfg() -> void:
	var cf := ConfigFile.new()
	if cf.load(NET_CFG_PATH) == OK:
		for k in net_cfg:
			net_cfg[k] = cf.get_value("net", k, net_cfg[k])


func _save_net_cfg() -> void:
	var cf := ConfigFile.new()
	for k in net_cfg:
		cf.set_value("net", k, net_cfg[k])
	cf.save(NET_CFG_PATH)


## Your name and your rider's cosmetics (loadout P1). `first_time` = the launch prompt.
func show_profile(first_time := false) -> void:
	if first_time:
		_profile_page(_make_screen("Welcome! Pick a name"), true)
	else:
		show_home("profile")


func _profile_page(box: VBoxContainer, first_time: bool) -> void:
	box.custom_minimum_size = Vector2(420, 0)
	box.add_theme_constant_override("separation", 4)
	if account != null:
		_account_profile(box)
		return
	var row := VBoxContainer.new()
	row.add_theme_constant_override("separation", 0)
	var lbl := Label.new()
	lbl.text = "Your name"
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	row.add_child(lbl)
	var name_edit := LineEdit.new()
	name_edit.text = Profile.player_name
	name_edit.placeholder_text = "tap to type"
	name_edit.max_length = Profile.MAX_LEN
	name_edit.alignment = HORIZONTAL_ALIGNMENT_CENTER
	row.add_child(name_edit)
	var hint := Label.new()
	hint.add_theme_font_size_override("font_size", 9)
	hint.add_theme_color_override("font_color", Color(1, 0.6, 0.5))
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.text = "Enter a name"
	hint.visible = false
	row.add_child(hint)
	var save_name := func() -> bool:
		var clean := Profile.sanitize(name_edit.text)
		if clean == "":
			hint.visible = true
			return false
		Profile.save_player_name(clean)
		name_edit.text = clean
		hint.visible = false
		return true
	name_edit.text_submitted.connect(func(_t: String) -> void:
		save_name.call()
		name_edit.release_focus())
	name_edit.text_changed.connect(func(t: String) -> void:  # keep it even without Done/Back
		if Profile.sanitize(t) != "":
			Profile.save_player_name(t)
			hint.visible = false)
	name_edit.focus_exited.connect(func() -> void:
		if Profile.sanitize(name_edit.text) != "":
			save_name.call())
	var scr := CosmeticsScreen.new()
	scr.tunables = tunables
	scr.players = [0]
	scr.header = row
	scr.extra_buttons = [["Player 2 look (local 2P)", show_cosmetics]]
	scr.back_requested.connect(func() -> void:
		if save_name.call():
			if first_time and not TutorialView.is_done():
				start_game("tutorial")  # first launch: name, look, then learn to play
			else:
				show_home("home"))
	box.add_child(scr)
	if first_time:
		name_edit.grab_focus.call_deferred()


## With an account the server checks the name, and there are stats.
func _account_profile(box: VBoxContainer) -> void:
	var head := VBoxContainer.new()
	head.add_theme_constant_override("separation", 3)
	var typed := Profile.player_name.length() <= Profile.MAX_LEN  # a name we gave is longer: show it behind an empty box
	var nb := pages.name_box(head, "Save name", Profile.player_name if typed else "", func() -> void: pass, true)
	if not typed:
		(nb["edit"] as LineEdit).placeholder_text = Profile.player_name
	_button(nb["row"], "My stats", pages.show_stats)
	for b in nb["row"].get_children():
		b.custom_minimum_size = Vector2(86, 26)
		b.add_theme_font_size_override("font_size", 11)
	var scr := CosmeticsScreen.new()
	scr.tunables = tunables
	scr.players = [0]
	scr.header = head
	scr.back_requested.connect(func() -> void: show_home("home"))
	box.add_child(scr)


func show_cosmetics() -> void:
	var box := _make_screen("Cosmetics")
	box.custom_minimum_size = Vector2(600, 0)
	var scr := CosmeticsScreen.new()
	scr.tunables = tunables
	scr.back_requested.connect(func() -> void: show_home("settings"))
	box.add_child(scr)


func show_replays() -> void:
	show_home("replays")


func _replays_page(box: VBoxContainer) -> void:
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
	_button(row, "Back", func() -> void: show_home("settings"))


func save_test_report(lines: PackedStringArray) -> void:
	var f := FileAccess.open(TEST_REPORT_PATH, FileAccess.WRITE)
	if f:
		f.store_string("\n".join(lines) + "\n")
