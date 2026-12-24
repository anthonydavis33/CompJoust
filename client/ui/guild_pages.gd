class_name GuildPages
extends Node
## The Guild tab and its screens: find or make a guild, chat, members, challenges, blocked players.
## Only exists with an account (main.gd). The rules are the server's (backend/fwso.js "guilds"); the phone
## only shows what it's told and asks.
##
## The box to type in is always at the top, and new messages come in right under it, because the phone's
## keyboard covers the lower half of the screen.

const CHAT_SEC := 2.5
const ROLES := ["", "Officer", "Leader"]
## The server only knows these by number (backend/fwso.js GUILD_KINDS, GUILD_LANGS): add new ones at the end.
const KINDS := ["Casual", "Competitive", "Social", "New players"]
const LANGS := ["English", "Español", "Français", "Deutsch", "Português", "Italiano", "Other"]
## What each guild level brings (GuildBanner.LOCKS, and the server's rules). Only looks.
const LEVELS := [[2, "Axe symbol"], [3, "Banner emote: wave your guild's banner in matches"], [4, "Chakram symbol"], [5, "Silver banner pole, Slant pattern"],
	[6, "Great Helm symbol"], [7, "Warhorse symbol"], [8, "Chevron pattern"], [10, "Gold banner pole, Dragon symbol"], [12, "Griffin symbol"], [15, "Void Worm symbol"]]
const OFFLINE := "Can't reach the server. Try again."
const BAD := Color(1, 0.6, 0.5)
const GOOD := Color(0.45, 0.95, 0.5)

var main: Node  ## client/main.gd
var pages: AccountPages
var account: AccountClient

var _info := {}  ## the last guild_get
var _search := ""
var _kind := -1  ## filters; -1 = any
var _lang := -1
var _now := false


static func title(g: Dictionary) -> String:
	var n := str(g.get("name", ""))
	return ("[%s] " % g["tag"] if str(g.get("tag", "")) != "" else "") + (n if n != "" else "Unnamed guild")


static func played(days: int) -> String:
	return "played today" if days < 1 else "played yesterday" if days < 2 else "last played %d days ago" % days


static func about(g: Dictionary) -> String:
	return "%s, %s" % [KINDS[clampi(int(g.get("kind", 0)), 0, KINDS.size() - 1)], LANGS[clampi(int(g.get("lang", 0)), 0, LANGS.size() - 1)]]


static func who(d: Dictionary) -> String:
	return str(d["name"]) if str(d.get("name", "")) != "" else "Unnamed player"


# ---------------------------------------------------------------- pieces

func _label(parent: Control, t: String, size := 12, col := UiStyle.TEXT, width := 0.0) -> Label:
	var l := Label.new()
	l.text = t
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	if width > 0:
		l.custom_minimum_size.x = width
		l.clip_text = true
	parent.add_child(l)
	return l


func _small(parent: Control, t: String, cb: Callable, width := 0.0) -> Button:
	var b := Button.new()
	b.text = t
	b.add_theme_font_size_override("font_size", 11)
	b.custom_minimum_size = Vector2(width, 24)
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


## Needs a second tap, for things that are hard to undo or easy to hit by accident.
func _twice(b: Button, cb: Callable) -> void:
	var t := b.text
	b.pressed.connect(func() -> void:
		if b.text == "Sure?":
			cb.call()
			return
		b.text = "Sure?"
		await get_tree().create_timer(4.0).timeout
		if is_instance_valid(b) and b.text == "Sure?":
			b.text = t)


func _scroll(parent: Control, size: Vector2) -> VBoxContainer:
	var sc := ScrollContainer.new()
	sc.custom_minimum_size = size
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	parent.add_child(sc)
	var rows := VBoxContainer.new()
	rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rows.add_theme_constant_override("separation", 4)
	sc.add_child(rows)
	return rows


func _back_to_tab() -> void:
	main.show_home("guild")


## Asks the server, then goes to `then`, or says what went wrong in `note`.
func _do(note: Label, id: String, args: Dictionary, then: Callable, errors := {}) -> void:
	note.text = "..."
	var r := await account.ask(id, args)
	if not is_instance_valid(note):
		return
	if r["ok"]:
		note.text = ""
		then.call()
	else:
		note.text = str(errors.get(int(r["code"]), OFFLINE if r["code"] == 0 else "That didn't work. It may have changed; go back and look again."))


# ---------------------------------------------------------------- the tab

