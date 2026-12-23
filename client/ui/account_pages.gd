class_name AccountPages
extends Node
## The account's screens: name picker, stats, recovery code (show and enter), delete.
## Only exists with an account (main.gd). Built on main's plain screens; readers are about 7+, so
## short sentences and big buttons.

const KEYS := "ABCDEFGHJKMNPQRSTVWXYZ23456789"  ## what recovery codes are made of (backend/fwso.js)
const CODE_LEN := 16
const RESULTS := {"wins": ["WIN", Color(0.45, 0.95, 0.5)], "losses": ["LOSS", Color(1.0, 0.5, 0.45)],
	"draws": ["DRAW", Color(0.85, 0.85, 0.95)], "abandoned": ["NO RESULT", UiStyle.MUTED]}

var main: Node  ## client/main.gd
var account: AccountClient


# ---------------------------------------------------------------- pieces

func _page(title: String, width := 460) -> VBoxContainer:
	var box: VBoxContainer = main._make_screen(title)
	box.custom_minimum_size = Vector2(width, 0)
	box.add_theme_constant_override("separation", 6)
	return box


func _text(box: Control, t: String, size := 12, col := UiStyle.TEXT) -> Label:
	var l := Label.new()
	l.text = t
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size = Vector2(box.custom_minimum_size.x, 0)
	box.add_child(l)
	return l


func _row(box: Control) -> HBoxContainer:
	var r := HBoxContainer.new()
	r.alignment = BoxContainer.ALIGNMENT_CENTER
	r.add_theme_constant_override("separation", 8)
	box.add_child(r)
	return r


func _button(parent: Control, t: String, cb: Callable, width := 0) -> Button:
	var b: Button = main._button(parent, t, cb)
	b.custom_minimum_size = Vector2(width, 32)
	return b


func _red(b: Button) -> void:
	b.add_theme_stylebox_override("normal", UiStyle.box(Color(0.45, 0.10, 0.12), Color(0.95, 0.40, 0.38)))
	b.add_theme_stylebox_override("hover", UiStyle.box(Color(0.55, 0.14, 0.16), Color(1.0, 0.55, 0.5)))


func _settings() -> void:
	main.show_home("settings")


# ---------------------------------------------------------------- name

## Pick two words. `welcome` = nobody plays on this phone yet: no way back, but a recovery code works.
func show_names(welcome := false) -> void:
	account.paused = welcome
	var box := _page("Welcome! Pick your name" if welcome else "Change your name", 480)
	var now := PlayerNames.words(Profile.player_name)
	var pick: Array = Array(PlayerNames.random() if now.is_empty() else now)
	var big := _text(box, "", 28, UiStyle.GOLD)
	var cols := _row(box)
	var lists: Array[ScrollContainer] = []
	var chips: Array = [{}, {}]
	var refresh := func(scroll: bool) -> void:
		big.text = " ".join(pick)
		for i in 2:
			for w in chips[i]:
				UiStyle.chip(chips[i][w], w == pick[i])
			if scroll:
				lists[i].scroll_vertical = int(chips[i][pick[i]].position.y) - 70
	for i in 2:
		var list := ScrollContainer.new()
		list.custom_minimum_size = Vector2(170, 176)
		list.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		cols.add_child(list)
		lists.append(list)
		var col := VBoxContainer.new()
		col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		col.add_theme_constant_override("separation", 3)
		list.add_child(col)
		for w in (PlayerNames.first() if i == 0 else PlayerNames.second()):
			var b := _button(col, w, func() -> void:
				pick[i] = w
				Sfx.play("click")
				refresh.call(false))
			b.custom_minimum_size = Vector2(0, 30)
			b.focus_mode = Control.FOCUS_NONE
			b.mouse_filter = Control.MOUSE_FILTER_PASS  # so a drag that starts on a word scrolls
			chips[i][w] = b
	var side := VBoxContainer.new()
	side.alignment = BoxContainer.ALIGNMENT_CENTER
	side.add_theme_constant_override("separation", 10)
	cols.add_child(side)
	_button(side, "Surprise me", func() -> void:
		var r := PlayerNames.random()
		pick[0] = r[0]
		pick[1] = r[1]
		Sfx.play("click")
		refresh.call(true), 120)
	var ok := _button(side, "That's me!", func() -> void:
		account.choose_name(pick[0], pick[1])
		if welcome and not TutorialView.is_done():
			main.start_game("tutorial")
		else:
			main.show_home("home" if welcome else "profile"), 120)
	UiStyle.hero_button(ok)
	ok.add_theme_font_size_override("font_size", 17)
	ok.custom_minimum_size = Vector2(120, 48)
	_text(box, "You get a number too, so your name is only yours.", 11, UiStyle.MUTED)
	if welcome:
		_button(_row(box), "I have a recovery code", func() -> void: show_enter_code(true), 200)
	else:
		_button(_row(box), "Back", func() -> void: main.show_home("profile"), 100)
	await get_tree().process_frame  # the lists need their size before they can scroll
	await get_tree().process_frame
	if is_instance_valid(big):
		refresh.call(true)


