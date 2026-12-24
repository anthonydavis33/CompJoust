class_name HomeScreen
extends Control
## The app's home: a bottom tab bar (Home, Profile, Replays, Settings) round a content
## area. The Home tab shows your rider big in the middle over your arena's background,
## and a game-mode picker with one large PLAY button (the usual layout of mobile
## competitive games: Brawl Stars, Clash Royale, Marvel Snap). Other tabs are built into
## `content` by main.gd. Visual and navigation only.

signal events_pressed  ## what the Event is, and practice
signal play_pressed(mode: String)  ## "online", "event" or "bot" (bot level: `bot_level`)
signal tab_selected(tab: String)
signal mail_pressed
signal call_answered(call: Dictionary, yes: bool)  ## to a challenge from a guild member

const TABS := [["home", "HOME"], ["guild", "GUILD"], ["profile", "PROFILE"], ["replays", "REPLAYS"], ["settings", "SETTINGS"]]
const TOP_H := 30.0
const TAB_H := 36.0
const MENU_CFG := "user://menu.cfg"
## Modes on the picker: [id, title, subtitle, enabled].
const MODES := [
	["online", "QUICK MATCH", "Online 1v1, casual", true],
	["event", "EVENT", "", true],
	["ranked", "RANKED", "Coming soon", false],
	["bot", "VS BOTS", "Practice offline", true],
]
const HERO_SCALE := 3.0  ## the rider at 3x: the highest-detail view of it outside the intro

var tunables: SimTunables
var bot_level := BotInputSource.MEDIUM
var content: Control  ## where the current tab builds its page
var tab := "home"
var mode := "online"
var unread := -1  ## unread Mail, on the envelope beside your name; -1 = no account, no envelope

var guild := -1  ## 1 = something new in the Guild tab, 0 = nothing; -1 = no account, no tab
var _call: PanelContainer
var _who: Button  ## your name, top left
var _mail: Button
var _mail_glow: Tween
var _tab_buttons := {}
var _bg: TextureRect
var _hero: Node2D
var _view: RiderView
var _r := RiderState.new()
var _tick := 0
var _acc := 0.0
var _mode_buttons := {}
var _level_row: HBoxContainer
var _event_btn: Button  ## in the levels' place, while the Event is picked
var _level_buttons := {}
var _weapon_buttons: Array[Button] = []
var _ability_buttons: Array[Button] = []
var _kit_note: Label


func _ready() -> void:
	size = Vector2(ArenaView.W, ArenaView.H)
	theme = UiStyle.theme()  # (a Window's theme doesn't reach Controls under a CanvasLayer)
	var cf := ConfigFile.new()
	if cf.load(MENU_CFG) == OK:
		mode = str(cf.get_value("menu", "mode", mode))
	Cosmetics.ensure_loaded()
	var dark := ColorRect.new()
	dark.color = UiStyle.NAVY
	dark.size = size
	add_child(dark)
	_bg = TextureRect.new()
	_bg.size = size
	_bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_bg.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_bg.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_bg.texture = Cosmetics.tex(Cosmetics.item(-1, "background"), "background.png")
	add_child(_bg)
	content = Control.new()
	content.position = Vector2(0, TOP_H)
	content.size = Vector2(ArenaView.W, ArenaView.H - TOP_H - TAB_H)
	add_child(content)
	_build_top_bar()
	_build_tab_bar()
	select_tab(tab)


func _build_top_bar() -> void:
	var bar := ColorRect.new()
	bar.color = Color(0.04, 0.05, 0.10, 0.85)
	bar.size = Vector2(ArenaView.W, TOP_H)
	add_child(bar)
	var who := Button.new()
	_who = who
	show_name()
	who.add_theme_font_size_override("font_size", 12)
	who.pressed.connect(func() -> void: select_tab("profile"))
	var row := HBoxContainer.new()
	row.position = Vector2(6, 4)
	row.add_theme_constant_override("separation", 8)
	add_child(row)
	row.add_child(who)
	_mail = Button.new()
	_mail.custom_minimum_size = Vector2(40, 0)
	_mail.pressed.connect(func() -> void: mail_pressed.emit())
	_mail.draw.connect(_draw_mail)
	row.add_child(_mail)
	show_unread(unread)
	var title := Label.new()
	title.text = "FLYING WITH SHARP OBJECTS"
	title.add_theme_font_size_override("font_size", 15)
	title.add_theme_color_override("font_color", UiStyle.GOLD)
	title.add_theme_constant_override("outline_size", 5)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	title.position = Vector2(ArenaView.W - 330, 2)
	title.size = Vector2(320, TOP_H - 4)
	add_child(title)


