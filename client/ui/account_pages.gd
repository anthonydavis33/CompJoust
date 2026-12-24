class_name AccountPages
extends Node
## The account's screens: name, Mail, stats (with reports), recovery code (show and enter), delete.
## Only exists with an account (main.gd). Built on main's plain screens; short
## sentences and big buttons.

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

const NAME_NOTES := {
	"taken": "Someone already has that name. Try another.",
	"no": "You can't use that name. Try another.",
	"wait": "Too many tries. Wait 15 minutes, then try again.",
}


## A box to type a name in, a button, and a line that says what's wrong. Used on the first screen and in
## Profile. Keep it near the top of the screen: the phone's keyboard covers the rest.
## `narrow` puts the buttons under the box (Profile's column is 185 px wide).
## `done` is called once the name is ours (or will be asked for later: no connection).
func name_box(parent: Control, button: String, start: String, done: Callable, narrow := false) -> Dictionary:
	var row := _row(parent)
	var edit := LineEdit.new()
	edit.text = start
	edit.placeholder_text = "tap to type"
	edit.max_length = Profile.MAX_LEN
	edit.alignment = HORIZONTAL_ALIGNMENT_CENTER
	edit.custom_minimum_size = Vector2(180 if narrow else 200, 28 if narrow else 36)
	row.add_child(edit)
	if narrow:
		row = _row(parent)
	var ok := _button(row, button, func() -> void: pass, 86 if narrow else 130)
	var note := Label.new()
	note.add_theme_font_size_override("font_size", 10)
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.custom_minimum_size = Vector2(180 if narrow else 400, 28 if narrow else 14)  # room for two lines, so nothing jumps
	parent.add_child(note)
	var hint := "3 to %d letters or numbers. Everyone you play can see it." % Profile.MAX_LEN
	var say := func(t: String, bad: bool) -> void:
		note.text = t
		note.add_theme_color_override("font_color", Color(1, 0.6, 0.5) if bad else UiStyle.MUTED)
	say.call(hint, false)
	var save := func() -> void:
		if ok.disabled:
			return
		var n := Profile.account_form(edit.text)
		edit.text = n
		edit.release_focus()
		if n.length() < Profile.MIN_LEN:
			say.call(hint, true)
			return
		ok.disabled = true
		say.call("Checking ...", false)
		var res := await account.choose_name(n)
		if is_instance_valid(ok):
			ok.disabled = false
			if res == "locked":
				say.call(account.locked, true)
			elif NAME_NOTES.has(res):
				say.call(NAME_NOTES[res], true)
			else:
				say.call("Saved" if res == "ok" else "Saved on this phone. We'll check it when you're online.", false)
		if res != "locked" and not NAME_NOTES.has(res):
			done.call()
	ok.pressed.connect(save)
	edit.text_submitted.connect(func(_t: String) -> void: save.call())
	edit.text_changed.connect(func(_t: String) -> void: say.call(hint, false))
	return {"row": row, "edit": edit, "ok": ok, "say": say}


## The first screen, and again if a name was refused later (`refused`). A recovery code works here too.
func show_names(refused := "") -> void:
	account.paused = refused == ""
	var box := _page("Pick another name" if refused != "" else "Welcome! What's your name?", 460)
	box.custom_minimum_size.y = 330  # keeps the box at the top
	var first := refused == ""
	var nb := name_box(box, "That's me!", Profile.old_name() if first else "", func() -> void:
		if first and not TutorialView.is_done():
			main.start_game("tutorial")
		else:
			main.show_home("home"))
	UiStyle.hero_button(nb["ok"])
	if first:
		_text(box, "Don't use your real full name.", 11, UiStyle.MUTED)
		_button(_row(box), "I have a recovery code", func() -> void: show_enter_code(true), 200)
	else:
		nb["say"].call("\"%s\" is taken or not allowed." % refused, true)


# ---------------------------------------------------------------- mail

## Messages from us to the player, one way. The server writes them (mailText in backend/fwso.js).
func show_mail() -> void:
	var box := _page("Mail", 460)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(460, 220)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	var rows := VBoxContainer.new()
	rows.custom_minimum_size = Vector2(446, 0)
	rows.add_theme_constant_override("separation", 6)
	scroll.add_child(rows)
	_button(_row(box), "Back", func() -> void: main.show_home("home"), 100)
	var fill := func(empty: String) -> void:
		for c in rows.get_children():
			c.queue_free()
		for m: Dictionary in account.mail:
			_mail_row(rows, m)
		if account.mail.is_empty():
			_text(rows, empty, 13, UiStyle.MUTED)
	fill.call("Loading ...")
	var before := account.mail.duplicate(true)
	var ok := await account.refresh_mail()
	if is_instance_valid(rows) and (before.is_empty() or before != account.mail):
		fill.call("No messages." if ok else "Can't reach the server. Try again later.")


