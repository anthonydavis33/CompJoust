class_name TutorialView
extends Control
## First-time tutorial, on top of a real match against TutorialDummy (Game mode "tutorial":
## no ground sinking, no replay). One instruction at a time at the top of the screen, with
## animated hints; each step finishes when you've done the thing:
##   FLAP (5 flaps) > DASH (2 dashes) > DASH UP/DOWN (1) > ABILITY (use it once) > JOUST (hit the dummy once) > STAY UP (a tip about
##   the lava and the hand, a few seconds) > FINISH (win the match) > "You're ready!".
## Losing restarts the match at the same step; so does winning before the JOUST step. Skip is always there. Done (or skipped) is
## remembered in user://menu.cfg, so it runs once, on first launch (Settings has a replay).

signal finished  ## completed or skipped: leave the tutorial

const CFG := "user://menu.cfg"
const W := 640.0
const DONE_HOLD := 50  ## ticks the "Nice!" shows before the next step
const ABILITY_STEP := 3
const JOUST_STEP := 4

## With the chakram, a swipe throws instead of dashing: its own words for those steps [touch, keys].
const CHAKRAM_TITLES := {"dash": "THROW", "updown": "THROW UP OR DOWN"}
const CHAKRAM_TEXT := {
	"dash": ["Swipe left or right to THROW your chakram.\nIt flies back: catch it before you throw again.",
		"Hold Shift and press A or D to THROW your chakram.\nIt flies back: catch it before you throw again."],
	"updown": ["Swipe UP or DOWN to throw at an angle.\nUp/down attacks beat sideways ones!",
		"Hold W or S while you throw (Shift+A/D) to throw\nat an angle. Up/down attacks beat sideways ones!"],
	"joust": ["Line up with the orange rider and THROW.\nIt can hit on the way out AND on the way back!",
		"Line up with the orange rider and THROW.\nIt can hit on the way out AND on the way back!"],
}
const STEPS := [
	{"id": "flap", "title": "FLAP", "goal": 5,
		"touch": "Tap the RIGHT side of the screen to flap right,\nthe LEFT side to flap left.",
		"keys": "Press D to flap right, A to flap left."},
	{"id": "dash", "title": "DASH", "goal": 2,
		"touch": "Swipe left or right to DASH:\na quick burst of speed.",
		"keys": "Hold Shift and press A or D to DASH."},
	{"id": "updown", "title": "DASH UP OR DOWN", "goal": 1,
		"touch": "Swipe UP or DOWN to dash at an angle.
Up/down attacks beat sideways ones!",
		"keys": "Hold W or S while you dash (Shift+A/D) to dash
at an angle. Up/down attacks beat sideways ones!"},
	{"id": "ability", "title": "ABILITY", "goal": 1,
		"touch": "Tap the button at the bottom to use
your ability. Change it on the Home screen.",
		"keys": "Press F to use your ability.
Change it on the Home screen."},
	{"id": "joust", "title": "JOUST", "goal": 1,
		"touch": "The HIGHER lance wins! Get above the\norange rider, then fly down into them.",
		"keys": "The HIGHER lance wins! Get above the\norange rider, then fly down into them."},
	{"id": "lava", "title": "STAY UP", "goal": 0, "time": 330,
		"touch": "In a real match the ground sinks into lava after\n30 seconds, and a hand grabs riders who fall. Keep flying!",
		"keys": "In a real match the ground sinks into lava after\n30 seconds, and a hand grabs riders who fall. Keep flying!"},
	{"id": "finish", "title": "FINISH", "goal": 0,
		"touch": "Knock off all of their armour to win!",
		"keys": "Knock off all of their armour to win!"},
]

var game: Game
var step := 0
var count := 0
var _step_ticks := 0
var _done_ticks := -1  ## >= 0 while showing "Nice!" before moving on
var _complete := false
var _note := ""  ## e.g. "Try again!" after a lost match
var _panel: PanelContainer
var _title: Label
var _text: Label
var _skip: Button
var _end: PanelContainer


static func is_done() -> bool:
	var cf := ConfigFile.new()
	return cf.load(CFG) == OK and bool(cf.get_value("tutorial", "done", false))


static func mark_done() -> void:
	var cf := ConfigFile.new()
	cf.load(CFG)
	cf.set_value("tutorial", "done", true)
	cf.save(CFG)


func _ready() -> void:
	theme = UiStyle.theme()
	size = Vector2(W, 360)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel = PanelContainer.new()
	_panel.position = Vector2(120, 30)
	_panel.custom_minimum_size = Vector2(400, 0)
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 0)
	_panel.add_child(v)
	_title = Label.new()
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.add_theme_font_size_override("font_size", 15)
	_title.add_theme_color_override("font_color", UiStyle.GOLD)
	v.add_child(_title)
	_text = Label.new()
	_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_text.add_theme_font_size_override("font_size", 11)
	v.add_child(_text)
	_skip = Button.new()
	_skip.text = "Skip tutorial"
	_skip.focus_mode = Control.FOCUS_NONE
	_skip.add_theme_font_size_override("font_size", 10)
	_skip.position = Vector2(548, 22)
	_skip.size = Vector2(86, 20)
	_skip.pressed.connect(_finish)
	add_child(_skip)
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--tutorialstep="):  # dev: start at step N (screenshots)
			step = clampi(int(arg.get_slice("=", 1)), 0, STEPS.size() - 1)
	_refresh()


## Called by Game after every sim tick of the tutorial match.
func on_tick(s: MatchState) -> void:
	if _complete:
		return
	var last := s.tick - 1
	var me := s.riders[0]
	var them := s.riders[1]
	_step_ticks += 1
	if _done_ticks >= 0:
		_done_ticks += 1
		if _done_ticks >= DONE_HOLD:
			_done_ticks = -1
			step = mini(step + 1, STEPS.size() - 1)
			if OS.get_cmdline_user_args().has("--tutorialbot"):
				print("TUTORIAL step %d %s at tick %d" % [step + 1, STEPS[step]["id"], s.tick])
			count = 0
			_step_ticks = 0
			_note = ""
			_refresh()
		queue_redraw()
		return
	var st: Dictionary = STEPS[step]
	match st["id"]:
		"flap":
			if me.ev_flap == last:
				count += 1
		"dash":
			if me.ev_dash == last:
				count += 1
		"updown":
			if me.ev_dash == last and me.dash_vy != 0:
				count += 1
		"ability":
			if me.ev_ability == last:
				count += 1
		"joust":
			if them.ev_hit == last:
				count += 1
		"lava":
			if _step_ticks >= int(st["time"]):
				count = 1
	if (int(st["goal"]) > 0 and count >= int(st["goal"])) or (st["id"] == "lava" and count > 0):
		_done_ticks = 0
		Sfx.play("respawn")
		_refresh()
	queue_redraw()


## Called by Game when the tutorial match is over (after the victory sequence).
func on_match_end(won: bool) -> void:
	if won and step >= JOUST_STEP:  # jousting reached: a win is the real thing
		_show_complete()
	elif won:  # won before learning to flap and dash: a fresh dummy, carry on
		game.start_match()
	else:
		if OS.get_cmdline_user_args().has("--tutorialbot"):
			print("TUTORIAL lost, restarting at step %d" % (step + 1))
		_note = "Try again!" if Kit.weapon != SimStep.WEAPON_LANCE else "Try again! Stay higher than them."
		_refresh()
		game.start_match()


func _show_complete() -> void:
	if OS.get_cmdline_user_args().has("--tutorialbot"):
		print("TUTORIAL complete")
	_complete = true
	mark_done()
	_panel.visible = false
	_skip.visible = false
	_end = PanelContainer.new()
	_end.position = Vector2(170, 200)
	_end.custom_minimum_size = Vector2(300, 0)
	add_child(_end)
	var v := VBoxContainer.new()
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	_end.add_child(v)
	var t := Label.new()
	t.text = "YOU'RE READY!"
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	t.add_theme_font_size_override("font_size", 20)
	t.add_theme_color_override("font_color", UiStyle.GOLD)
	v.add_child(t)
	var l := Label.new()
	l.text = "Practise against a bot, or find\nan opponent in Quick Match."
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", 11)
	v.add_child(l)
	var b := Button.new()
	b.text = "Let's go!"
	UiStyle.hero_button(b)
	b.add_theme_font_size_override("font_size", 16)
	b.pressed.connect(_finish)
	v.add_child(b)


func _finish() -> void:
	mark_done()
	finished.emit()


## The ability button appears from the ABILITY step on (one new thing at a time).
func ability_unlocked() -> bool:
	return _complete or step >= ABILITY_STEP


## True if a touch at `pos` hits the tutorial's own buttons (it must not flap).
func blocks(pos: Vector2) -> bool:
	if _skip.visible and _skip.get_global_rect().grow(4).has_point(pos):
		return true
	return _end != null and _end.get_global_rect().has_point(pos)


func _refresh() -> void:
	var st: Dictionary = STEPS[step]
	var touch := OS.has_feature("mobile") or DisplayServer.is_touchscreen_available()
	_title.text = ("NICE!" if _done_ticks >= 0 else "%d/%d   %s" % [step + 1, STEPS.size(), st["title"]])
	var body: String = st["touch"] if touch else st["keys"]
	var chakram := game != null and game.state != null and game.state.riders[0].weapon == SimStep.WEAPON_CHAKRAM
	if chakram and _done_ticks < 0 and CHAKRAM_TITLES.has(st["id"]):
		_title.text = "%d/%d   %s" % [step + 1, STEPS.size(), CHAKRAM_TITLES[st["id"]]]
	if chakram and CHAKRAM_TEXT.has(st["id"]):
		body = CHAKRAM_TEXT[st["id"]][0 if touch else 1]
	elif st["id"] == "joust" and game != null and game.state != null and game.state.riders[0].weapon != SimStep.WEAPON_LANCE:
		var wn := "AXE" if game.state.riders[0].weapon == SimStep.WEAPON_AXE else "SWORD"
		body = ("Your %s only hits while you SWING!\nGet close, then swipe into the orange rider." if touch
			else "Your %s only hits while you SWING!\nGet close, then dash (Shift+A/D) into the orange rider.") % wn
	if _note != "":
		body = _note + "\n" + body
	_text.text = body


func _draw() -> void:
	if _complete or game == null or game.is_over():
		return
	var st: Dictionary = STEPS[step]
	var t := Time.get_ticks_msec() / 1000.0
	# Progress pips under the panel.
	var goal := int(st["goal"])
	if goal > 1:
		var y := _panel.position.y + _panel.size.y + 8.0
		for i in goal:
			var c := Vector2(W * 0.5 + (i - (goal - 1) * 0.5) * 14.0, y)
			draw_circle(c, 4.0, Color(0, 0, 0, 0.6))
			draw_circle(c, 3.0, UiStyle.GOLD if i < count else Color(1, 1, 1, 0.25))
	if _done_ticks >= 0:
		return
	match st["id"]:
		"flap":  # two pulsing tap targets, left and right
			for side in [-1, 1]:
				var c := Vector2(W * 0.5 + side * 170.0, 250.0)
				var k := fposmod(t * 1.2 + (0.5 if side > 0 else 0.0), 1.0)
				draw_circle(c, 14.0 + k * 22.0, Color(1, 1, 1, 0.25 * (1.0 - k)))
				draw_circle(c, 12.0, Color(1, 1, 1, 0.18))
				draw_arc(c, 12.0, 0, TAU, 24, Color(1, 1, 1, 0.7), 2.0)
				var font := get_theme_default_font()
				draw_string(font, c + Vector2(-30, 30), "TAP", HORIZONTAL_ALIGNMENT_CENTER, 60, 11, Color(1, 1, 1, 0.8))
				var a := c + Vector2(side * 26.0, 0)
				draw_line(a, a + Vector2(side * 16.0, 0), Color(1, 1, 1, 0.7), 2.0)
				draw_line(a + Vector2(side * 16.0, 0), a + Vector2(side * 10.0, -5.0), Color(1, 1, 1, 0.7), 2.0)
				draw_line(a + Vector2(side * 16.0, 0), a + Vector2(side * 10.0, 5.0), Color(1, 1, 1, 0.7), 2.0)
		"dash":  # a finger swiping sideways, then the other way
			var k := fposmod(t * 0.9, 1.0)
			var dir := 1.0 if fposmod(t * 0.45, 1.0) < 0.5 else -1.0
			var x0 := W * 0.5 - dir * 70.0
			var p := Vector2(x0 + dir * 140.0 * _ease(k), 250.0)
			for i in 6:
				var q := p - Vector2(dir * i * 9.0, 0)
				draw_circle(q, 6.0 - i, Color(1, 1, 1, 0.3 * (1.0 - i / 6.0) * (1.0 - k)))
			draw_circle(p, 9.0, Color(1, 1, 1, 0.75 * (1.0 - k * 0.6)))
			draw_string(get_theme_default_font(), Vector2(W * 0.5 - 40, 280), "SWIPE", HORIZONTAL_ALIGNMENT_CENTER, 80, 11, Color(1, 1, 1, 0.8))
		"updown":  # a finger swiping up, then down
			var k := fposmod(t * 0.9, 1.0)
			var dir := 1.0 if fposmod(t * 0.45, 1.0) < 0.5 else -1.0
			var p := Vector2(W * 0.5, 230.0 - dir * 40.0 + dir * 80.0 * _ease(k))
			for i in 6:
				var q := p - Vector2(0, dir * i * 9.0)
				draw_circle(q, 6.0 - i, Color(1, 1, 1, 0.3 * (1.0 - i / 6.0) * (1.0 - k)))
			draw_circle(p, 9.0, Color(1, 1, 1, 0.75 * (1.0 - k * 0.6)))
			draw_string(get_theme_default_font(), Vector2(W * 0.5 + 20, 236), "SWIPE", HORIZONTAL_ALIGNMENT_LEFT, 80, 11, Color(1, 1, 1, 0.8))
		"ability":  # a frame pulsing round the button
			var k := fposmod(t * 1.2, 1.0)
			draw_rect(Game.ABILITY_BTN_RECT.grow(4.0 + k * 14.0), Color(1, 0.85, 0.3, 0.8 * (1.0 - k)), false, 3.0)
		"joust", "finish":  # a bouncing arrow over the target
			var op := game.render_pos(1) + Vector2(0, -34.0 - 4.0 * absf(sin(t * 5.0)))
			var col := Color(1.0, 0.55, 0.18)
			draw_colored_polygon(PackedVector2Array([op + Vector2(-7, -8), op + Vector2(7, -8), op]), col)
			draw_polyline(PackedVector2Array([op + Vector2(-7, -8), op + Vector2(7, -8), op, op + Vector2(-7, -8)]), Color(0, 0, 0), 1.0)
		"lava":  # the floor glows
			var a := 0.18 + 0.12 * sin(t * 5.0)
			draw_rect(Rect2(0, 318, W, 42), Color(1.0, 0.35, 0.1, a))


static func _ease(k: float) -> float:
	return k * k * (3.0 - 2.0 * k)


func _process(_d: float) -> void:
	if not _complete:
		_panel.visible = not game.is_over()  # out of the way of the victory sequence
		queue_redraw()
