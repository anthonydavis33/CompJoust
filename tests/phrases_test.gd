extends SceneTree
## Ready-made phrases: the spam limit, a real server with two connections, and touches in a match.
##   godot --headless --path . -s res://tests/phrases_test.gd      (about 10 s; exit code 0 = pass)
## Scripts are loaded by path: naming the classes here would compile them before the Sfx autoload exists.

const PORT := 7796
var bad := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	print("PASS  " if ok else "FAIL  ", what)
	if not ok:
		bad += 1


func _wait(ms: int, server: Node = null) -> void:
	var end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < end:
		if server != null:  # these connections send no moves: don't let the server think they left
			for inf in server._info.values():
				inf["last_ms"] = Time.get_ticks_msec()
		await process_frame


func _run() -> void:
	_limit()
	await _server()
	await _touches()
	print("RESULT: ", "PASS" if bad == 0 else "FAIL (%d)" % bad)
	quit(0 if bad == 0 else 1)


func _limit() -> void:
	var P: GDScript = load("res://net/phrases.gd")
	var l: RefCounted = P.new()
	_check(l.take(0) and not l.take(2999) and l.take(3000), "one phrase every 3 s")
	var n := 2
	for i in 20:
		n += 1 if l.take(10000 + i * 5000) else 0
	_check(n == P.MOST, "at most %d before the match ends" % P.MOST)
	l.new_round()
	_check(l.take(1000000) and not l.take(1000001), "after the match the count starts over, the wait doesn't")
	_check(P.valid(0) and P.valid(5) and not P.valid(6) and P.valid(P.EMOTE)
		and P.valid(P.EMOTE + P.EMOTES.size() - 1) and not P.valid(P.EMOTE + P.EMOTES.size()) and not P.valid(99) and not P.valid(-1) and not P.valid("Hi") and not P.valid(null),
		"only known numbers are valid")
	for e: String in P.EMOTES.slice(0, P.BANNER - P.EMOTE):  # the banner is drawn in code
		var tex: Texture2D = load("res://art/emotes/%s.png" % e)
		_check(tex != null and tex.get_height() == 48 and tex.get_width() % 48 == 0 and tex.get_width() > 48, "%s has its frames" % e)


func _server() -> void:
	var Proto: GDScript = load("res://net/net_protocol.gd")
	var server: Node = load("res://net/match_server.gd").new()
	root.add_child(server)
	if not server.start(PORT, load("res://sim/sim_tunables.gd").new()):
		_check(false, "server starts")
		return
	var c: Array = []
	var got: Array = [[], []]
	for i in 2:
		var n: Node = load("res://net/net_client.gd").new()
		root.add_child(n)
		n.said.connect(func(id: int) -> void: got[i].append(id))
		n.join("127.0.0.1", PORT, {"protocol": Proto.PROTOCOL, "sim_version": load("res://sim/sim_const.gd").SIM_VERSION, "name": "T%d" % i})
		c.append(n)
		await _wait(300, server)
	c[0].say(0)
	c[1].say(102)
	await _wait(200, server)
	_check(got == [[102], [0]], "a phrase and an emote reach the opponent only: %s" % str(got))
	for i in 40:  # a changed game that ignores its own limit
		c[0].say(1)
	await _wait(200, server)
	_check(got[1] == [0], "the server drops spam")
	await _wait(2700, server)
	for id in [99, 104, -1, "swear", null, [1], 1.5]:
		c[0]._send(Proto.control(Proto.SAY, {"id": id}), 0, true)
	await _wait(200, server)
	_check(got[1] == [0] and server._info.size() == 2, "the server drops anything that isn't a phrase")
	var m: RefCounted = server._info.values()[0]["match"]
	server._finish(m)
	c[0].say(1)
	await _wait(200, server)
	_check(got[1] == [0, 1], "phrases still work on the results screen")
	c[1].leave()
	await _wait(2700, server)
	c[0].say(1)
	await _wait(200, server)
	_check(c[0].connected and server._info.size() == 1, "talking to someone who left does no harm")
	c[0].leave()
	for x in [c[0], c[1], server]:
		x.queue_free()


func _tap(g: Node, pos: Vector2, finger := 0) -> int:
	g.sources[0].clear()
	for down in [true, false]:
		var e := InputEventScreenTouch.new()
		e.pressed = down
		e.index = finger
		e.position = pos
		g._unhandled_input(e)
	return g.sources[0]._queue.size()


func _touches() -> void:
	var g: Node = load("res://client/game.gd").new()
	g.skip_intro = true
	g.setup("bot", load("res://sim/sim_tunables.gd").new())
	root.add_child(g)
	await _wait(100)
	var v: Node = g.phrases
	v.set("_bot_next", {})
	var field := Vector2(120, 200)
	_check(_tap(g, field) == 1, "a tap on the field flaps")
	_check(_tap(g, v.button_rect().get_center(), 1) == 0 and v.is_open, "the button opens the choices and doesn't flap")
	_check(_tap(g, v.choice_rect(4).get_center(), 1) == 0 and not v.is_open and v._bubbles[0].get("id") == 4,
		"a choice is said, closes the choices and doesn't flap")
	_tap(g, v.button_rect().get_center())
	_check(_tap(g, v.choice_rect(2).get_center()) == 0 and v._bubbles[0]["id"] == 4, "too soon: nothing is said, and no flap")
	_check(_tap(g, field) == 1 and not v.is_open, "a tap elsewhere closes the choices and still flaps")
	v.hear(2)
	_check(v._bubbles[1].get("id") == 2, "the opponent's phrase shows")
	v.limit.set("_last_ms", -1)
	_tap(g, v.button_rect().get_center())
	_check(_tap(g, v.choice_rect(103).get_center(), 1) == 0 and v._bubbles[0]["id"] == 103, "an emote is sent with one tap")
	_tap(g, v.button_rect().get_center())
	_check(_tap(g, v.mute_rect().get_center()) == 0 and v.muted() and v._bubbles[1].is_empty(), "mute hides the opponent's bubble")
	v.hear(2)
	_check(v._bubbles[1].is_empty(), "a muted opponent stays silent")
	_tap(g, v.mute_rect().get_center())
	v.hear(1)
	_check(not v.muted() and not v._bubbles[1].is_empty(), "unmute brings them back")
	var boxes: Array = []
	for i: int in v._choices():
		boxes.append(v.choice_rect(i))
	boxes.append(v.mute_rect())
	var clear := true
	for i in boxes.size():
		clear = clear and v.menu_rect().encloses(boxes[i])
		for j in i:
			clear = clear and not boxes[i].intersects(boxes[j])
	_check(clear and not v.button_rect().grow(5).intersects(g.ABILITY_BTN_RECT), "choices don't overlap")
	g._ended = true
	for y in [8, 242]:  # the results panel's two places
		g._end_panel.position.y = y
		g._end_panel.visible = true
		await process_frame
		var pr: Rect2 = g.end_panel_rect()
		_check(not pr.intersects(v.menu_rect()) and not pr.intersects(v.button_rect().grow(5))
			and Rect2(0, 0, 640, 360).encloses(v.menu_rect()) and Rect2(0, 0, 640, 360).encloses(v.button_rect()),
			"the results panel at y %d stays clear" % y)
	g.queue_free()
	await process_frame
