class_name CosmeticsScreen
extends VBoxContainer
## Loadout picker: P1 and P2 rider/effect slots with a live preview, plus the arena.
## Selections save to user://loadout.cfg immediately (Cosmetics.select).

signal back_requested

const PREVIEW_SCALE := 1.6  ## 32 px riders: fits helmet plume to hooves in the box
const CYCLE := ["ground", "flap", "fall", "flap", "dash", "hit"]  ## preview pose loop

var tunables: SimTunables
var players: Array = [0, 1]  ## which loadouts to show ([0] = the Profile screen: just yours)
var extra_buttons: Array = []  ## [[text, Callable]] added above Back
var header: Control = null  ## optional, placed at the top of the arena column (the name field)
var _previews: Array[RiderView] = []
var _states: Array[RiderState] = []
var _tick := 0
var _time := 0.0
var _bg_thumb: TextureRect
var _show_lives := 3
var _showcase: RiderShowcase  ## single-player screens (Profile): the big preview stage


func _ready() -> void:
	Cosmetics.ensure_loaded()
	add_theme_constant_override("separation", 2)
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 14)
	add_child(cols)
	for p in players:
		cols.add_child(_player_column(p))
	if players.size() == 1:
		cols.add_child(_showcase_column(players[0]))
	var arena_col := _arena_column()
	cols.add_child(arena_col)
	# Buttons live under the arena column: the player columns use the full height.
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0, 4)
	arena_col.add_child(spacer)
	var bottom := VBoxContainer.new()
	bottom.add_theme_constant_override("separation", 6)
	arena_col.add_child(bottom)
	if _showcase == null:  # single-player screens have it with the preview buttons
		var armor := _armor_button("Preview: ")
		armor.custom_minimum_size = Vector2(0, 24)
		bottom.add_child(armor)
	for eb in extra_buttons:
		var x := Button.new()
		x.text = eb[0]
		x.custom_minimum_size = Vector2(0, 24)
		x.add_theme_font_size_override("font_size", 9)
		x.pressed.connect(eb[1])
		bottom.add_child(x)
	var back := Button.new()
	back.text = "Back"
	back.custom_minimum_size = Vector2(0, 24)
	back.add_theme_font_size_override("font_size", 9)
	back.pressed.connect(func() -> void: back_requested.emit())
	bottom.add_child(back)
	if not Cosmetics.has_rider_art():
		var warn := Label.new()
		warn.text = "No rider art installed (art/cosmetics/catalog.json) - showing placeholders."
		warn.add_theme_font_size_override("font_size", 9)
		add_child(warn)


func _player_column(p: int) -> Control:
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 1)
	var title := Label.new()
	title.text = "Your rider" if players.size() == 1 else "Player %d" % (p + 1)
	title.add_theme_color_override("font_color", RiderView.COLORS[p])
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(title)
	if players.size() == 1:  # the showcase column is the preview
		for slot in Cosmetics.RIDER_SLOTS:
			col.add_child(_slot_row(p, slot))
		return col
	# Preview: a RiderView scaled up inside a fixed-size box.
	var box := Control.new()
	box.custom_minimum_size = Vector2(170, 78)
	box.clip_contents = true
	col.add_child(box)
	var holder := Node2D.new()
	holder.position = Vector2(82, 50)
	holder.scale = Vector2(PREVIEW_SCALE, PREVIEW_SCALE)
	box.add_child(holder)
	var v := RiderView.new()
	v.player = p
	holder.add_child(v)
	_previews.append(v)
	var rs := RiderState.new()
	rs.facing = 1
	Kit.ensure_loaded()
	rs.weapon = Kit.weapon
	_states.append(rs)
	# Under the preview the rows don't all fit: they scroll (drag or wheel).
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = Vector2(0, 218)
	col.add_child(scroll)
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 1)
	scroll.add_child(rows)
	for slot in Cosmetics.RIDER_SLOTS:
		rows.add_child(_slot_row(p, slot))
	return col


