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
var _t: SimTunables
var _layers := {}  ## name -> Sprite2D
var _marks: Node2D
var _has_art := false
var _lance_tip := Vector2.ZERO  ## art px tip pixel of the current lance sprite
var _outline: Node2D
static var _outline_mat: ShaderMaterial


func _ready() -> void:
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
	add_child(_outline)
	for n in ["far_wing", "mount", "rider", "chest", "helmet", "lance", "rider_hand", "chest_hand", "wings"]:  # draw order
		var s := Sprite2D.new()
		s.visible = false
		s.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		s.scale = Vector2(Cosmetics.ART_SCALE, Cosmetics.ART_SCALE)
		add_child(s)
		_layers[n] = s
	(_layers["lance"] as Sprite2D).centered = false
	_marks = Node2D.new()
	_marks.draw.connect(_draw_marks)
	add_child(_marks)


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
	# Lance: sprite's tip pixel lands exactly on the sim lance tip.
	var lance := Cosmetics.item(lp, "lance")
	var ltex := Cosmetics.tex(lance, "lance.png")
	var ls: Sprite2D = _layers["lance"]
	ls.visible = ltex != null
	if ltex != null:
		var tip_px := _vec(lance.get("tip", [ltex.get_width() - 1, ltex.get_height() / 2]))
		_lance_tip = tip_px
		var tip := _tip_point()
		ls.texture = ltex
		ls.flip_h = flip
		var w := float(ltex.get_width())
		var x := tip.x - (tip_px.x + 1.0) * k if not flip else tip.x - (w - 1.0 - tip_px.x) * k
		ls.position = Vector2(x, tip.y - (tip_px.y + 0.5) * k)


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
		var c := s.position if s.centered else s.position + s.texture.get_size() * absf(s.scale.x) * 0.5
		out.append({"tex": s.texture, "center": c, "flip": s.flip_h})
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
	for d in [Vector2(-1, 0), Vector2(1, 0), Vector2(0, -1), Vector2(0, 1),
			Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 1), Vector2(1, 1)]:
		for n in _layers:
			var s: Sprite2D = _layers[n]
			if not s.visible or s.texture == null:
				continue
			var sz := s.texture.get_size()
			var k := s.scale.x
			if s.centered:
				_outline.draw_set_transform(d + s.position, 0.0, Vector2(k * (-1.0 if s.flip_h else 1.0), k))
				_outline.draw_texture(s.texture, -sz * 0.5)
			else:  # lance: top-left anchored, flipped in place
				var o := s.position + Vector2(sz.x * k if s.flip_h else 0.0, 0.0)
				_outline.draw_set_transform(d + o, 0.0, Vector2(k * (-1.0 if s.flip_h else 1.0), k))
				_outline.draw_texture(s.texture, Vector2.ZERO)
	_outline.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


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
	if not (_layers["lance"] as Sprite2D).visible:
		# Placeholder lance: identical for everyone, tip exactly at the sim's lance-tip height.
		var a := Vector2(-f * 3, tip.y + 1.5)
		_marks.draw_line(a, tip, LANCE_EDGE, 3.0)
		_marks.draw_line(a, tip, LANCE_CORE, 1.4)
		_marks.draw_circle(tip, 1.3, LANCE_CORE)
	# Pennant in the player's colour, hanging under the shaft just behind the tip.
	var col: Color = COLORS[player]
	if _r.lives <= 0:
		col = Color(0.5, 0.5, 0.5)
	var x0 := tip.x - f * 5.0
	var x1 := tip.x - f * 10.0
	var y := tip.y + 1.0
	var flutter := 1.0 if (_tick / 6) % 2 == 0 else 0.0
	var tri := PackedVector2Array([Vector2(x0, y), Vector2(x1, y), Vector2(x1 + f * 1.0, y + 4.0 + flutter)])
	_marks.draw_colored_polygon(tri, col)
	_marks.draw_polyline(PackedVector2Array([tri[0], tri[1], tri[2], tri[0]]), Color(0, 0, 0, 0.8), 1.0)
	if _r.dazed > 0 and _r.lives > 0:
		_draw_daze()


## Ceiling daze (sim rule: a dazed rider loses every clash): stars circling the head.
func _draw_daze() -> void:
	var hh := _t.rider_h / 512.0
	var c := Vector2(0, -hh + 3.0)  # around the helmet: a dazed rider is at the screen's top edge
	var fade := 1.0
	for i in 3:
		var a := _tick * 0.25 + TAU * i / 3.0
		var p := c + Vector2(cos(a) * 9.0, sin(a) * 2.5)
		var front := sin(a) > 0.0
		var col := Color(1, 0.92, 0.3, fade * (1.0 if front else 0.6))
		var s := 2.5 if front else 1.5
		_marks.draw_line(p - Vector2(s, 0), p + Vector2(s, 0), Color(0.3, 0.2, 0, fade), 3.0)
		_marks.draw_line(p - Vector2(0, s), p + Vector2(0, s), Color(0.3, 0.2, 0, fade), 3.0)
		_marks.draw_line(p - Vector2(s, 0), p + Vector2(s, 0), col, 1.0)
		_marks.draw_line(p - Vector2(0, s), p + Vector2(0, s), col, 1.0)
