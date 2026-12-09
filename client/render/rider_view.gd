class_name RiderView
extends Node2D
## Draws one rider centred on its hitbox centre. Placeholder shapes for now; give it
## a RiderSkin to swap in sprites (one per state + armor/helmet layers).

const COLORS := [Color(0.30, 0.62, 1.0), Color(1.0, 0.55, 0.18)]
const LANCE_CORE := Color(1, 1, 1)
const LANCE_EDGE := Color(0, 0, 0)

var player := 0
var skin: RiderSkin = null

var _r: RiderState
var _tick := 0
var _t: SimTunables
var _base: Sprite2D
var _armor: Sprite2D
var _helmet: Sprite2D


func _ready() -> void:
	_base = Sprite2D.new()
	_armor = Sprite2D.new()
	_helmet = Sprite2D.new()
	for s in [_base, _armor, _helmet]:
		s.visible = false
		s.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		add_child(s)


func show_frame(r: RiderState, tick: int, t: SimTunables) -> void:
	_r = r
	_tick = tick
	_t = t
	var flashing := r.invuln > 0 and (tick / 4) % 2 == 0
	modulate = Color(1, 1, 1, 0.3 if flashing else 1.0)
	var st := visual_state(r, tick)
	var use_sprites := skin != null and skin.has_state(st)
	_base.visible = use_sprites
	_armor.visible = use_sprites and skin.armor != null and r.lives >= 3
	_helmet.visible = use_sprites and skin.helmet != null and r.lives >= 2
	if use_sprites:
		_base.texture = skin.states[st]
		_armor.texture = skin.armor
		_helmet.texture = skin.helmet
		for s in [_base, _armor, _helmet]:
			s.flip_h = r.facing < 0
	queue_redraw()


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


func _draw() -> void:
	if _r == null:
		return
	var f := float(_r.facing)
	var hw := _t.rider_w / 512.0
	var hh := _t.rider_h / 512.0
	var st := visual_state(_r, _tick)
	var col: Color = COLORS[player]
	if st == "dead":
		col = Color(0.35, 0.35, 0.35)
	var use_sprites := skin != null and skin.has_state(st)

	if not use_sprites:
		# Mount body (lower half of the hitbox) + head + legs.
		draw_rect(Rect2(-hw, 0, hw * 2, hh - 3), col.darkened(0.25))
		draw_rect(Rect2(f * (hw - 2) - 3, -5, 6, 6), col.darkened(0.25))
		draw_rect(Rect2(f * (hw + 1) - (0.0 if f > 0 else 3.0), -3, 3, 2), Color(1, 0.8, 0.2))  # beak
		draw_line(Vector2(-3, hh - 3), Vector2(-3, hh), col.darkened(0.5), 1.5)
		draw_line(Vector2(3, hh - 3), Vector2(3, hh), col.darkened(0.5), 1.5)
		# Wing: up on a fresh flap, down otherwise.
		var wing_up := st == "flap" or st == "dash"
		var wy := -9.0 if wing_up else 8.0
		draw_colored_polygon(PackedVector2Array([
			Vector2(-f * 6, 1), Vector2(f * 3, 1), Vector2(-f * 3, wy)]), col.lightened(0.2))
		# Rider torso, armor outline, helmet.
		var torso := Rect2(-3.5, -hh, 7, hh)
		draw_rect(torso, col.lightened(0.35))
		if _r.lives >= 3:
			draw_rect(torso, Color(0.85, 0.88, 0.95), false, 1.0)
		if _r.lives >= 2:
			draw_rect(Rect2(-4.5, -hh - 3, 9, 4), Color(0.75, 0.78, 0.85))
		else:
			draw_rect(Rect2(-3, -hh - 3, 6, 4), Color(0.95, 0.8, 0.65))  # bare head

	# Lance: identical for every skin. Tip sits exactly at the sim's lance-tip height.
	var tip_y := _t.lance_tip_offset_y / float(SimConst.SUB)
	var a := Vector2(-f * 3, tip_y + 1.5)
	var b := Vector2(f * (hw + 6), tip_y)
	draw_line(a, b, LANCE_EDGE, 3.0)
	draw_line(a, b, LANCE_CORE, 1.4)
	draw_circle(b, 1.3, LANCE_CORE)