# ---------------------------------------------------------------- stats

func show_stats() -> void:
	var box := _page("%s: online matches" % Profile.player_name, 580)
	var body := VBoxContainer.new()
	body.custom_minimum_size = Vector2(580, 236)
	box.add_child(body)
	var note := _text(body, "Loading ...")
	_button(_row(box), "Back", func() -> void: main.show_home("profile"), 100)
	var s := await account.stats()
	if not is_instance_valid(body):
		return
	if s.is_empty():
		note.text = "Can't reach the server. Try again later."
		return
	note.queue_free()
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 20)
	body.add_child(cols)
	cols.add_child(_totals(s["totals"]))
	cols.add_child(_recent(s["recent"]))


func _totals(t: Dictionary) -> Control:
	var col := VBoxContainer.new()
	col.custom_minimum_size = Vector2(190, 0)
	main._section(col, "ALL MATCHES")
	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 10)
	col.add_child(grid)
	for h in ["", "Won", "Lost", "Drew"]:
		_cell(grid, h, UiStyle.MUTED)
	_score_row(grid, "Total", t["all"])
	for w in SimStep.WEAPONS_OFFERED:
		if t["weapons"].has(str(w)):
			_score_row(grid, Kit.WEAPONS[w][0].capitalize(), t["weapons"][str(w)])
	var won := int(t["all"]["wins"])
	var decided := won + int(t["all"]["losses"])
	if decided > 0:
		var pct := Label.new()
		pct.text = "You win %d%%" % roundi(100.0 * won / decided)
		pct.add_theme_font_size_override("font_size", 12)
		col.add_child(pct)
	return col


func _score_row(grid: GridContainer, title: String, s: Dictionary) -> void:
	_cell(grid, title, UiStyle.TEXT)
	for k in ["wins", "losses", "draws"]:
		_cell(grid, str(int(s[k])), RESULTS[k][1])


func _cell(parent: Control, t: String, col: Color, size := 12, width := 0) -> Label:
	var l := Label.new()
	l.text = t
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	l.custom_minimum_size = Vector2(width, 0)
	parent.add_child(l)
	return l


func _recent(list: Array) -> Control:
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	main._section(col, "LAST %d" % list.size() if list.size() > 1 else "RECENT")
	if list.is_empty():
		_cell(col, "No online matches yet. Go and joust!", UiStyle.MUTED)
		return col
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(370, 210)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	col.add_child(scroll)
	var rows := VBoxContainer.new()
	rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(rows)
	for m in list:
		var row := HBoxContainer.new()
		rows.add_child(row)
		var res: Array = RESULTS.get(m["result"], RESULTS["abandoned"])
		_cell(row, res[0], res[1], 11, 66)
		var who := str(m["opponent"])
		if who == "":
			who = "Deleted player" if m["deleted"] else "Unnamed player"
		_cell(row, who, UiStyle.TEXT if not m["deleted"] else UiStyle.MUTED, 11, 146).clip_text = true
		_cell(row, "%s v %s" % [_weapon(m["weapon"]), _weapon(m["opponent_weapon"])], UiStyle.MUTED, 10, 98)
		_cell(row, ago(int(Time.get_unix_time_from_system()) - int(m["ended"])), UiStyle.MUTED, 10)
	return col


static func _weapon(w: float) -> String:
	return Kit.WEAPONS[clampi(int(w), 0, Kit.WEAPONS.size() - 1)][0].capitalize()


static func ago(sec: int) -> String:
	if sec < 60:
		return "now"
	if sec < 3600:
		return "%d min" % (sec / 60)
	if sec < 86400:
		return "%d h" % (sec / 3600)
	return "%d d" % (sec / 86400)


# ---------------------------------------------------------------- recovery code

