class_name RiderView
extends Node2D
## Draws one rider centred on its hitbox centre from the player's cosmetic loadout:
## far wing (the wing set's sprite, darkened, a little up and back) -> mount (standing body or a
## gallop frame) -> rider -> chest armor (lives >= 3) -> helmet (lives >= 2) -> lance -> the hand
## gripping the lance (rider, then gauntlet) -> near wing -> pennant. The rider, armor and wings
## ride the gallop's per-frame bob (the rider at most RIDER_BOB_MAX art px, so the hand stays
## on the lance, which never moves off the sim's lance tip). An opponent that looks like you gets a red outline (`outline`).
## Falls back to placeholder shapes when no art is installed.
##
## Fairness/readability rules (DESIGN.md "Cosmetics"):
##  * layers are art-only; the hitbox is SimTunables.rider_w/h, never the sprite
##  * the lance sprite's tip pixel is pinned to the sim's lance-tip height
##  * a pennant in the player's colour hangs from every lance, whatever the skin

const COLORS := [Color(0.30, 0.62, 1.0), Color(1.0, 0.55, 0.18)]
const LANCE_CORE := Color(1, 1, 1)
const LANCE_EDGE := Color(0, 0, 0)
## Game px the lance tip reaches past the hitbox edge. Visual only: contact is the hitbox.
## tools/art/gen_cosmetics.py LANCE_REACH must match (the rider's hand is drawn for it).
const LANCE_REACH := 9.0
const OUTLINE_COLOR := Color(0.95, 0.12, 0.12)
## Must match tools/art/gen_cosmetics.py (contact-sheet mirror of this layering).
const FAR_WING_OFFSET := Vector2(-3, -4)  ## art px
const FAR_WING_SHADE := Color(0.55, 0.55, 0.62)
const RIDER_BOB_MAX := 2  ## art px
const FLAP_POSES := ["up", "up", "mid", "down", "down", "mid", "mid", "mid"]  ## per tick after a flap
## Gallop speed: ticks per frame.
const RUN_TICKS_GROUND := 4
const RUN_TICKS_AIR := 5
const RUN_TICKS_DASH := 2
const BODY_TILT := 0.3  ## radians the body leans on an angled dash (the weapon makes up the rest of 45)
const GRIP_X := 1.0  ## game px in front of the centre where the hand holds the weapon
const ARSENAL_DIR := "res://art/arsenal/"
const READY_FLASH := 8  ## ticks the rider flashes when its dash recharges
const READY_GLOW := 0.9  ## how much brighter at the start of that flash
const READY_OUTLINE := 26  ## ticks the yellow "dash ready" outline shows (fades in over 3, out over the last 10)
const READY_COLOR := Color(1.0, 0.86, 0.2)
const READY_OUTLINE_PX := 0.5  ## game px (one art px)
const OUTLINE_SHADER := """
shader_type canvas_item;
uniform vec4 col : source_color;
void fragment() { COLOR = vec4(col.rgb, step(0.03, texture(TEXTURE, UV).a) * col.a); }
"""

var player := 0
## Red 1 px outline around the whole rider: the opponent looks like you (set by ArenaView).
var outline := false
## Optional per-view override of the loadout (the cosmetics screen preview uses it).
var loadout_player := -1

var _r: RiderState
var _tick := 0
var _cd_prev := 0  ## dash_cd last frame: seeing it reach 0 is the "dash ready" moment
var _ready_at := -1000  ## tick the dash last came off cooldown
var _t: SimTunables
var _layers := {}  ## name -> Sprite2D
var _marks: Node2D
var _has_art := false
var _lance_tip := Vector2.ZERO  ## art px tip pixel of the current lance sprite
var _outline: Node2D
var _ready_line: Node2D  ## the yellow "dash ready" outline
var _ready_mat: ShaderMaterial
var _body: Node2D  ## holds the art: tilted on an angled dash, scaled while shrunk
var _fx: Node2D  ## shield bubble, temporary shield, speed lines, axe arc, sword guard
var _weapon_rot := 0.0  ## the held weapon's current rotation (body-local)
static var _outline_mat: ShaderMaterial
static var _arsenal: Dictionary = {}  ## "axe" / "sword" / "chakram" -> {tex, grip}
static var _icons: Dictionary = {}  ## name -> Texture2D