func show_tab(content: Control) -> void:
	var box := VBoxContainer.new()
	box.position = Vector2(8, 6)
	box.custom_minimum_size = content.size - Vector2(16, 12)
	box.add_theme_constant_override("separation", 4)
	content.add_child(box)
	var note := _label(box, "Loading ...", 13, UiStyle.MUTED)
	var r := await account.ask("guild_get", {})
	if not is_instance_valid(note):
		return
	note.queue_free()
	if not r["ok"]:
		_label(box, OFFLINE, 13, BAD)
		_small(box, "Try again", _back_to_tab, 100)
		return
	_info = r["data"]
	if _info["state"] == "in":
		_guild(box)
	else:
		_browse(box)


func _browse(box: VBoxContainer) -> void:
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 6)
	box.add_child(top)
	var find := LineEdit.new()
	find.text = _search
	find.placeholder_text = "find a guild by name or tag"
	find.max_length = 20
	find.custom_minimum_size = Vector2(250, 28)
	top.add_child(find)
	var holder: Array[VBoxContainer] = []  # filled below (a lambda keeps the value a variable has when it's made)
	var look := func() -> void:
		_search = find.text
		find.release_focus()
		_list(holder[0])
	_small(top, "Search", look, 70)
	find.text_submitted.connect(func(_t: String) -> void: look.call())
	var why := Label.new()
	why.visible = false
	why.add_theme_font_size_override("font_size", 12)
	why.add_theme_color_override("font_color", UiStyle.GOLD)
	var stop := str(_info.get("stop", ""))
	var make := _small(top, "Make a guild", func() -> void:
		if stop == "":
			show_edit({})
		else:
			why.text = stop
			why.visible = true, 120)
	make.size_flags_horizontal = Control.SIZE_SHRINK_END | Control.SIZE_EXPAND
	box.add_child(why)
	var filters := HBoxContainer.new()
	filters.add_theme_constant_override("separation", 6)
	box.add_child(filters)
	_filter(filters, "Type", KINDS, _kind, 150, func(v: int) -> void: _kind = v; _list(holder[0]))
	_filter(filters, "Language", LANGS, _lang, 160, func(v: int) -> void: _lang = v; _list(holder[0]))
	var now := CheckButton.new()
	now.text = "Join right away"
	now.add_theme_font_size_override("font_size", 11)
	now.button_pressed = _now
	now.toggled.connect(func(on: bool) -> void: _now = on; _list(holder[0]))
	filters.add_child(now)
	if _info["state"] == "asked":
		var row := HBoxContainer.new()
		box.add_child(row)
		_label(row, "You asked to join %s. We'll send you a Mail when they answer." % title(_info["guild"]), 11, UiStyle.GOLD)
		var n := _label(row, "", 11, BAD)
		_small(row, "Take it back", func() -> void: _do(n, "guild_leave", {}, _back_to_tab), 90)
	var rows := _scroll(box, Vector2(box.custom_minimum_size.x, 0))
	rows.get_parent().size_flags_vertical = Control.SIZE_EXPAND_FILL
	holder.append(rows)
	_list(rows)


## A button that opens a list. With `what`, the first choice is "any" (-1).
func _filter(parent: Control, what: String, names: Array, value: int, width: float, cb: Callable) -> void:
	var o := OptionButton.new()
	o.add_theme_font_size_override("font_size", 11)
	o.custom_minimum_size = Vector2(width, 24)
	var first := 0 if what == "" else 1
	if first == 1:
		o.add_item("%s: any" % what)
	for n: String in names:
		o.add_item(n)
	o.get_popup().add_theme_font_size_override("font_size", 13)
	o.get_popup().add_theme_constant_override("v_separation", 10)
	o.get_popup().add_theme_stylebox_override("panel", UiStyle.box(UiStyle.NAVY, UiStyle.EDGE))
	o.get_popup().add_theme_stylebox_override("hover", UiStyle.box(UiStyle.PANEL, UiStyle.GOLD, 1, 3))
	o.selected = value + first
	o.item_selected.connect(func(i: int) -> void: cb.call(i - first))
	parent.add_child(o)