## `reminder` = shown by itself after some matches (AccountClient.should_remind).
func show_code(reminder := false) -> void:
	var box := _page("Don't lose your player!" if reminder else "Move to a new phone")
	_text(box, "A recovery code brings %s back on another phone, or if this one breaks." % Profile.player_name)
	var big := _text(box, "Loading ...", 14)
	var note := _text(box, "", 12, UiStyle.MUTED)
	var row := _row(box)
	var make := _button(row, "Make a code", func() -> void: pass, 170)
	make.disabled = true
	_button(row, "Later" if reminder else "Back", main.show_main_menu if reminder else _settings, 100)
	var show_it := func(code: String) -> void:
		big.text = code
		big.add_theme_font_size_override("font_size", 30)
		big.add_theme_color_override("font_color", UiStyle.GOLD)
		note.text = "Write it down and keep it safe. Don't share it: anyone who has it can play as you.\n" \
			+ "To use it, tap \"I have a recovery code\" on the new phone."
		make.text = "Make a new code"
		make.disabled = false
	var asked := [false]
	make.pressed.connect(func() -> void:
		if make.text != "Make a code" and not asked[0]:  # it cancels one they may have written down
			asked[0] = true
			make.text = "Yes, make a new one"
			note.text = "The old code will stop working. Are you sure?"
			make.disabled = true  # so a double tap doesn't say yes
			await get_tree().create_timer(1.0).timeout
			if is_instance_valid(make):
				make.disabled = false
			return
		asked[0] = false
		make.disabled = true
		var code := await account.create_recovery_code()
		if not is_instance_valid(big):
			return
		if code != "":
			show_it.call(code)
		else:
			note.text = "Can't reach the server. Try again."
			make.disabled = false)
	var st := await account.code_state()
	if not is_instance_valid(big):
		return
	make.disabled = st == "offline"
	match st:
		"known":
			show_it.call(account.saved_code())
		"none":
			big.text = "You don't have a code yet."
		"other":
			big.text = "You already have a code, made on another phone."
			note.text = "If you lost it, make a new one."
			make.text = "Make a new code"
		_:
			big.text = "Can't reach the server. Try again later."


## Type a code on our own keys: the phone's keyboard would cover the screen.
func show_enter_code(welcome := false) -> void:
	var box := _page("Type your recovery code", 480)
	var typed := [""]
	var big := _text(box, "", 26, UiStyle.GOLD)
	var note := _text(box, "", 12)
	if not welcome:
		note.text = "%s will be left behind on this phone. To keep that player, make a code for it first." % Profile.player_name
	var go: Array[Button] = []  # (a lambda keeps its own copy of a plain variable)
	var refresh := func() -> void:
		var parts: Array[String] = []
		for g in 4:
			parts.append((typed[0] as String).substr(g * 4, 4).rpad(4, "_"))
		big.text = " - ".join(parts)
		go[0].disabled = typed[0].length() < CODE_LEN
	var grid := GridContainer.new()
	grid.columns = 10
	grid.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	box.add_child(grid)
	for c in KEYS:
		var b := _button(grid, c, func() -> void:
			if typed[0].length() < CODE_LEN:
				typed[0] += c
				refresh.call(), 42)
		b.custom_minimum_size.y = 36
		b.focus_mode = Control.FOCUS_NONE
	var row := _row(box)
	_button(row, "Rub out", func() -> void:
		typed[0] = typed[0].left(-1)
		refresh.call(), 90)
	var ok := _button(row, "Bring my player back", func() -> void: pass, 180)
	go.append(ok)
	_button(row, "Back", (func() -> void: show_names(true)) if welcome else _settings, 90)
	ok.pressed.connect(func() -> void:
		ok.disabled = true
		note.text = "Checking ..."
		var res := await account.recover(typed[0])
		if res == "ok":
			TutorialView.mark_done()  # they have played before
			account.paused = false
			await account.sync()  # the look and weapon, before the home screen shows them
			if not is_instance_valid(box):
				return
			if account.needs_name():
				show_names(true)
			else:
				main.show_main_menu()
			return
		if not is_instance_valid(note):
			return
		ok.disabled = false
		note.text = {"wrong": "That code doesn't work. Check each letter.",
			"wait": "Too many tries. Wait 15 minutes, then try again."}.get(res, "Can't reach the server. Try again."))
	refresh.call()


# ---------------------------------------------------------------- delete

func show_delete(sure := false) -> void:
	var box := _page("Are you really sure?" if sure else "Delete my account")
	var note: Label
	if sure:
		_text(box, "%s will be gone forever. Nobody can bring it back, not even us." % Profile.player_name, 15)
		note = _text(box, "", 12)
	else:
		_text(box, "This deletes your name, look, wins and recovery code, on every phone that uses this account.", 13)
		_text(box, "People you played will see \"Deleted player\". Replays saved on this phone stay here.", 12, UiStyle.MUTED)
	var row := _row(box)
	if not sure:
		_button(row, "Keep my account", _settings, 160)
		_red(_button(row, "Delete ...", func() -> void: show_delete(true), 160))
		return
	# The other way round, so a double tap on "Delete ..." lands on Keep.
	var del := _button(row, "Delete forever", func() -> void: pass, 160)
	_red(del)
	_button(row, "Keep my account", _settings, 160)
	del.pressed.connect(func() -> void:
		del.disabled = true
		note.text = "Deleting ..."
		if await account.delete_account():
			show_names(true)
		elif is_instance_valid(note):
			note.text = "Can't reach the server, so nothing was deleted. Try again."
			del.disabled = false)