func _ready() -> void:
	_body = Node2D.new()
	add_child(_body)
	_fx = Node2D.new()
	_fx.draw.connect(_draw_fx)
	add_child(_fx)
	_outline = Node2D.new()  # first child: drawn under every layer
	if _outline_mat == null:
		var sh := Shader.new()
		sh.code = OUTLINE_SHADER
		_outline_mat = ShaderMaterial.new()
		_outline_mat.shader = sh
		_outline_mat.set_shader_parameter("col", OUTLINE_COLOR)
	_outline.material = _outline_mat
	_outline.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_outline.draw.connect(_draw_outline)
	_body.add_child(_outline)
	_ready_line = Node2D.new()  # also under every layer; its own material (its alpha fades)
	_ready_mat = ShaderMaterial.new()
	_ready_mat.shader = _outline_mat.shader
	_ready_mat.set_shader_parameter("col", READY_COLOR)
	_ready_line.material = _ready_mat
	_ready_line.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_ready_line.draw.connect(_draw_silhouette.bind(_ready_line, READY_OUTLINE_PX))
	_body.add_child(_ready_line)
	for n in ["far_wing", "mount", "rider", "chest", "helmet", "lance", "rider_hand", "chest_hand", "wings"]:  # draw order
		var s := Sprite2D.new()
		s.visible = false
		s.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		s.scale = Vector2(Cosmetics.ART_SCALE, Cosmetics.ART_SCALE)
		_body.add_child(s)
		_layers[n] = s
	(_layers["lance"] as Sprite2D).centered = false
	_marks = Node2D.new()
	_marks.draw.connect(_draw_marks)
	_body.add_child(_marks)


func _lp() -> int:
	return loadout_player if loadout_player >= 0 else player


func show_frame(r: RiderState, tick: int, t: SimTunables) -> void:
	_r = r
	_tick = tick
	_t = t
	var flashing := r.invuln > 0 and (tick / 4) % 2 == 0
	var st := visual_state(r, tick)
	var tint := Color(1, 1, 1)
	if st == "hit":
		tint = Color(1, 0.55, 0.55)
	elif st == "dead":
		tint = Color(0.45, 0.45, 0.45)
	modulate = Color(tint.r, tint.g, tint.b, 0.3 if flashing else 1.0)
	_has_art = Cosmetics.has_rider_art()
	if _has_art:
		_update_layers(r, st)
	else:
		for s in _layers.values():
			s.visible = false
	queue_redraw()
	_marks.queue_redraw()
	_fx.queue_redraw()
	# Angled dash: the whole rider leans into it. Shrink: the art shrinks with the hitbox.
	_body.rotation = r.facing * r.dash_vy * BODY_TILT if r.dash_ticks > 0 and r.lives > 0 else 0.0
	var k := SimStep.size_pct(r, t) / 100.0
	_body.scale = Vector2(k, k)
	# Dash ready again: the rider flashes, just slightly (a brief brightening).
	if tick < _ready_at:
		_ready_at = -1000  # rewound (replay seek): forget it
	var wait := maxi(r.dash_cd, 1 if r.disc != SimStep.DISC_HELD else 0)  # a chakram must also be back
	if wait == 0 and _cd_prev > 0 and r.lives > 0:
		_ready_at = tick
	_cd_prev = wait
	var age := ready_age()
	var glow := READY_GLOW * (1.0 - age / float(READY_FLASH)) if age >= 0 and age < READY_FLASH else 0.0
	_body.modulate = Color(1.0 + glow, 1.0 + glow, 1.0 + glow)
	var line_a := 0.0
	if age >= 0 and age < READY_OUTLINE:
		line_a = minf(1.0, (age + 1) / 3.0) * minf(1.0, (READY_OUTLINE - age) / 10.0)
	_ready_line.visible = line_a > 0.0 and _has_art and r.lives > 0
	if _ready_line.visible:
		_ready_mat.set_shader_parameter("col", Color(READY_COLOR, line_a))
		_ready_line.queue_redraw()
	_outline.visible = outline and _has_art
	if _outline.visible:
		_outline.queue_redraw()