func _list(rows: VBoxContainer) -> void:
	for c in rows.get_children():
		c.queue_free()
	var note := _label(rows, "Loading ...", 12, UiStyle.MUTED)
	var r := await account.ask("guild_list", {"search": _search, "kind": _kind, "lang": _lang, "now": _now})
	if not is_instance_valid(note):
		return
	note.text = "" if r["ok"] else "That's a lot of searching. Wait a minute." if int(r["code"]) == 429 else OFFLINE
	note.visible = note.text != ""
	if not r["ok"]:
		return
	if r["data"]["guilds"].is_empty():
		note.visible = true
		note.text = "No guilds yet. Make the first one!" if _search == "" and _kind < 0 and _lang < 0 and not _now else "No guilds found. Try another name or fewer filters, or make one yourself!"
	for g: Dictionary in r["data"]["guilds"]:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		rows.add_child(row)
		row.add_child(GuildBanner.make(g["banner"], 24))
		var texts := VBoxContainer.new()
		texts.add_theme_constant_override("separation", -3)
		row.add_child(texts)
		_label(texts, title(g), 14, UiStyle.TEXT, 250)
		_label(texts, "%s, %s" % [about(g), played(int(g["days"]))], 11, UiStyle.MUTED, 250)
		_label(row, "%d / %d" % [g["size"], r["data"]["most"]], 12, UiStyle.MUTED, 56)
		var full := int(g["size"]) >= int(r["data"]["most"])
		var b := _small(row, "Full" if full else "Join" if g["open"] else "Ask to join", func() -> void: pass, 100)
		b.disabled = full or (_info["state"] == "asked" and title(g) == title(_info["guild"]))
		b.pressed.connect(func() -> void:
			b.disabled = true
			note.visible = true
			_do(note, "guild_join", {"guild": g["id"]}, _back_to_tab, {429: "That guild is full, or you've tried too often. Try another, or wait a while."}))
		pages.report_button(_small(row, "", func() -> void: pass, 84), func() -> String: return await account.report("report_guild", {"guild": g["id"]}))


func _guild(box: VBoxContainer) -> void:
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 12)
	box.add_child(cols)
	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(186, 0)
	left.add_theme_constant_override("separation", 6)
	cols.add_child(left)
	var g: Dictionary = _info["guild"]
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 8)
	left.add_child(head)
	head.add_child(GuildBanner.make(g["banner"], 46))
	var names := VBoxContainer.new()
	head.add_child(names)
	if str(g["tag"]) != "":
		_label(names, "[%s]" % g["tag"], 14, UiStyle.GOLD)
	var n := _label(names, str(g["name"]) if str(g["name"]) != "" else "Unnamed guild", 14)
	n.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	n.custom_minimum_size.x = 130
	_label(names, about(g), 11, UiStyle.MUTED)
	var xp: Dictionary = _info["xp"]
	var lv := _small(left, "Level %d" % g["level"] + ("   %d / %d" % [xp["have"], xp["need"]] if int(xp["need"]) > 0 else "")
		+ ("   Trophies: %d" % g["trophies"] if int(g["trophies"]) > 0 else ""), show_levels, 186)
	lv.tooltip_text = ""
	var t: Dictionary = _info["tourney"]
	var tb := _small(left, "Grand Tourney: " + ("play now!" if t["play"] and t["signed"] else "under way" if t["play"] else "signed up" if t["signed"] else "sign up!"), show_tourney, 186)
	if t["play"] == t["signed"]:  # something to do: play, or sign up
		tb.add_theme_stylebox_override("normal", UiStyle.box(UiStyle.PANEL, UiStyle.GOLD))
	var week: Dictionary = _info["week"]
	_label(left, "THIS WEEK'S GOAL", 11, UiStyle.GOLD)
	var bar := ProgressBar.new()
	bar.max_value = week["goal"]
	bar.value = week["wins"]
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(186, 12)
	bar.add_theme_stylebox_override("background", UiStyle.box(UiStyle.NAVY, UiStyle.EDGE, 1, 3))
	bar.add_theme_stylebox_override("fill", UiStyle.box(UiStyle.GOLD, UiStyle.GOLD, 1, 3))
	left.add_child(bar)
	var days := maxi(0, int(week["ends"]) - int(Time.get_unix_time_from_system()))
	_label(left, "%d of %d online wins, %s left" % [week["wins"], week["goal"], "%d d" % (days / 86400) if days >= 86400 else "%d h" % (days / 3600)], 11, UiStyle.MUTED)
	var asks: Array = _info["asks"]
	var mb := _small(left, "Members  %d / %d" % [_info["members"].size(), _info["most"]] + ("   (%d asking)" % asks.size() if not asks.is_empty() else ""), show_members, 186)
	if not asks.is_empty():
		mb.add_theme_stylebox_override("normal", UiStyle.box(UiStyle.PANEL, UiStyle.GOLD))
	var foot := HBoxContainer.new()
	left.add_child(foot)
	if int(_info["role"]) == 2:
		_small(foot, "Change guild", func() -> void: show_edit(g), 100)
	var note := _label(left, "", 11, BAD, 186)
	_twice(_small(foot, "Leave", func() -> void: pass, 74), func() -> void: _do(note, "guild_leave", {}, _back_to_tab))
	_chat(cols, box.custom_minimum_size - Vector2(198, 0))


# ---------------------------------------------------------------- chat

