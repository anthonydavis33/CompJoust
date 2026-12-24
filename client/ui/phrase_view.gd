class_name PhraseView
extends Node2D
## Ready-made phrases and animated emotes in a match: the button, the choices, the mute switch, and the bubbles by
## each player's name. Online and against a bot. Never touches the sim.
##
## Touches come from Game before they reach the player's controls, not through Godot buttons:
## those only follow the first finger, and in a match the first finger is often flapping.

const SETTINGS_PATH := "user://settings.cfg"  ## shared with Sfx
const SHOW_MS := 3000  ## a bubble's life
const OPEN_MS := 4000  ## the choices close by themselves
const COLS := 3
const CELL := Vector2(104, 34)
const EMOTE_CELL := Vector2(54, 50)  ## two rows of these are as tall as the phrases and the mute switch
const EMOTE_PX := 48  ## one frame; the art is a strip of them
const FRAME_MS := 90
const GAP := 6.0
const PAPER := Color(0.97, 0.97, 1.0)
const MUTE_H := 26.0

var game: Game
var limit := Phrases.new()
var is_open := false
var heard := 0  ## phrases received this match, muted ones too (tests)
var _opened_ms := 0
var _bot_muted := false
var _bot_limit := Phrases.new()
var _bot_next := {}  ## {id, ms}: it answers after a moment, like a person
var _bubbles := [{}, {}]  ## by player: {id, ms}

static var _art: Array[Texture2D] = []  ## held here: a drawn texture nobody holds turns white
static var _enabled := true
static var _loaded := false


## Settings > Phrases in matches. Off: no button, and nothing from the opponent is shown.
static func enabled() -> bool:
	if not _loaded:
		_loaded = true
		var cf := ConfigFile.new()
		if cf.load(SETTINGS_PATH) == OK:
			_enabled = bool(cf.get_value("match", "phrases", true))
	return _enabled


static func set_enabled(on: bool) -> void:
	_loaded = true
	_enabled = on
	var cf := ConfigFile.new()
	cf.load(SETTINGS_PATH)
	cf.set_value("match", "phrases", on)
	cf.save(SETTINGS_PATH)


func new_match() -> void:
	limit.new_round()
	is_open = false
	_bubbles = [{}, {}]


# ---------------------------------------------------------------- sending and receiving

func muted() -> bool:
	return game.net.muted if game.net != null else _bot_muted


func _set_muted(on: bool) -> void:
	if game.net != null:
		game.net.muted = on
	else:
		_bot_muted = on
	if on:
		_bubbles[1 - game.touch_player()] = {}


func say(id: int) -> bool:
	if not shows_button() or not Phrases.valid(id) or not limit.take(Time.get_ticks_msec()):
		return false
	is_open = false
	_bubble(game.touch_player(), id)
	if game.net != null:
		game.net.say(id)
	return true


func hear(id: int) -> void:
	heard += 1
	if enabled() and not muted():
		_bubble(1 - game.touch_player(), id)


func _bubble(p: int, id: int) -> void:
	if id == Phrases.BANNER and not _banner(p) is Dictionary:
		return
	_bubbles[p] = {"id": id, "ms": Time.get_ticks_msec()}


# ---------------------------------------------------------------- layout and touches

func shows_button() -> bool:
	return enabled() and game.mode in ["online", "bot"] and not game.paused \
		and game.net_note == "" and game.opponent_link() != 2


## Top centre, beside the clock: away from both thumbs. Next to the results panel once it's up.
func button_rect() -> Rect2:
	if game.end_panel_shown():
		return Rect2(498, game.end_panel_rect().position.y + 4, 52, 32)
	return Rect2(346, 2, 52, 30)


## The choices: under the button in a fight, below the name cards in the intro, and on the free
## side of the results panel after it.
func menu_rect() -> Rect2:
	var s := Vector2(_phrases_w() + _emote_cols() * (EMOTE_CELL.x + GAP) + GAP, 2 * CELL.y + MUTE_H + 4 * GAP)
	var y := 38.0
	if game.end_panel_shown():
		var pr := game.end_panel_rect()
		y = pr.end.y + 6 if pr.position.y < 100 else pr.position.y - s.y - 6
	elif game.in_intro():
		y = 200.0
	return Rect2(Vector2((640 - s.x) / 2, y), s)


func _phrases_w() -> float:
	return COLS * (CELL.x + GAP)


func _emote_cols() -> int:
	return ceili((_choices().size() - Phrases.LIST.size()) / 2.0)


## Everything we can say, by number. The guild's banner is the last one, so leaving it out moves nothing.
func _choices() -> Array:
	var most := Phrases.EMOTES.size() - (0 if game.net_info.get("cheer", false) else 1)
	return range(Phrases.LIST.size()) + range(Phrases.EMOTE, Phrases.EMOTE + most)