static func visual_state(r: RiderState, tick: int) -> String:
	var last := tick - 1
	if r.lives <= 0:
		return "dead"
	if r.ev_hit >= 0 and last - r.ev_hit < 12:
		return "hit"
	if r.dash_ticks > 0:
		return "dash"
	if r.grounded != 0:
		return "ground"
	if r.ev_flap >= 0 and last - r.ev_flap < 8:
		return "flap"
	return "rise" if r.vy < 0 else "fall"


## Wing pose (wing-set file name) for a rider: folded on the ground, a wing beat (up, down)
## for 8 ticks after a flap, spread in a glide otherwise.
static func wing_pose(r: RiderState, tick: int, st: String) -> String:
	if st == "ground" or st == "dead":
		return "fold.png"
	var age := tick - 1 - r.ev_flap
	if r.ev_flap >= 0 and age >= 0 and age < FLAP_POSES.size():
		return FLAP_POSES[age] + ".png"
	return "mid.png"


## Mount frame: [file, bob art px]. Standing still: the body; moving on the ground, in the
## air or dashing: the gallop loop (legs keep moving in the air, like a flying horse).
static func mount_frame(mount: Dictionary, r: RiderState, tick: int, st: String) -> Array:
	var n: int = mount.get("run_frames", 0)
	if st == "dash" and mount.has("dash_frame"):  # Void Worm: the mouth opens wide
		return [mount["dash_frame"], 0]
	if n <= 0 or st == "dead" or (st == "ground" and r.vx == 0):
		return ["body.png", 0]
	var per := RUN_TICKS_DASH if st == "dash" else (RUN_TICKS_GROUND if st == "ground" else RUN_TICKS_AIR)
	var i := (tick / per) % n
	var bob: Array = mount.get("bob", [])
	return ["run_%d.png" % i, int(bob[i]) if i < bob.size() else 0]