func _chat(parent: Control, size: Vector2) -> void:
	var col := VBoxContainer.new()
	col.custom_minimum_size = size
	col.add_theme_constant_override("separation", 3)
	parent.add_child(col)
	if AccountClient.chat_hidden():
		_label(col, "You've hidden the guild chat.", 12, UiStyle.MUTED)
		_small(col, "Show it", func() -> void:
			AccountClient.set_chat_hidden(false)
			_back_to_tab(), 80)
		return
	var row := HBoxContainer.new()
	col.add_child(row)
	var edit := LineEdit.new()
	edit.placeholder_text = "write to your guild"
	edit.max_length = 200
	edit.custom_minimum_size = Vector2(size.x - 70, 28)
	row.add_child(edit)
	var send := _small(row, "Send", func() -> void: pass, 62)
	var note := _label(col, "", 10, UiStyle.MUTED, size.x)
	var hint := "Be kind, and don't share where you live, your school or your phone number."
	note.text = hint
	var rows := _scroll(col, Vector2(size.x, size.y - 50))
	var stamp := [""]
	var load_chat := func() -> void:
		var r := await account.ask("chat_get", {"stamp": stamp[0]})
		if not is_instance_valid(rows):
			return
		if r["code"] == 404:  # removed from the guild meanwhile
			_back_to_tab()
			return
		if not r["ok"] or r["data"].get("same", false):
			return
		stamp[0] = str(r["data"]["stamp"])
		for c in rows.get_children():
			c.queue_free()
		for m: Dictionary in r["data"]["chat"]:
			_message(rows, m, size.x - 10)
		if r["data"]["chat"].is_empty():
			_label(rows, "Nobody has written yet. Say hello!", 12, UiStyle.MUTED)
		else:
			account.chat_seen(str(r["data"]["chat"][0]["id"]))
	var go := func() -> void:
		if send.disabled or edit.text.strip_edges() == "":
			return
		send.disabled = true
		var r := await account.ask("chat_send", {"text": edit.text})
		if not is_instance_valid(send):
			return
		send.disabled = false
		note.add_theme_color_override("font_color", UiStyle.MUTED if r["ok"] else BAD)
		if r["data"].has("stop"):
			note.text = str(r["data"]["stop"])
			note.add_theme_color_override("font_color", BAD)
		elif r["ok"]:
			edit.text = ""
			note.text = hint
			load_chat.call()
		else:
			note.text = {400: "That can't be sent: no rude words, links or phone numbers, please.", 429: "Slow down a little, then send it again.", 404: "You're no longer in this guild."}.get(int(r["code"]), OFFLINE)
	send.pressed.connect(go)
	edit.text_submitted.connect(func(_t: String) -> void: go.call())
	var tick := Timer.new()
	tick.wait_time = CHAT_SEC
	tick.autostart = true
	tick.timeout.connect(load_chat)
	col.add_child(tick)
	load_chat.call()


func _message(rows: Control, m: Dictionary, width: float) -> void:
	var row := HBoxContainer.new()
	rows.add_child(row)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", -2)
	row.add_child(col)
	var when := AccountPages.ago(int(Time.get_unix_time_from_system()) - int(m["at"]))
	_label(col, "%s%s   %s" % [who(m), "  (%s)" % ROLES[int(m["role"])].to_lower() if int(m["role"]) > 0 else "", when], 10, UiStyle.GOLD if m["mine"] else UiStyle.MUTED)
	var t := _label(col, str(m["text"]), 13)
	t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	t.custom_minimum_size.x = width - 40
	_small(row, "...", func() -> void: show_chat_message(m), 30).size_flags_vertical = Control.SIZE_SHRINK_BEGIN


func show_chat_message(m: Dictionary) -> void:
	var box := pages._page(who(m), 460)
	var t := pages._text(box, str(m["text"]), 14)
	t.custom_minimum_size.y = 90
	t.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var note := pages._text(box, "", 11, BAD)
	var row := pages._row(box)
	var above: bool = int(_info.get("role", 0)) > int(m["role"])
	if not m["mine"]:
		var b := pages._button(row, "", func() -> void: pass, 130)
		pages.report_button(b, func() -> String: return await account.report("chat_report", {"id": m["id"]}), "Report message")
		var bl := pages._button(row, "Block player", func() -> void: pass, 110)
		_twice(bl, func() -> void: _do(note, "block_add", {"id": m["id"]}, _back_to_tab))
	if m["mine"] or above:
		var d := pages._button(row, "Delete", func() -> void: pass, 90)
		_twice(d, func() -> void: _do(note, "chat_delete", {"id": m["id"]}, _back_to_tab))
	if above and not m["mine"] and str(m["m"]) != "":
		_mute_button(row, str(m["m"]), note)
	pages._text(box, "" if m["mine"] else "Block hides everything they write, and their phrases in matches. They aren't told.", 11, UiStyle.MUTED)
	pages._button(pages._row(box), "Back", _back_to_tab, 100)