## Phrases on the left, emotes in two rows on the right.
func choice_rect(i: int) -> Rect2:
	var at := menu_rect().position + Vector2(GAP, GAP)
	if Phrases.is_emote(i):
		var k := i - Phrases.EMOTE
		at.x += _phrases_w()
		return Rect2(at + Vector2(k % _emote_cols(), k / _emote_cols()) * (EMOTE_CELL + Vector2(GAP, GAP)), EMOTE_CELL)
	return Rect2(at + Vector2((i % COLS) * (CELL.x + GAP), (i / COLS) * (CELL.y + GAP)), CELL)


func mute_rect() -> Rect2:
	var m := menu_rect()
	return Rect2(m.position.x + GAP, m.end.y - GAP - MUTE_H, _phrases_w() - GAP, MUTE_H)


## A finger went down. True if it was for us (so it must not flap).
func touch(pos: Vector2) -> bool:
	if not shows_button():
		return false
	if button_rect().grow(5.0).has_point(pos):
		is_open = not is_open
		_opened_ms = Time.get_ticks_msec()
		return true
	if not is_open:
		return false
	if not menu_rect().has_point(pos):
		is_open = false  # back to the fight: this touch still flaps
		return false
	_opened_ms = Time.get_ticks_msec()
	if mute_rect().grow(GAP / 2).has_point(pos):
		_set_muted(not muted())
	for i: int in _choices():
		if choice_rect(i).grow(GAP / 2).has_point(pos):
			say(i)
			break
	return true


func _process(_delta: float) -> void:
	if is_open and (not shows_button() or Time.get_ticks_msec() - _opened_ms > OPEN_MS):
		is_open = false
	queue_redraw()


# ---------------------------------------------------------------- the bot

## The bot talks now and then, under the same limit as a player.
func bot_event(what: String) -> void:
	var odds: Array = {
		"start": [0.4, [Phrases.LUCK]],
		"hit_you": [0.25, [Phrases.CLOSE, Phrases.WOW, Phrases.SHOCK]],
		"got_hit": [0.35, [Phrases.HIT, Phrases.OOPS, Phrases.CRY, Phrases.RAGE]],
		"end": [0.6, [Phrases.GAME]],
	}[what]
	if what in ["start", "end"]:
		_bot_limit.new_round()
	if randf() < odds[0]:
		_bot_next = {"id": (odds[1] as Array).pick_random(), "ms": Time.get_ticks_msec() + randi_range(500, 1400)}


func bot_tick() -> void:
	var now := Time.get_ticks_msec()
	if not _bot_next.is_empty() and now >= int(_bot_next["ms"]):
		if _bot_limit.take(now):
			hear(_bot_next["id"])
		_bot_next = {}


# ---------------------------------------------------------------- drawing

func _draw() -> void:
	var font := ThemeDB.fallback_font
	var now := Time.get_ticks_msec()
	for p in 2:
		if not _bubbles[p].is_empty() and now - int(_bubbles[p]["ms"]) < SHOW_MS:
			_draw_bubble(font, p, _bubbles[p]["id"], now - int(_bubbles[p]["ms"]))
	if not shows_button():
		return
	_draw_button(now)
	if is_open:
		_draw_menu(font, now)


func _banner(p: int) -> Variant:
	return game.net_info.get("banner" if p == game.touch_player() else "opponent_banner")


## Under the player's pips and icons; under the name card during the intro. The corners are
## clear of the banner and the results panel.
func _draw_bubble(font: Font, p: int, id: int, age: int) -> void:
	var emote := Phrases.is_emote(id)
	var text: String = "" if emote else Phrases.LIST[id]
	var grow := clampf(age / 120.0, 0.0, 1.0)
	var a := minf(grow, clampf((SHOW_MS - age) / 250.0, 0.0, 1.0))
	var s := Vector2(font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x + 20.0, 24)
	if emote:
		s = Vector2(EMOTE_PX + 8, EMOTE_PX + 8)
	var y := 144.0 if game.in_intro() and IntroView.hides_hud(game.intro_time()) else 46.0
	var r := Rect2(8.0 if p == 0 else 632.0 - s.x, y + 4.0 * (1.0 - grow), s.x, s.y)
	var tip := r.position + Vector2(18.0 if p == 0 else s.x - 18.0, 0)
	var ink: Color = Color(RiderView.COLORS[p].darkened(0.35), a)
	var paper := Color(PAPER, 0.95 * a)
	var sb := UiStyle.box(paper, ink, 2, 8)
	draw_style_box(sb, r)
	draw_colored_polygon(PackedVector2Array([tip + Vector2(-6, 2), tip + Vector2(0, -7), tip + Vector2(6, 2)]), ink)
	draw_colored_polygon(PackedVector2Array([tip + Vector2(-3, 3), tip + Vector2(0, -3), tip + Vector2(3, 3)]), paper)
	if emote:
		_draw_emote(id, r.position + Vector2(4, 4), age, a, p == 1, p)
		return
	draw_string(font, r.position + Vector2(10, 17), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(0.08, 0.08, 0.16, a))