func _update_layers(r: RiderState, st: String) -> void:
	var lp := _lp()
	var flip := r.facing < 0
	var k := Cosmetics.ART_SCALE
	var mount := Cosmetics.item(lp, "mount")
	var rider := Cosmetics.item(lp, "rider")
	var saddle := _vec(mount.get("saddle_offset", [0, 0]))
	var head := saddle + _vec(rider.get("head_offset", [0, 0]))
	var mf := mount_frame(mount, r, _tick, st)
	var bob := Vector2(0, mf[1])
	var rbob := Vector2(0, clampi(mf[1], -RIDER_BOB_MAX, RIDER_BOB_MAX))
	_set_layer("mount", Cosmetics.tex(mount, mf[0]), Vector2.ZERO, flip, true)
	# Wings: one sprite, drawn as the near wing in front and the far wing behind the mount.
	var wings := Cosmetics.item(lp, "wings")
	var wtex := Cosmetics.tex(wings, wing_pose(r, _tick, st))
	_set_layer("wings", wtex, saddle + bob, flip, true)
	_set_layer("far_wing", wtex, saddle + bob + FAR_WING_OFFSET, flip, true)
	(_layers["far_wing"] as Sprite2D).self_modulate = FAR_WING_SHADE
	_set_layer("rider", Cosmetics.tex(rider, "rider.png"), saddle + rbob, flip, true)
	_set_layer("rider_hand", Cosmetics.tex(rider, "hand.png"), saddle + rbob, flip, true)
	var rmat := CosmeticShaders.material(rider.get("shader", ""))
	_layers["rider"].material = rmat
	_layers["rider_hand"].material = rmat
	var chest := Cosmetics.item(lp, "chest")
	_set_layer("chest", Cosmetics.tex(chest, "chest.png"), head + rbob, flip, r.lives >= 3)
	_set_layer("chest_hand", Cosmetics.tex(chest, "chest_hand.png"), head + rbob, flip, r.lives >= 3)
	var cmat := CosmeticShaders.material(chest.get("shader", ""))
	_layers["chest"].material = cmat
	_layers["chest_hand"].material = cmat
	var helmet := Cosmetics.item(lp, "helmet")
	_set_layer("helmet", Cosmetics.tex(helmet, "helmet.png"), head + rbob, flip, r.lives >= 2)
	_layers["helmet"].material = CosmeticShaders.material(helmet.get("shader", ""))
	# The weapon, held at the hand and rotated about it. At rest the lance's tip pixel lands
	# exactly on the sim's lance tip (fairness rule); the axe and sword use art/arsenal.
	var ls: Sprite2D = _layers["lance"]
	var weap_tex: Texture2D = null
	var pivot := Vector2.ZERO
	var wshader := ""
	if r.weapon == SimStep.WEAPON_LANCE:
		var lance := Cosmetics.item(lp, "lance")
		wshader = lance.get("shader", "")
		weap_tex = Cosmetics.tex(lance, "lance.png")
		if weap_tex != null:
			var tip_px := _vec(lance.get("tip", [weap_tex.get_width() - 1, weap_tex.get_height() / 2]))
			_lance_tip = tip_px
			var reach := _t.rider_w / 512.0 + LANCE_REACH - GRIP_X  # hand to tip, game px
			pivot = Vector2(tip_px.x + 1.0 - reach / k, tip_px.y + 0.5)
	else:
		var wname: String = Hud.WEAPON_ICONS[r.weapon]
		var skin := Cosmetics.item(lp, wname)  # Iron / Bone / Void
		wshader = skin.get("shader", "")
		weap_tex = Cosmetics.tex(skin, wname + ".png")
		if weap_tex != null:
			var g := _vec(skin.get("grip", [0, 0]))
			pivot = g + Vector2(0.5, 0.5)
		else:
			var info := arsenal(wname)
			weap_tex = info.get("tex")
			pivot = info.get("grip", Vector2.ZERO)
	ls.visible = weap_tex != null and r.disc < SimStep.DISC_OUT  # a thrown chakram: FxView draws it
	ls.material = CosmeticShaders.material(wshader)
	if weap_tex != null:
		ls.texture = weap_tex
		ls.flip_h = false
		ls.offset = -pivot
		ls.scale = Vector2(k * r.facing, k)
		ls.position = grip_point()
		_weapon_rot = r.facing * weapon_angle(r, _tick, _t)
		ls.rotation = _weapon_rot


## Ticks since this rider's dash last came off cooldown (-1: not seen yet).
func ready_age() -> int:
	return _tick - _ready_at if _ready_at > -1000 else -1


## The axe / sword art and its grip (art px, the pixel's centre).
static func arsenal(name: String) -> Dictionary:
	if _arsenal.is_empty():
		var meta: Variant = JSON.parse_string(FileAccess.get_file_as_string(ARSENAL_DIR + "arsenal.json"))
		for n in ["axe", "sword", "chakram"]:
			var g: Array = meta[n]["grip"] if meta is Dictionary and meta.has(n) else [0, 0]
			_arsenal[n] = {"tex": load(ARSENAL_DIR + n + ".png"), "grip": Vector2(g[0] + 0.5, g[1] + 0.5)}
	return _arsenal.get(name, {})


## Kept in a static cache: a texture loaded in _draw and dropped is freed and re-uploaded
## every frame, and draws as a white box.
static func icon(name: String) -> Texture2D:
	if not _icons.has(name):
		_icons[name] = load(ARSENAL_DIR + "icon_%s.png" % name) as Texture2D
	return _icons[name]


## The axe swing's progress, 0 (raised behind the head, winding up) to 1 (chopped through),
## `age` ticks after the swing started: it holds for the wind-up, then sweeps fast.
static func axe_sweep(age: float, t: SimTunables) -> float:
	var k := clampf((age - t.axe_windup + 1.0) / 5.0, 0.0, 1.0)
	return 1.0 - (1.0 - k) * (1.0 - k)