func show_name() -> void:
	_who.text = "  %s  " % (Profile.player_name if Profile.has_name() else "PLAYER")


func show_unread(n: int) -> void:
	unread = n
	_mail.visible = n >= 0
	if _mail_glow != null:
		_mail_glow.kill()
		_mail_glow = null
	_mail.modulate = Color.WHITE
	for s in ["normal", "hover", "pressed"]:
		_mail.remove_theme_stylebox_override(s)
	if n > 0:  # gold, and gently glowing until it's opened
		for s in ["normal", "hover", "pressed"]:
			_mail.add_theme_stylebox_override(s, UiStyle.box(UiStyle.GOLD, Color(1, 0.95, 0.7)))
		_mail_glow = _mail.create_tween().set_loops()
		_mail_glow.tween_property(_mail, "modulate", Color(0.72, 0.72, 0.72), 0.6)
		_mail_glow.tween_property(_mail, "modulate", Color.WHITE, 0.6)
	_mail.queue_redraw()


## An envelope, with a red number while something is unread.
func _draw_mail() -> void:
	var r := Rect2((_mail.size / 2 - Vector2(10, 7)).round(), Vector2(20, 14))
	var col := Color.WHITE if unread > 0 else UiStyle.TEXT
	_mail.draw_rect(r, col)
	var mid := r.position + Vector2(10, 8)
	_mail.draw_polyline(PackedVector2Array([r.position + Vector2(1, 1), mid, Vector2(r.end.x - 1, r.position.y + 1)]), UiStyle.NAVY, 2.0)
	if unread > 0:
		var c := Vector2(_mail.size.x - 2, 6)
		_mail.draw_circle(c, 9.5, Color.WHITE)
		_mail.draw_circle(c, 8.5, Color(0.88, 0.1, 0.1))
		_mail.draw_string(ThemeDB.fallback_font, c + Vector2(-10, 5), str(unread) if unread < 10 else "9+", HORIZONTAL_ALIGNMENT_CENTER, 20, 12 if unread < 10 else 9, Color.WHITE)


func _build_tab_bar() -> void:
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 0)
	bar.position = Vector2(0, ArenaView.H - TAB_H)
	bar.size = Vector2(ArenaView.W, TAB_H)
	add_child(bar)
	for t in TABS:
		if t[0] == "guild" and guild < 0:
			continue
		var b := Button.new()
		b.text = t[1]
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size = Vector2(0, TAB_H)
		var id: String = t[0]
		b.pressed.connect(func() -> void: select_tab(id))
		bar.add_child(b)
		_tab_buttons[id] = b
	show_guild(guild)


## A gold dot on the Guild tab.
func show_guild(news: int) -> void:
	guild = news
	if not _tab_buttons.has("guild"):
		return
	var b: Button = _tab_buttons["guild"]
	if not b.has_meta("dot"):
		b.set_meta("dot", true)
		b.draw.connect(func() -> void:
			if guild > 0:
				b.draw_circle(Vector2(b.size.x - 22, 12), 6.0, Color.WHITE)
				b.draw_circle(Vector2(b.size.x - 22, 12), 5.0, Color(0.88, 0.1, 0.1)))
	b.queue_redraw()


## "Bold Goose wants a friendly match", on every tab until it's answered or over. null = none.
func show_call(call: Variant) -> void:
	if _call != null:
		_call.queue_free()
		_call = null
	if not call is Dictionary:
		return
	_call = PanelContainer.new()
	_call.add_theme_stylebox_override("panel", UiStyle.box(UiStyle.NAVY, UiStyle.GOLD, 3))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	_call.add_child(row)
	var l := Label.new()
	l.text = "%s wants a friendly match!" % (str(call["name"]) if str(call["name"]) != "" else "Someone in your guild")
	row.add_child(l)
	for a in [["Play", true], ["Not now", false]]:
		var b := Button.new()
		b.text = a[0]
		b.custom_minimum_size = Vector2(80, 30)
		b.pressed.connect(func() -> void: call_answered.emit(call, a[1]))
		row.add_child(b)
	add_child(_call)
	_call.reset_size()
	_call.position = Vector2((ArenaView.W - _call.size.x) / 2, TOP_H + 6)