func _mute_button(row: Control, m: String, note: Label) -> void:
	var quiet := false
	for x: Dictionary in _info.get("members", []):
		quiet = quiet or (x["m"] == m and x["quiet"])
	_twice(pages._button(row, "Unmute" if quiet else "Mute for a day", func() -> void: pass, 120), func() -> void:
		_do(note, "guild_act", {"m": m, "what": "unquiet" if quiet else "quiet"}, _back_to_tab))


# ---------------------------------------------------------------- members

func show_members() -> void:
	var box := pages._page(title(_info["guild"]), 560)
	var note := pages._text(box, "Loading ...", 11, BAD)
	var rows := _scroll(box, Vector2(560, 224))
	pages._button(pages._row(box), "Back", _back_to_tab, 100)
	var r := await account.ask("guild_get", {})
	if not is_instance_valid(rows):
		return
	note.text = "" if r["ok"] else OFFLINE
	if not r["ok"]:
		return
	_info = r["data"]
	if _info["state"] != "in":
		_back_to_tab()
		return
	for a: Dictionary in _info["asks"]:
		var row := HBoxContainer.new()
		rows.add_child(row)
		_label(row, "%s wants to join" % who(a), 13, UiStyle.GOLD, 330)
		var full := {429: "The guild is full.", 404: "They've changed their mind."}
		_small(row, "Let them in", func() -> void: _do(note, "guild_act", {"m": a["m"], "what": "accept"}, show_members, full), 100)
		_small(row, "No", func() -> void: _do(note, "guild_act", {"m": a["m"], "what": "refuse"}, show_members, full), 60)
	for x: Dictionary in _info["members"]:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		rows.add_child(row)
		_label(row, who(x) + (" (you)" if x["me"] else ""), 13, UiStyle.GOLD if x["me"] else UiStyle.TEXT, 170)
		_label(row, ROLES[int(x["role"])], 11, UiStyle.MUTED, 56)
		_label(row, "%d win%s" % [x["wins"], "" if int(x["wins"]) == 1 else "s"], 11, UiStyle.MUTED, 56)
		_label(row, "online" if x["online"] else "", 11, GOOD, 44)
		if not x["me"]:
			_small(row, "Challenge", func() -> void: _challenge(x, note), 90)
			_small(row, "...", func() -> void: show_member(x), 34)


func show_member(x: Dictionary) -> void:
	var box := pages._page(who(x), 480)
	pages._text(box, ROLES[int(x["role"])] if int(x["role"]) > 0 else "Member", 12, UiStyle.MUTED)
	var note := pages._text(box, "", 11, BAD)
	var row := pages._row(box)
	var mine := int(_info["role"])
	var act := func(what: String) -> Callable: return func() -> void: _do(note, "guild_act", {"m": x["m"], "what": what}, show_members)
	if mine == 2:
		if int(x["role"]) == 0:
			pages._button(row, "Make officer", act.call("promote"), 120)
		else:
			pages._button(row, "No longer officer", act.call("demote"), 140)
		_twice(pages._button(row, "Make leader", func() -> void: pass, 110), act.call("lead"))
	row = pages._row(box)
	if mine > int(x["role"]):
		_mute_button(row, str(x["m"]), note)
		var k := pages._button(row, "Remove", func() -> void: pass, 100)
		pages._red(k)
		_twice(k, act.call("kick"))
	_twice(pages._button(row, "Block player", func() -> void: pass, 110), func() -> void: _do(note, "block_add", {"m": x["m"]}, show_members))
	pages._text(box, "Officers can let people in, mute members and remove them." if mine == 2 else "Block hides everything they write. They aren't told.", 11, UiStyle.MUTED)
	pages._button(pages._row(box), "Back", show_members, 100)


# ---------------------------------------------------------------- make or change

const EDIT_NOTES := {
	3: "That name can't be used. Try another.", 11: "That tag can't be used. Try another.",
	6: "Another guild has that name. Try another.", 10: "Another guild has that tag. Try another.",
	8: "Too many tries. Wait 15 minutes, then try again.",
}