## Where the hand holds the weapon (body-local game px, unrotated).
func grip_point() -> Vector2:
	return Vector2(_r.facing * GRIP_X, _t.lance_tip_offset_y / float(SimConst.SUB))


## The weapon's angle in radians for a right-facing rider (+ = clockwise, pointing down).
## The lance points forward (tilted 45 degrees with an angled dash). The sword is raised a
## little at rest and thrusts on a dash. The axe is held up, and on a swing sweeps from
## behind the head down through the front, then comes back up.
static func weapon_angle(r: RiderState, tick: int, t: SimTunables) -> float:
	var age := tick - 1 - r.ev_dash
	var recent := r.ev_dash >= 0 and age >= 0
	var tilt := 0.0
	if r.dash_vy != 0 and recent and age < 14:
		tilt = r.dash_vy * (PI / 4.0 - BODY_TILT)
	match r.weapon:
		SimStep.WEAPON_CHAKRAM:  # held in front; drawn back over the shoulder in the wind-up
			return lerpf(0.0, -2.4, clampf(r.disc_t / float(maxi(1, t.chakram_windup)), 0.0, 1.0)) if r.disc == SimStep.DISC_WINDUP else 0.0
		SimStep.WEAPON_SWORD:
			return tilt if recent and age < 14 else -0.3
		SimStep.WEAPON_AXE:
			var sw := float(maxi(1, t.axe_swing_ticks))
			if recent and age < sw:
				var k := clampf(axe_sweep(age, t), 0.0, 1.0)
				return lerpf(-2.3, 1.0, k) + tilt
			if recent and age < sw + 12.0:
				return lerpf(1.0, -1.0, (age - sw) / 12.0)
			return -1.0
	return tilt


func _set_layer(n: String, tx: Texture2D, art_off: Vector2, flip: bool, show: bool) -> void:
	var s: Sprite2D = _layers[n]
	s.visible = show and tx != null
	if not s.visible:
		return
	s.texture = tx
	s.flip_h = flip
	s.position = Vector2(art_off.x * (-1.0 if flip else 1.0), art_off.y) * Cosmetics.ART_SCALE


## The visible art layers as {tex, center (local, game px), flip} (match-end shatter).
func layer_parts() -> Array:
	var out: Array = []
	if not _has_art:
		return out
	for n in ["far_wing", "mount", "rider", "chest", "helmet", "lance", "rider_hand", "chest_hand", "wings"]:
		var s: Sprite2D = _layers[n]
		if not s.visible or s.texture == null:
			continue
		var c := s.position if s.centered else s.transform * (s.offset + s.texture.get_size() * 0.5)
		out.append({"tex": s.texture, "center": c * _body.scale, "flip": s.flip_h or s.scale.x < 0.0})
	return out


## Draw a flat-tinted copy of the rider's current layers on `ci` at `at` (dash afterimages).
func draw_ghost(ci: CanvasItem, at: Vector2, col: Color) -> void:
	if not _has_art:
		return
	for n in ["far_wing", "mount", "rider", "chest", "helmet", "rider_hand", "chest_hand", "wings"]:
		var s: Sprite2D = _layers[n]
		if not s.visible or s.texture == null:
			continue
		var sz := s.texture.get_size()
		var sx := s.scale.x * (-1.0 if s.flip_h else 1.0)
		ci.draw_set_transform(at + s.position, 0.0, Vector2(sx, s.scale.y))
		ci.draw_texture(s.texture, -sz * 0.5, col)
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## Outline: every visible layer's silhouette, flat red, offset 1 game px in 8 directions.
func _draw_outline() -> void:
	_draw_silhouette(_outline, 1.0)