## Show a tab: Home is built here; the rest by main.gd (tab_selected) into `content`.
func select_tab(id: String) -> void:
	tab = id
	for k in _tab_buttons:
		UiStyle.tab(_tab_buttons[k], k == id)
	for c in content.get_children():
		c.queue_free()
	_hero = null
	_view = null
	_bg.modulate = Color(0.5, 0.5, 0.58) if id == "home" else Color(0.28, 0.28, 0.34)
	if id == "home":
		_build_home()
	tab_selected.emit(id)


# ---------------------------------------------------------------- home tab

func _build_home() -> void:
	var h := content.size.y
	# The stage: a soft spotlight and your rider, hovering.
	_hero = Node2D.new()
	_hero.position = Vector2(262, h * 0.50)
	_hero.draw.connect(_draw_stage)
	content.add_child(_hero)
	_view = RiderView.new()
	_view.player = 0
	_view.scale = Vector2(HERO_SCALE, HERO_SCALE)
	_hero.add_child(_view)
	_r.facing = 1
	_r.lives = 3
	_r.grounded = 0
	_r.vx = 256
	var caption := Label.new()
	var rider: String = Cosmetics.item(0, "rider").get("name", "")
	var mount: String = Cosmetics.item(0, "mount").get("name", "")
	caption.text = ("%s on a %s" % [rider, mount]) if rider != "" and mount != "" else ""
	caption.add_theme_font_size_override("font_size", 12)
	caption.add_theme_color_override("font_color", UiStyle.MUTED)
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	caption.position = Vector2(142, h - 52)
	caption.size = Vector2(280, 16)
	content.add_child(caption)
	var look := Button.new()
	look.text = "Change look"
	look.add_theme_font_size_override("font_size", 11)
	look.position = Vector2(237, h - 34)
	look.size = Vector2(90, 20)
	look.pressed.connect(func() -> void: select_tab("profile"))
	content.add_child(look)

	_build_kit_picker(h)

	# The mode picker and PLAY.
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 5)
	col.position = Vector2(420, 10)
	col.size = Vector2(206, h - 16)
	content.add_child(col)
	var head := Label.new()
	head.text = "GAME MODE"
	head.add_theme_font_size_override("font_size", 11)
	head.add_theme_color_override("font_color", UiStyle.MUTED)
	col.add_child(head)
	for m in MODES:
		var b := Button.new()
		b.text = "%s\n%s" % [m[1], m[2]]
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.custom_minimum_size = Vector2(0, 36)
		b.add_theme_font_size_override("font_size", 11)
		b.disabled = not m[3]
		if not m[3]:
			b.text = "%s   LOCKED\n%s" % [m[1], m[2]]
		var id: String = m[0]
		b.pressed.connect(func() -> void: _set_mode(id))
		col.add_child(b)
		_mode_buttons[id] = b
	_level_row = HBoxContainer.new()
	_level_row.add_theme_constant_override("separation", 4)
	col.add_child(_level_row)
	for lv in [BotInputSource.EASY, BotInputSource.MEDIUM, BotInputSource.HARD]:
		var b := Button.new()
		b.text = BotInputSource.NAMES[lv]
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size = Vector2(0, 24)
		b.add_theme_font_size_override("font_size", 11)
		b.pressed.connect(func() -> void:
			bot_level = lv
			_refresh_modes())
		_level_row.add_child(b)
		_level_buttons[lv] = b
	_event_btn = Button.new()
	_event_btn.text = "All events and practice"
	_event_btn.custom_minimum_size = Vector2(0, 24)
	_event_btn.add_theme_font_size_override("font_size", 11)
	_event_btn.pressed.connect(func() -> void: events_pressed.emit())
	col.add_child(_event_btn)
	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_child(spacer)
	var play := Button.new()
	play.text = "PLAY"
	play.custom_minimum_size = Vector2(0, 56)
	UiStyle.hero_button(play)
	play.pressed.connect(func() -> void: play_pressed.emit(mode))
	col.add_child(play)
	_refresh_modes()


# ---------------------------------------------------------------- kit (weapon + ability)