## One frame of an emote, at whole pixels. Player 2's faces the middle of the screen too.
func _draw_emote(id: int, at: Vector2, ms: int, a := 1.0, flip := false, p := 0) -> void:
	if id == Phrases.BANNER:
		# The guild's banner, swinging from its pole.
		draw_set_transform(at + Vector2(EMOTE_PX / 2.0, 2), sin(ms / 160.0) * 0.16)
		GuildBanner.paint(self, _banner(p), Vector2(-16, 0), 32, a)
		draw_set_transform(Vector2.ZERO)
		return
	if _art.is_empty():
		for e: String in Phrases.EMOTES.slice(0, Phrases.BANNER - Phrases.EMOTE):
			_art.append(load("res://art/emotes/%s.png" % e))
	var tex := _art[id - Phrases.EMOTE]
	var i := (ms / FRAME_MS) % (tex.get_width() / EMOTE_PX)
	var s := Vector2(-EMOTE_PX if flip else EMOTE_PX, EMOTE_PX)
	draw_texture_rect_region(tex, Rect2(at.round(), s), Rect2(i * EMOTE_PX, 0, EMOTE_PX, EMOTE_PX), Color(1, 1, 1, a))


## A speech bubble with three dots, which fills again while you wait to speak.
func _draw_button(now: int) -> void:
	var r := button_rect()
	var ready := not limit.used_up() and limit.wait_left(now) <= 0.0
	draw_style_box(UiStyle.box(Color(0.10, 0.11, 0.21, 0.7), UiStyle.GOLD if is_open else UiStyle.EDGE, 2, 7), r)
	var c := r.get_center() + Vector2(0, -1)
	var col := Color(1, 1, 1, 0.95 if ready else 0.35)
	draw_style_box(UiStyle.box(col, col, 0, 5), Rect2(c - Vector2(12, 8), Vector2(24, 15)))
	draw_colored_polygon(PackedVector2Array([c + Vector2(-7, 6), c + Vector2(-7, 12), c + Vector2(0, 6)]), col)
	for i in 3:
		draw_circle(c + Vector2(-6 + i * 6, -0.5), 1.7, UiStyle.NAVY)
	if muted():
		draw_line(c + Vector2(-13, 11), c + Vector2(13, -10), Color(0, 0, 0), 5.0)
		draw_line(c + Vector2(-13, 11), c + Vector2(13, -10), Color(1, 0.35, 0.3), 2.5)
	var left := limit.wait_left(now)
	if left > 0.0 and not limit.used_up():
		draw_rect(Rect2(r.position.x + 5, r.end.y - 5, (r.size.x - 10) * (1.0 - left), 2), UiStyle.GOLD)


func _draw_menu(font: Font, now: int) -> void:
	var ready := not limit.used_up() and limit.wait_left(now) <= 0.0
	draw_style_box(UiStyle.box(Color(0.05, 0.06, 0.12, 0.8), UiStyle.EDGE, 2, 8), menu_rect())
	for i: int in _choices():
		var r := choice_rect(i)
		var emote := Phrases.is_emote(i)
		draw_style_box(UiStyle.box(PAPER.darkened(0.0 if ready else 0.5) if emote else UiStyle.PANEL, UiStyle.GOLD if ready else UiStyle.EDGE, 2, 6), r)
		if emote:
			_draw_emote(i, r.position + Vector2(3, 1), now - _opened_ms, 1.0 if ready else 0.4, false, game.touch_player())
			continue
		draw_string(font, r.position + Vector2(0, 22), Phrases.LIST[i], HORIZONTAL_ALIGNMENT_CENTER, r.size.x, 14,
			Color(UiStyle.TEXT, 1.0 if ready else 0.4))
	var m := mute_rect()
	draw_style_box(UiStyle.box(UiStyle.PANEL, UiStyle.EDGE, 1, 6), m)
	var who := game.player_name(1 - game.touch_player())
	draw_string(font, m.position + Vector2(0, 17), ("Unmute " if muted() else "Mute ") + who,
		HORIZONTAL_ALIGNMENT_CENTER, m.size.x, 12, UiStyle.TEXT)