## Every visible layer's silhouette drawn on `node`, shifted `px` game px in 8 directions:
## with the outline shader, a `px`-wide outline round the whole rider.
func _draw_silhouette(node: Node2D, px: float) -> void:
	for d in [Vector2(-1, 0), Vector2(1, 0), Vector2(0, -1), Vector2(0, 1),
			Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 1), Vector2(1, 1)]:
		for n in _layers:
			var s: Sprite2D = _layers[n]
			if not s.visible or s.texture == null:
				continue
			var sz := s.texture.get_size()
			var sc := Vector2(s.scale.x * (-1.0 if s.flip_h else 1.0), s.scale.y)
			node.draw_set_transform(d * px + s.position, s.rotation, sc)
			node.draw_texture(s.texture, s.offset - (sz * 0.5 if s.centered else Vector2.ZERO))
	node.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## Texture and local centre (game px, relative to the hitbox centre) of an armor piece
## ("chest" / "helmet") for player `lp` facing `facing`. Used by the armor-burst effect.
static func piece_info(lp: int, slot: String, facing: int) -> Dictionary:
	var tex := Cosmetics.tex(Cosmetics.item(lp, slot), slot + ".png")
	if tex == null:
		return {}
	var off := _vec(Cosmetics.item(lp, "mount").get("saddle_offset", [0, 0])) \
		+ _vec(Cosmetics.item(lp, "rider").get("head_offset", [0, 0]))
	var sign := -1.0 if facing < 0 else 1.0
	return {"tex": tex, "center": Vector2(off.x * sign, off.y) * Cosmetics.ART_SCALE, "flip": facing < 0}


static func _vec(a: Variant) -> Vector2:
	if a is Array and a.size() >= 2:
		return Vector2(float(a[0]), float(a[1]))
	return Vector2.ZERO


func _tip_point() -> Vector2:
	var hw := _t.rider_w / 512.0
	return Vector2(float(_r.facing) * (hw + LANCE_REACH), _t.lance_tip_offset_y / float(SimConst.SUB))


func _draw() -> void:
	if _r == null or _has_art:
		return
	# ---- placeholder rider (no art installed)
	var f := float(_r.facing)
	var hw := _t.rider_w / 512.0
	var hh := _t.rider_h / 512.0
	var st := visual_state(_r, _tick)
	var col: Color = COLORS[player]
	draw_rect(Rect2(-hw, 0, hw * 2, hh - 3), col.darkened(0.25))
	draw_rect(Rect2(f * (hw - 2) - 3, -5, 6, 6), col.darkened(0.25))
	draw_rect(Rect2(f * (hw + 1) - (0.0 if f > 0 else 3.0), -3, 3, 2), Color(1, 0.8, 0.2))  # beak
	draw_line(Vector2(-3, hh - 3), Vector2(-3, hh), col.darkened(0.5), 1.5)
	draw_line(Vector2(3, hh - 3), Vector2(3, hh), col.darkened(0.5), 1.5)
	var wing_up := st == "flap" or st == "dash"
	var wy := -9.0 if wing_up else 8.0
	draw_colored_polygon(PackedVector2Array([
		Vector2(-f * 6, 1), Vector2(f * 3, 1), Vector2(-f * 3, wy)]), col.lightened(0.2))
	var torso := Rect2(-3.5, -hh, 7, hh)
	draw_rect(torso, col.lightened(0.35))
	if _r.lives >= 3:
		draw_rect(torso, Color(0.85, 0.88, 0.95), false, 1.0)
	if _r.lives >= 2:
		draw_rect(Rect2(-4.5, -hh - 3, 9, 4), Color(0.75, 0.78, 0.85))
	else:
		draw_rect(Rect2(-3, -hh - 3, 6, 4), Color(0.95, 0.8, 0.65))  # bare head