## Left column: pick your weapon and ability. They change how you play (sim rules), so
## they're on the Home tab, next to PLAY, not in the cosmetics.
func _build_kit_picker(h: float) -> void:
	Kit.ensure_loaded()
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 3)
	col.position = Vector2(8, 8)
	col.size = Vector2(124, h - 12)
	content.add_child(col)
	_weapon_buttons.clear()
	_ability_buttons.clear()
	for group in [["WEAPON", Kit.WEAPONS, Hud.WEAPON_ICONS, _weapon_buttons],
			["ABILITY", Kit.ABILITIES, Hud.ABILITY_ICONS, _ability_buttons]]:
		var head := Label.new()
		head.text = group[0]
		head.add_theme_font_size_override("font_size", 11)
		head.add_theme_color_override("font_color", UiStyle.MUTED)
		col.add_child(head)
		for i in 3:
			var b := Button.new()
			var id: int = SimStep.WEAPONS_OFFERED[i] if group[0] == "WEAPON" else i
			b.text = group[1][id][0]
			b.icon = RiderView.icon(group[2][id])
			b.alignment = HORIZONTAL_ALIGNMENT_LEFT
			b.custom_minimum_size = Vector2(0, 26)
			b.add_theme_font_size_override("font_size", 11)
			b.focus_mode = Control.FOCUS_NONE
			var is_weapon: bool = group[0] == "WEAPON"
			b.pressed.connect(func() -> void:
				if is_weapon:
					Kit.save(id, Kit.ability)
				else:
					Kit.save(Kit.weapon, id)
				Sfx.play("click")
				_refresh_kit())
			col.add_child(b)
			(group[3] as Array).append(b)
	_kit_note = Label.new()
	_kit_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_kit_note.custom_minimum_size = Vector2(124, 0)
	_kit_note.add_theme_font_size_override("font_size", 9)
	_kit_note.add_theme_color_override("font_color", UiStyle.MUTED)
	col.add_child(_kit_note)
	_refresh_kit()


func _refresh_kit() -> void:
	for i in 3:
		UiStyle.chip(_weapon_buttons[i], SimStep.WEAPONS_OFFERED[i] == Kit.weapon)
		UiStyle.chip(_ability_buttons[i], i == Kit.ability)
	_kit_note.text = "%s\n%s" % [Kit.WEAPONS[Kit.weapon][1], Kit.ABILITIES[Kit.ability][1]]
	_r.weapon = Kit.weapon
	_r.ability = Kit.ability


func _set_mode(id: String) -> void:
	mode = id
	var cf := ConfigFile.new()
	cf.load(MENU_CFG)  # keep what others saved there: the finished tutorial, hidden chat
	cf.set_value("menu", "mode", mode)
	cf.save(MENU_CFG)
	_refresh_modes()


func _refresh_modes() -> void:
	for id in _mode_buttons:
		UiStyle.chip(_mode_buttons[id], id == mode)
	_level_row.visible = mode == "bot"
	_event_btn.visible = mode == "event"
	_show_event()
	for lv in _level_buttons:
		UiStyle.chip(_level_buttons[lv], lv == bot_level)


func _show_event() -> void:
	var e: Array = Events.TEXT[Events.now()[0]]
	(_mode_buttons["event"] as Button).text = "EVENT: %s\n%s" % [e[0], e[1]]


func _process(delta: float) -> void:
	if _view == null:
		return
	_acc += delta
	while _acc >= 1.0 / 60.0:
		_acc -= 1.0 / 60.0
		_tick += 1
		if _tick % 60 == 0:
			_show_event()  # the account server may just have told us, or it changed
		if _tick % 40 == 0:  # an easy wing beat, rising a little after each
			_r.ev_flap = _tick + 1
	var since := float(_tick - maxi(_r.ev_flap, 0))
	_r.vy = -200 if since < 10 else 120
	_view.position = Vector2(0, sin(_tick * 0.05) * 3.0).round()
	_view.show_frame(_r, _tick, tunables)
	_hero.queue_redraw()


## A spotlight cone and a glowing disc under the rider.
func _draw_stage() -> void:
	if _hero == null:
		return  # the tab was just left
	var top := Vector2(0, -content.size.y * 0.5)
	var base_y := 16.0 * HERO_SCALE + 10.0
	var cone := PackedVector2Array([top + Vector2(-20, 0), top + Vector2(20, 0), Vector2(110, base_y), Vector2(-110, base_y)])
	_hero.draw_colored_polygon(cone, Color(1.0, 0.92, 0.7, 0.07))
	for k in 4:
		var r := 100.0 - k * 22.0
		_hero.draw_set_transform(Vector2(0, base_y), 0.0, Vector2(1.0, 0.22))
		_hero.draw_circle(Vector2.ZERO, r, Color(1.0, 0.85, 0.5, 0.05 + k * 0.04))
	_hero.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