func _mail_row(rows: Control, m: Dictionary) -> void:
	var b := _button(rows, "", func() -> void: show_message(m), 446)
	b.text = str(m["title"])
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.add_theme_font_size_override("font_size", 13)
	if m["read"]:
		b.add_theme_color_override("font_color", UiStyle.MUTED)
	else:
		b.add_theme_stylebox_override("normal", UiStyle.box(UiStyle.PANEL, UiStyle.GOLD))
	var when := Label.new()
	when.text = ("" if m["read"] else "NEW   ") + _when(m)
	when.add_theme_font_size_override("font_size", 11)
	when.add_theme_color_override("font_color", UiStyle.MUTED if m["read"] else UiStyle.GOLD)
	when.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	when.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	when.set_anchors_preset(Control.PRESET_FULL_RECT)
	when.offset_right = -10
	b.add_child(when)


func _when(m: Dictionary) -> String:
	return ago(int(Time.get_unix_time_from_system()) - int(m["sent"]))


func show_message(m: Dictionary) -> void:
	var box := _page(str(m["title"]), 420)
	_text(box, "From the game team, " + ("just now" if _when(m) == "now" else _when(m) + " ago"), 11, UiStyle.MUTED)
	var t := _text(box, str(m["text"]), 14)
	t.custom_minimum_size.y = 130
	t.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var note := _text(box, "", 11, Color(1, 0.6, 0.5))
	var row := _row(box)
	_button(row, "OK", show_mail, 120)
	var del := _button(row, "Delete", func() -> void: pass, 120)
	_red(del)
	del.pressed.connect(func() -> void:
		del.disabled = true
		var ok := await account.delete_mail(m)
		if not is_instance_valid(del):
			return
		if ok:
			show_mail()
		else:
			note.text = "Can't reach the server. Try again."
			del.disabled = false)
	account.read_mail(m)


# ---------------------------------------------------------------- suspended

## Instead of searching for an opponent.
func show_stopped() -> void:
	var box := _page("You can't play online right now", 420)
	var t := _text(box, account.stopped, 14)
	t.custom_minimum_size.y = 120
	t.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var row := _row(box)
	_button(row, "Play a bot", func() -> void: main._pick_bot("bot", main.bot_level), 130)
	_button(row, "Back", func() -> void: main.show_home("home"), 100)


# ---------------------------------------------------------------- stats

func show_stats() -> void:
	var box := _page("%s: online matches" % Profile.player_name, 608)
	var body := VBoxContainer.new()
	body.custom_minimum_size = Vector2(608, 236)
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
	col.custom_minimum_size = Vector2(176, 0)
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


## Turns `b` into a report button. It asks once before sending, because it's easy to hit by accident.
## `send` does it and returns what AccountClient.report does.
func report_button(b: Button, send: Callable, title := "Report name") -> void:
	b.text = title
	var sure := [false]
	b.pressed.connect(func() -> void:
		if not sure[0]:
			sure[0] = true
			b.text = "Sure?"
			await get_tree().create_timer(4.0).timeout
			if is_instance_valid(b) and b.text == "Sure?":
				sure[0] = false
				b.text = title
			return
		b.disabled = true
		b.text = "Sending"
		var res: String = await send.call()
		if not is_instance_valid(b):
			return
		b.text = {"ok": "Reported", "wait": "Too many"}.get(res, "Try again")
		b.disabled = res != "later"
		sure[0] = false)


func _recent(list: Array) -> Control:
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	main._section(col, "LAST %d" % list.size() if list.size() > 1 else "RECENT")
	if list.is_empty():
		_cell(col, "No online matches yet. Go and joust!", UiStyle.MUTED)
		return col
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(412, 210)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	col.add_child(scroll)
	var rows := VBoxContainer.new()
	rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(rows)
	for m in list:
		var row := HBoxContainer.new()
		rows.add_child(row)
		var res: Array = RESULTS.get(m["result"], RESULTS["abandoned"])
		_cell(row, "FRIENDLY" if m["friendly"] else res[0], UiStyle.MUTED if m["friendly"] else res[1], 11, 60)
		var who := str(m["opponent"])
		if who == "":
			who = ("Event bot" if str(m.get("event", "")) != "" else "Tourney bot") if m.get("bot", false) else "Deleted player" if m["deleted"] else "Unnamed player"
		_cell(row, who, UiStyle.TEXT if not m["deleted"] else UiStyle.MUTED, 11, 124).clip_text = true
		_cell(row, Events.title(m["event"]).capitalize() if Events.valid(m.get("event")) else "%s v %s" % [_weapon(m["weapon"]), _weapon(m["opponent_weapon"])], UiStyle.MUTED, 10, 98)
		_cell(row, ago(int(Time.get_unix_time_from_system()) - int(m["ended"])), UiStyle.MUTED, 10, 34)
		if str(m["opponent"]) != "":
			var b := Button.new()
			b.add_theme_font_size_override("font_size", 9)
			b.custom_minimum_size = Vector2(66, 0)
			row.add_child(b)
			report_button(b, func() -> String: return await account.report_name(str(m["match"]), who))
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
	_button(row, "Back", (func() -> void: show_names()) if welcome else _settings, 90)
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
				show_names()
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
			show_names()
		elif is_instance_valid(note):
			note.text = "Can't reach the server, so nothing was deleted. Try again."
			del.disabled = false)