func _draw_marks() -> void:
	if _r == null:
		return
	var f := float(_r.facing)
	var tip := _tip_point()
	if not (_layers["lance"] as Sprite2D).visible and _r.disc < SimStep.DISC_OUT:
		# Placeholder lance: identical for everyone, tip exactly at the sim's lance-tip height.
		var a := Vector2(-f * 3, tip.y + 1.5)
		_marks.draw_line(a, tip, LANCE_EDGE, 3.0)
		_marks.draw_line(a, tip, LANCE_CORE, 1.4)
		_marks.draw_circle(tip, 1.3, LANCE_CORE)
	if _r.dazed > 0 and _r.lives > 0:
		_draw_daze(Color(1, 0.92, 0.3))
	elif _r.stun > 0 and _r.lives > 0:
		_draw_daze(Color(1, 0.55, 0.2))  # staggered by a parry: orange stars
	# Pennant in the player's colour on every weapon, rotating with it: under the lance's shaft
	# just behind the tip, on the axe's haft below the head, from the sword's pommel.
	var g := grip_point()
	_marks.draw_set_transform(g, _weapon_rot, Vector2.ONE)
	tip -= g
	var col: Color = COLORS[player]
	if _r.lives <= 0:
		col = Color(0.5, 0.5, 0.5)
	var x0 := tip.x - f * 5.0
	var x1 := tip.x - f * 10.0
	if _r.weapon == SimStep.WEAPON_AXE and _has_art:
		x0 = f * 14.0
		x1 = f * 9.0
	elif _r.weapon == SimStep.WEAPON_SWORD and _has_art:
		x0 = -f * 3.0
		x1 = -f * 8.0
	elif _r.weapon == SimStep.WEAPON_CHAKRAM and _has_art:  # from the hand, also while it's thrown
		x0 = -f * 1.0
		x1 = -f * 6.0
	var y := tip.y + 1.0
	var flutter := 1.0 if (_tick / 6) % 2 == 0 else 0.0
	var tri := PackedVector2Array([Vector2(x0, y), Vector2(x1, y), Vector2(x1 + f * 1.0, y + 4.0 + flutter)])
	_marks.draw_colored_polygon(tri, col)
	_marks.draw_polyline(PackedVector2Array([tri[0], tri[1], tri[2], tri[0]]), Color(0, 0, 0, 0.8), 1.0)
	_marks.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## Effects round the rider, not tilted or shrunk with the art (they show sim rules):
