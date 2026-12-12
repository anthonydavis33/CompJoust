class_name FloorPreview
extends Node2D
## Dev view (--floorpreview=<background id>): the background's death floor and its hand at
## every stage (reaching, about to grab, the grab), without playing a match into overtime.

const Y := 250.0
var _time := 0.0


func _process(delta: float) -> void:
	_time += delta
	queue_redraw()


func _draw() -> void:
	var bg := Cosmetics.tex(Cosmetics.item(-1, "background"), "background.png")
	if bg != null:
		draw_texture_rect(bg, Rect2(0, 0, 640, 360), false, ArenaView.BG_DIM)
	# Reaching (from the left, then the right), then the 3 closing frames round a rider.
	# The preview has no clip, so it draws the floor last over the arms' roots.
	var stages := [[70.0, -1, 0.15, -1], [170.0, -1, 0.6, -1], [270.0, 1, 1.0, -1], [370.0, 1, 1.0, 1], [470.0, 1, 1.0, 2], [570.0, 1, 1.0, 3]]
	var limbs: Array = []
	for st in stages:
		var feet := Vector2(st[0], Y - 34.0)
		var base := Vector2(st[0] + st[1] * 26.0, Y + 4.0)
		if st[3] < 0:
			limbs.append([base, base.lerp(feet, 0.2 + 0.8 * st[2]), 0, st[2], st[1]])
		else:
			var hp := DeathFloor.hold_points(Vector2(st[0], Y - 50.0), 32.0, st[1], Y)
			limbs.append([hp[2], hp[1], st[3], 1.0, st[1]])
	for l in limbs:
		DeathFloor.draw_limb(self, l[0], l[1], l[2], l[3], DeathFloor.BACK, l[4])
	for st in stages:
		draw_rect(Rect2(st[0] - 16, Y - 66, 32, 32), Color(0.5, 0.6, 0.9, 0.85))  # rider stand-in
	for l in limbs:
		DeathFloor.draw_limb(self, l[0], l[1], l[2], l[3], DeathFloor.FRONT, l[4])
	DeathFloor.draw_floor(self, Y, _time, 640, 360)
	DeathFloor.draw_zone_line(self, Y - 40.0, 640)
	for l in limbs:
		DeathFloor.draw_ripples(self, (l[0] as Vector2).x, Y, l[3])
