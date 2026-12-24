extends SceneTree
## Presses the real menus' buttons for tools/backend_test.py (which gives each run its own user:// folder).
##   -s res://tests/account_screens.gd -- --account=URL --accountkey=KEY do=STEP[:arg] ...
## A step waits up to WAIT_SEC for what it needs, then prints "PHONE {...}". A step that fails doesn't stop the rest.

const WAIT_SEC := 10.0

var app: Node


func _initialize() -> void:
	_run.call_deferred()


func _start() -> void:
	app = load("res://client/main.tscn").instantiate()
	root.add_child(app)


## Buttons or labels on screen now whose text starts with / contains `t`.
func _find(t: String, type: String, greyed := false) -> Control:
	for n in app.find_children("*", type, true, false):
		var c := n as Control
		if not c.is_visible_in_tree() or c.is_queued_for_deletion():
			continue
		var s: String = c.get("text")
		if (s.strip_edges() == t or s.begins_with(t + "\n")) if type == "Button" else s.contains(t):
			if type != "Button" or greyed or not (c as Button).disabled:
				return c
	return null


func _until(what: Callable) -> bool:
	var end := Time.get_ticks_msec() + int(WAIT_SEC * 1000)
	while not what.call():
		if Time.get_ticks_msec() > end:
			return false
		await process_frame
	return true


func _press(t: String) -> bool:
	if not await _until(func() -> bool: return _find(t, "Button") != null):
		return false
	(_find(t, "Button") as Button).pressed.emit()
	await process_frame
	await process_frame
	return true


func _code() -> String:
	var re := RegEx.create_from_string("^([A-Z2-9]{4}-){3}[A-Z2-9]{4}$")
	for l in app.find_children("*", "Label", true, false):
		if l.is_visible_in_tree() and re.search(l.text) != null:
			return l.text
	return ""


func _run() -> void:
	_start()
	await process_frame
	for arg in OS.get_cmdline_user_args():
		if not arg.begins_with("do="):
			continue
		var step := arg.substr(3).get_slice(":", 0)
		var v := arg.substr(3 + step.length() + 1)
		var ok := true
		var out := ""
		match step:
			"press": ok = await _press(v)
			"see": ok = await _until(func() -> bool: return _find(v, "Label") != null or _find(v, "Button", true) != null)
			"type":
				for c in v.replace("-", ""):
					ok = await _press(c) and ok
			"clear":
				for i in 16:
					ok = await _press("Rub out") and ok
			"name": ok = await _until(func() -> bool: return Profile.player_name == v)
			"write":  # into the name box
				var e: LineEdit = null
				for n in app.find_children("*", "LineEdit", true, false):
					if n.is_visible_in_tree() and not n.is_queued_for_deletion():
						e = n
				ok = e != null
				if ok:
					e.text = v
			"code":
				ok = await _until(func() -> bool: return _code() != "" and _find("Make a new code", "Button") != null)
				out = _code()
			"unread":  # the envelope shows this number by itself; reports when
				var end := Time.get_ticks_msec() + 20000
				ok = false
				while not ok and Time.get_ticks_msec() < end:
					ok = app._screen is Control and app._screen.get("unread") == int(v) and app._screen._mail.has_theme_stylebox_override("normal") == (int(v) > 0)
					await process_frame
				out = str(Time.get_unix_time_from_system())
			"mail":  # the envelope on Home, with this many unread
				ok = await _until(func() -> bool: return app._screen is Control and app._screen.get("unread") == int(v))
				if ok:
					app._screen._mail.pressed.emit()
			"tutorial":  # it started by itself; count it as done
				# (By path: naming the classes would compile them before the Sfx autoload exists.)
				ok = await _until(func() -> bool:
					var s: Script = app._screen.get_script() if is_instance_valid(app._screen) else null
					return s != null and s.resource_path == "res://client/game.gd")
				load("res://client/ui/tutorial_view.gd").mark_done()
			"match":  # in a real online match; reports both names as shown
				ok = await _until(func() -> bool: return is_instance_valid(app._screen) and "net_info" in app._screen and not app._screen.net_info.is_empty())
				if ok:
					out = "%s|%s" % [app._screen.tagged_name(app._screen.local_player()), app._screen.tagged_name(1 - app._screen.local_player())]
			"result":  # until the server has said who won
				var end := Time.get_ticks_msec() + 60000
				while "net_result" in app._screen and app._screen.net_result.is_empty() and Time.get_ticks_msec() < end:
					await process_frame
				ok = "net_result" in app._screen and not app._screen.net_result.is_empty()
			"guildname":  # into the boxes on the Make a guild screen
				var es := app.find_children("*", "LineEdit", true, false).filter(func(n: Node) -> bool: return n.is_visible_in_tree() and not n.is_queued_for_deletion())
				ok = es.size() == 2
				if ok:
					es[0].text = v.get_slice(",", 0)
					es[1].text = v.get_slice(",", 1)
			"restart":
				app.queue_free()
				await process_frame
				_start()
		print("PHONE ", JSON.stringify({"step": step, "arg": v if step != "type" else "", "ok": ok, "out": out,
			"name": Profile.player_name, "user": app.account.user_id, "id": app.account._device_id}))
	quit()