## Big preview: the rider flies around with its trail and plays its effects; a button per
## effect plays it on demand.
func _showcase_column(p: int) -> Control:
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 2)
	var title := Label.new()
	title.text = "Preview"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(title)
	var frame := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.13, 0.13, 0.2)
	sb.set_corner_radius_all(4)
	frame.add_theme_stylebox_override("panel", sb)
	col.add_child(frame)
	_showcase = RiderShowcase.new()
	_showcase.player = p
	_showcase.tunables = tunables
	_showcase.custom_minimum_size = Vector2(200, 132)
	frame.add_child(_showcase)
	var cap := Label.new()
	cap.add_theme_font_size_override("font_size", 9)
	cap.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(cap)
	_showcase.caption = cap
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 3)
	grid.add_theme_constant_override("v_separation", 3)
	col.add_child(grid)
	for a in RiderShowcase.ACTIONS:
		var b := Button.new()
		b.text = RiderShowcase.LABELS[a]
		b.custom_minimum_size = Vector2(64, 20)
		b.add_theme_font_size_override("font_size", 9)
		b.focus_mode = Control.FOCUS_NONE
		b.pressed.connect(_showcase.play.bind(a))
		grid.add_child(b)
	var armor := _armor_button("")
	armor.custom_minimum_size = Vector2(64, 20)
	armor.focus_mode = Control.FOCUS_NONE
	grid.add_child(armor)
	return col


## Cycles the previewed armor: full -> helmet only -> none (what the life display shows).
func _armor_button(prefix: String) -> Button:
	var names := ["", "No armor", "Helmet only", "Full armor"]
	var b := Button.new()
	b.text = prefix + names[_show_lives]
	b.add_theme_font_size_override("font_size", 9)
	b.pressed.connect(func() -> void:
		_show_lives = 3 if _show_lives == 1 else _show_lives - 1
		b.text = prefix + names[_show_lives])
	return b


func _arena_column() -> Control:
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 1)
	if header != null:
		col.add_child(header)
	var title := Label.new()
	title.text = "Arena"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(title)
	_bg_thumb = TextureRect.new()
	_bg_thumb.custom_minimum_size = Vector2(150, 84)
	_bg_thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_bg_thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	col.add_child(_bg_thumb)
	for slot in Cosmetics.ARENA_SLOTS:
		col.add_child(_slot_row(-1, slot))
	_refresh_thumb()
	return col


## Browsing a weapon's skins: the previews hold that weapon.
func _hold(slot: String) -> void:
	var w: int = {"lance": SimStep.WEAPON_LANCE, "axe": SimStep.WEAPON_AXE, "chakram": SimStep.WEAPON_CHAKRAM}.get(slot, -1)
	if w < 0:
		return
	for r in _states:
		r.weapon = w
	if _showcase != null:
		_showcase.weapon = w


func _slot_row(p: int, slot: String) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 2)
	var lbl := Label.new()
	lbl.text = Cosmetics.SLOT_LABELS[slot]
	lbl.custom_minimum_size = Vector2(52, 0)
	lbl.add_theme_font_size_override("font_size", 9)
	row.add_child(lbl)
	var name_lbl := Label.new()
	_show_item(name_lbl, Cosmetics.item(p, slot))
	name_lbl.custom_minimum_size = Vector2(76, 0)
	name_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_lbl.add_theme_font_size_override("font_size", 9)
	var empty := Cosmetics.items(slot).size() < 2
	for step in [-1, 1]:
		var b := Button.new()
		b.text = "<" if step < 0 else ">"
		b.custom_minimum_size = Vector2(18, 15)
		b.add_theme_font_size_override("font_size", 9)
		b.disabled = empty
		b.focus_mode = Control.FOCUS_NONE
		b.pressed.connect(func() -> void:
			_show_item(name_lbl, Cosmetics.cycle(p, slot, step))
			_hold(slot)
			if p < 0:
				_refresh_thumb())
		row.add_child(b)
		if step < 0:
			row.add_child(name_lbl)
	return row


## Item name; premium items get a star and gold text.
static func _show_item(lbl: Label, it: Dictionary) -> void:
	var premium: bool = it.get("premium", false)
	lbl.text = ("★ " if premium else "") + String(it.get("name", "(none)"))
	if premium:
		lbl.add_theme_color_override("font_color", Color(1.0, 0.82, 0.3))
	else:
		lbl.remove_theme_color_override("font_color")


func _refresh_thumb() -> void:
	if _bg_thumb != null:
		_bg_thumb.texture = Cosmetics.tex(Cosmetics.item(-1, "background"), "background.png")


func _process(delta: float) -> void:
	_time += delta
	_tick += 1
	if _showcase != null:
		_showcase.show_lives = _show_lives
	var pose: String = CYCLE[int(_time / 0.6) % CYCLE.size()]
	for i in _previews.size():
		var r := _states[i]
		r.lives = _show_lives
		r.grounded = 1 if pose == "ground" else 0
		r.dash_ticks = 4 if pose == "dash" else 0
		r.vy = 100
		r.ev_flap = _tick - 2 if pose == "flap" else -1
		r.ev_hit = _tick - 2 if pose == "hit" else -1
		r.invuln = 0
		_previews[i].show_frame(r, _tick, tunables)