func show_edit(g: Dictionary) -> void:
	var fresh := g.is_empty()
	var box := pages._page("Make a guild" if fresh else "Change your guild", 540)
	var b := {"symbol": randi() % 12, "pattern": randi() % 5, "a": 5, "b": 2}
	if not fresh:
		for k in b:
			b[k] = int(g["banner"][k])
	var row := pages._row(box)
	var name_edit := LineEdit.new()
	name_edit.text = str(g.get("name", ""))
	name_edit.placeholder_text = "guild name"
	name_edit.max_length = 20
	name_edit.custom_minimum_size = Vector2(230, 32)
	row.add_child(name_edit)
	var tag := LineEdit.new()
	tag.text = str(g.get("tag", ""))
	tag.placeholder_text = "TAG"
	tag.max_length = 4
	tag.custom_minimum_size = Vector2(76, 32)
	row.add_child(tag)
	var save := pages._button(row, "Make it!" if fresh else "Save", func() -> void: pass, 100)
	var hint := "Name: 3 to 20 letters or numbers. Tag: 2 to 4, shown with your name in matches."
	var note := pages._text(box, hint, 11, UiStyle.MUTED)
	var cols := pages._row(box)
	cols.add_theme_constant_override("separation", 24)
	var view := GuildBanner.make(b, 92)
	cols.add_child(view)
	var picks := VBoxContainer.new()
	cols.add_child(picks)
	for p in [["symbol", GuildBanner.SYMBOLS.size()], ["pattern", GuildBanner.PATTERNS.size()], ["a", GuildBanner.COLORS.size()], ["b", GuildBanner.COLORS.size()]]:
		var line := HBoxContainer.new()
		picks.add_child(line)
		var what := Label.new()
		var show_pick := func() -> void:
			what.text = {"symbol": GuildBanner.SYMBOLS[b["symbol"]][0], "pattern": GuildBanner.PATTERNS[b["pattern"]], "a": "Colour 1", "b": "Colour 2"}[p[0]]
			view.queue_redraw()
		var step := func(by: int) -> void:
			b[p[0]] = posmod(b[p[0]] + by, p[1])
			while not GuildBanner.unlocked(p[0], b[p[0]], int(g.get("level", 1))):
				b[p[0]] = posmod(b[p[0]] + by, p[1])
			show_pick.call()
		_small(line, "<", step.bind(-1), 34)
		what.custom_minimum_size.x = 90
		what.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		line.add_child(what)
		_small(line, ">", step.bind(1), 34)
		show_pick.call()
	var open := CheckButton.new()
	open.button_pressed = bool(g.get("open", true))
	var say_open := func(on: bool) -> void: open.text = "Anyone can join" if on else "People ask first"
	say_open.call(open.button_pressed)
	open.toggled.connect(say_open)
	var side := VBoxContainer.new()
	side.add_theme_constant_override("separation", 6)
	cols.add_child(side)
	var chosen := {"kind": int(g.get("kind", 0)), "lang": int(g.get("lang", 0))}
	for p in [["kind", "Type", KINDS], ["lang", "Language", LANGS]]:
		_label(side, p[1], 11, UiStyle.MUTED)
		_filter(side, "", p[2], chosen[p[0]], 150, func(v: int) -> void: chosen[p[0]] = v)
	side.add_child(open)
	pages._button(pages._row(box), "Back", _back_to_tab, 100)
	save.pressed.connect(func() -> void:
		var n := " ".join(name_edit.text.strip_edges().split(" ", false))
		var tg := tag.text.strip_edges().to_upper()
		name_edit.text = n
		tag.text = tg
		if n.length() < 3 or tg.length() < 2:
			note.text = hint
			note.add_theme_color_override("font_color", BAD)
			return
		save.disabled = true
		note.text = "Checking ..."
		var r := await account.ask("guild_make" if fresh else "guild_edit", {"name": n, "tag": tg, "open": open.button_pressed, "kind": chosen["kind"], "lang": chosen["lang"], "banner": b})
		if not is_instance_valid(save):
			return
		save.disabled = false
		if r["ok"] and not r["data"].has("stop"):
			_back_to_tab()
			return
		note.add_theme_color_override("font_color", BAD)
		note.text = str(r["data"]["stop"]) if r["data"].has("stop") else str(EDIT_NOTES.get(int(r["data"].get("code", 0)), OFFLINE if r["code"] == 0 else "That didn't work. Try again.")))


# ---------------------------------------------------------------- levels