## the axe swing's live arc at its true reach, the sword's parry guard, the Shield bubble,
## the temporary shield, speed lines.
func _draw_fx() -> void:
	if _r == null or _r.lives <= 0 or _t == null:
		return
	var f := float(_r.facing)
	var hw := SimStep.half_w(_r, _t) / float(SimConst.SUB)
	var tk := float(_tick)
	var age := _tick - 1 - _r.ev_dash
	# Axe: the half-circle it can hit while the swing is live, and a white smear of the chop.
	if _r.weapon == SimStep.WEAPON_AXE and _r.ev_dash >= 0 and age >= 0 and age < _t.axe_swing_ticks:
		var reach := _t.axe_reach / float(SimConst.SUB)
		var dir := Vector2(f, _r.dash_vy).normalized()
		var base := dir.angle()
		if _r.atk > 0 and _r.atk <= _t.axe_swing_ticks - _t.axe_windup:
			# The live wedge, as the sim tests it: centres within +-half of the swing direction,
			# hitboxes within `reach` of you (drawn at reach + a half body: where a centre can be).
			var half := acos(clampf(_t.axe_arc_cos / 256.0, -1.0, 1.0))
			var far := reach + _t.rider_w / 512.0
			var wedge := PackedVector2Array([Vector2.ZERO])
			for i in 13:
				wedge.append(Vector2.from_angle(base - half + 2.0 * half * i / 12.0) * far)
			_fx.draw_colored_polygon(wedge, Color(1, 1, 1, 0.08))
			_fx.draw_arc(Vector2.ZERO, far, base - half, base + half, 16, Color(1, 1, 1, 0.4), 1.0)
		var sweep := axe_sweep(age, _t)
		var a1 := base + f * lerpf(-2.3, 1.0, sweep)
		var a0 := base + f * lerpf(-2.3, 1.0, maxf(0.0, sweep - 0.6))
		var pts := PackedVector2Array()
		var n := 10
		for i in n + 1:
			pts.append(Vector2.from_angle(lerpf(a0, a1, i / float(n))) * reach)
		for i in range(n, -1, -1):
			pts.append(Vector2.from_angle(lerpf(a0, a1, i / float(n))) * reach * 0.6)
		if sweep > 0.0:
			_fx.draw_colored_polygon(pts, Color(1, 1, 1, 0.5 * (1.0 - age / float(_t.axe_swing_ticks))))
	# Sword: a bright guard in front while the parry is live.
	if _r.weapon == SimStep.WEAPON_SWORD and _r.atk > 0:
		var c := Vector2(f * (hw - 4.0), -4.0)
		var k := _r.atk / float(maxi(1, _t.sword_parry_ticks))
		_fx.draw_arc(c, 13.0, -0.9 if f > 0 else PI - 0.9, 0.9 if f > 0 else PI + 0.9, 12, Color(0.7, 0.95, 1, 0.9 * k), 3.0)
		_fx.draw_arc(c, 13.0, -0.9 if f > 0 else PI - 0.9, 0.9 if f > 0 else PI + 0.9, 12, Color(1, 1, 1, k), 1.0)
	# Shield ability: a bubble round the whole rider (flickers in its last 20 ticks).
	if SimStep.shielded(_r) and (_r.ab_ticks > 20 or (_tick / 3) % 2 == 0):
		var rad := hw * 1.45 + sin(tk * 0.3) * 0.8
		_fx.draw_circle(Vector2.ZERO, rad, Color(0.4, 0.7, 1.0, 0.18))
		_fx.draw_arc(Vector2.ZERO, rad, 0, TAU, 32, Color(0.6, 0.85, 1.0, 0.85), 1.5)
		_fx.draw_arc(Vector2.ZERO, rad - 3.0, -2.4, -1.6, 8, Color(1, 1, 1, 0.7), 1.5)
	# Temporary shield (pickup): two green sparks circling, a faint green ring.
	if _r.ward > 0 and (_r.ward > 90 or (_tick / 4) % 2 == 0):
		var rad := hw + 6.0
		_fx.draw_arc(Vector2.ZERO, rad, 0, TAU, 28, Color(0.35, 0.9, 0.45, 0.4), 1.0)
		for i in 2:
			var p := Vector2.from_angle(tk * 0.12 + PI * i) * rad
			_fx.draw_circle(p, 2.2, Color(0.35, 0.9, 0.45))
			_fx.draw_circle(p, 1.0, Color(0.9, 1, 0.9))
	# Speed boost: streaks trailing behind.
	if _r.speed > 0:
		var back := -signf(_r.vx) if _r.vx != 0 else -f
		for i in 3:
			var y := -8.0 + i * 8.0
			var ph := fposmod(tk * 0.25 + i * 0.37, 1.0)
			var x := back * (hw + 3.0 + ph * 10.0)
			_fx.draw_line(Vector2(x, y), Vector2(x + back * 8.0, y), Color(1, 0.9, 0.3, 0.7 * (1.0 - ph)), 1.5)


## Ceiling daze (sim rule: a dazed rider loses every clash): stars circling the head.
func _draw_daze(star: Color) -> void:
	var hh := _t.rider_h / 512.0
	var c := Vector2(0, -hh + 3.0)  # around the helmet: a dazed rider is at the screen's top edge
	var fade := 1.0
	for i in 3:
		var a := _tick * 0.25 + TAU * i / 3.0
		var p := c + Vector2(cos(a) * 9.0, sin(a) * 2.5)
		var front := sin(a) > 0.0
		var col := Color(star.r, star.g, star.b, fade * (1.0 if front else 0.6))
		var s := 2.5 if front else 1.5
		_marks.draw_line(p - Vector2(s, 0), p + Vector2(s, 0), Color(0.3, 0.2, 0, fade), 3.0)
		_marks.draw_line(p - Vector2(0, s), p + Vector2(0, s), Color(0.3, 0.2, 0, fade), 3.0)
		_marks.draw_line(p - Vector2(s, 0), p + Vector2(s, 0), col, 1.0)
		_marks.draw_line(p - Vector2(0, s), p + Vector2(0, s), col, 1.0)