func show_levels() -> void:
	var g: Dictionary = _info["guild"]
	var box := pages._page("%s: level %d" % [title(g), g["level"]], 460)
	pages._text(box, "Online wins and Grand Tourneys raise your guild's level. It never goes down.", 11, UiStyle.MUTED)
	var rows := _scroll(box, Vector2(460, 200))
	for l: Array in LEVELS:
		var row := HBoxContainer.new()
		rows.add_child(row)
		var have := int(g["level"]) >= int(l[0])
		_label(row, "Level %d" % l[0], 12, UiStyle.GOLD if have else UiStyle.MUTED, 70)
		_label(row, l[1], 12, UiStyle.TEXT if have else UiStyle.MUTED, 320)
		_label(row, "Yours" if have else "", 11, GOOD)
	pages._button(pages._row(box), "Back", _back_to_tab, 100)


# ---------------------------------------------------------------- Grand Tourney

const RUN_WEAPONS := [0, 1, 3]
const RESULTS := {"wins": "Won", "losses": "Lost", "draws": "Draw", "abandoned": "Left"}


static func _left(sec: int) -> String:
	return "%d d %d h" % [sec / 86400, sec % 86400 / 3600] if sec >= 86400 else "%d h %d min" % [sec / 3600, sec % 3600 / 60]


func show_tourney() -> void:
	var box := pages._page("Grand Tourney", 600)
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 6)
	box.add_child(body)
	var note := pages._text(box, "Loading ...", 11, UiStyle.MUTED)
	pages._button(pages._row(box), "Back", _back_to_tab, 100)
	var shown := ""
	while is_instance_valid(body) and body.is_inside_tree():  # the race goes on while you watch
		var r := await account.ask("tourney_get", {})
		if not is_instance_valid(body) or not body.is_inside_tree():
			return
		if r["ok"]:
			note.text = ""
			var d: Dictionary = r["data"].duplicate()
			d["left"] = int(d["left"]) / 60
			if str(d) != shown:
				shown = str(d)
				for c in body.get_children():
					body.remove_child(c)
					c.queue_free()
				_tourney(body, r["data"], note)
		elif int(r["code"]) == 404:
			_back_to_tab()  # no longer in a guild
			return
		elif shown == "":
			note.text = OFFLINE
		await get_tree().create_timer(4.0).timeout


func _tourney(box: VBoxContainer, d: Dictionary, note: Label) -> void:
	box.custom_minimum_size.x = 600
	if d["play"] and d["signed"]:
		_race(box, d)
		_run_cards(box, d)
		return
	pages._text(box, "Race up to 4 other guilds from Thursday to Sunday (UTC).\nEveryone has 2 runs a day. A run is 3 matches, one with each weapon.\n"
		+ "A win brings 100 points, a loss still 40, and winning all three 100 more.\nOnly a guild's 10 best runs a day count, so small guilds can win too.", 13)
	if d["last"] is Dictionary:
		var l: Dictionary = d["last"]
		pages._text(box, "Last time: %s with %d points" % ["place %d of %d" % [l["place"], l["of"]] if int(l["of"]) > 1 else "on your own", l["points"]], 12, UiStyle.MUTED)
	if d["play"]:
		pages._text(box, "Your guild didn't sign up for this one. The next sign-up opens in %s." % _left(int(d["left"])), 13, UiStyle.GOLD)
	elif d["signed"]:
		pages._text(box, "Your guild is signed up! It starts in %s." % _left(int(d["left"])), 14, GOOD)
	elif int(d["role"]) > 0:
		pages._button(pages._row(box), "Sign up our guild", func() -> void:
			_do(note, "tourney_sign", {}, show_tourney, {404: "Sign-up has just closed."}), 200)
		pages._text(box, "Sign-up closes in %s." % _left(int(d["left"])), 12, UiStyle.MUTED)
	else:
		pages._text(box, "Your leader or an officer can sign you up. That closes in %s." % _left(int(d["left"])), 13, UiStyle.GOLD)


## Each guild's banner on its way along the tilt to the flag at the end.
func _race(box: VBoxContainer, d: Dictionary) -> void:
	var goal := 1000.0
	for g: Dictionary in d["group"]:
		while float(g["points"]) > goal * 0.9:
			goal *= 1.5
	var lanes := Control.new()
	lanes.custom_minimum_size = Vector2(600, 30 * d["group"].size() + 2)
	lanes.draw.connect(func() -> void:
		var font := ThemeDB.fallback_font
		for i in d["group"].size():
			var g: Dictionary = d["group"][i]
			var y: float = 30.0 * i
			var col := UiStyle.GOLD if g["me"] else UiStyle.TEXT
			lanes.draw_style_box(UiStyle.box(UiStyle.NAVY if not g["me"] else UiStyle.PANEL, UiStyle.GOLD if g["me"] else UiStyle.EDGE, 1, 4), Rect2(196, y + 2, 330, 26))
			lanes.draw_line(Vector2(204, y + 23), Vector2(518, y + 23), Color("8a5a2b"), 2.0)  # the tilt's rail
			for k in 6:  # the finish
				lanes.draw_rect(Rect2(512 + (k % 2) * 5, y + 4 + (k / 2) * 7, 5, 7), Color.WHITE if (k % 2 + k / 2) % 2 == 0 else Color(0.08, 0.08, 0.12))
			lanes.draw_string(font, Vector2(0, y + 19), "%d. %s" % [i + 1, title(g)], HORIZONTAL_ALIGNMENT_LEFT, 190, 12, col)
			lanes.draw_string(font, Vector2(532, y + 19), str(int(g["points"])), HORIZONTAL_ALIGNMENT_RIGHT, 62, 13, col)
			if g["banner"] is Dictionary:
				GuildBanner.paint(lanes, g["banner"], Vector2(204 + 288 * float(g["points"]) / goal, y + 4), 17))
	box.add_child(lanes)
	pages._text(box, "Day %d of 4, ends in %s" % [d["day"], _left(int(d["left"]))], 11, UiStyle.MUTED)


func _run_cards(box: VBoxContainer, d: Dictionary) -> void:
	var games := {}
	for x: Dictionary in d["run"]:
		games[int(x["w"])] = x
	var says := "You joined after the Tourney began. You're in from the next one on!" if d["late"] else \
		"That's all your runs for today. New ones start at midnight UTC." if not d["open"] else \
		"Your run: %d points so far. Pick a weapon you haven't used yet." % d["points"] if not games.is_empty() else \
		"%d run%s left today. Pick a weapon to begin!" % [d["runs"], "" if int(d["runs"]) == 1 else "s"]
	pages._text(box, says, 13, UiStyle.GOLD)
	var row := pages._row(box)
	if not d["late"]:
		for w: int in RUN_WEAPONS:
			var kit: String = Kit.WEAPONS[w][0]
			var x: Dictionary = games.get(w, {})
			var b := pages._button(row, kit + ("\n%s +%d" % [RESULTS[x["r"]], x["p"]] if not x.is_empty() else "\nPlay"),
				func() -> void: main.show_online("", true, {}, w), 118)
			b.icon = load("res://art/arsenal/icon_%s.png" % kit.to_lower())
			b.custom_minimum_size.y = 40
			b.disabled = not x.is_empty() or not d["open"]
	var who := pages._button(row, "Who\nscored", func() -> void: _scorers(d["players"]), 76)
	who.custom_minimum_size.y = 40


func _scorers(players: Array) -> void:
	var box := pages._page("Your guild's points this Tourney", 420)
	pages._text(box, "All runs together. Only the 10 best runs a day count for the guild.", 11, UiStyle.MUTED)
	var rows := _scroll(box, Vector2(420, 200))
	if players.is_empty():
		_label(rows, "Nobody has played yet. Be the first!", 13, UiStyle.MUTED)
	for x: Dictionary in players:
		var row := HBoxContainer.new()
		rows.add_child(row)
		_label(row, who(x) + (" (you)" if x["me"] else ""), 13, UiStyle.GOLD if x["me"] else UiStyle.TEXT, 300)
		_label(row, "%d" % x["points"], 13)
	pages._button(pages._row(box), "Back", show_tourney, 100)


# ---------------------------------------------------------------- friendly matches

func _challenge(x: Dictionary, note: Label) -> void:
	note.text = "..."
	var r := await account.ask("friendly_ask", {"m": x["m"]})
	if not is_instance_valid(note):
		return
	if r["ok"]:
		main.show_online("", true, {"room": str(r["data"]["room"]), "name": who(x), "asked": true})
	else:
		note.text = {429: "That's a lot of challenges. Wait a while.", 404: "They're no longer in the guild."}.get(int(r["code"]), OFFLINE)


# ---------------------------------------------------------------- blocked players

func show_blocks() -> void:
	var box := pages._page("Blocked players", 420)
	var note := pages._text(box, "Loading ...", 12, UiStyle.MUTED)
	var rows := _scroll(box, Vector2(420, 190))
	pages._button(pages._row(box), "Back", pages._settings, 100)
	var r := await account.ask("blocks_get", {})
	if not is_instance_valid(rows):
		return
	note.text = OFFLINE if not r["ok"] else "You don't see what these players write." if not r["data"]["blocks"].is_empty() else "You haven't blocked anyone."
	for b: Dictionary in (r["data"]["blocks"] if r["ok"] else []):
		var row := HBoxContainer.new()
		rows.add_child(row)
		_label(row, who(b), 13, UiStyle.TEXT, 300)
		_small(row, "Unblock", func() -> void: _do(note, "block_end", {"who": b["who"]}, show_blocks), 90)
