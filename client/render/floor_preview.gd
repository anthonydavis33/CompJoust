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
	# Reaching (from the left, then the right) and holding, with a stand-in rider box.
	var stages := [[110.0, -1, 0.15, false], [250.0, -1, 0.6, false], [390.0, 1, 1.0, false], [530.0, 1, 1.0, true]]
	for st in stages:
		var feet := Vector2(st[0], Y - 34.0)
		var base := Vector2(st[0] + st[1] * 26.0, Y + 4.0)
		if st[3]:
			var hp := DeathFloor.hold_points(Vector2(st[0], Y - 50.0), 32.0, st[1], Y)
			DeathFloor.draw_arm(self, hp[2], hp[1], false, 1.0, false)
		else:
			DeathFloor.draw_arm(self, base, base.lerp(feet, 0.2 + 0.8 * st[2]), false, st[2])
	DeathFloor.draw_floor(self, Y, _time, 640, 360)
	DeathFloor.draw_zone_line(self, Y - 40.0, 640)
	for st in stages:
		DeathFloor.draw_ripples(self, st[0] + st[1] * 26.0, Y, st[2])
		draw_rect(Rect2(st[0] - 12, Y - 66, 24, 32), Color(0.5, 0.6, 0.9, 0.5))  # rider stand-in
	var hp := DeathFloor.hold_points(Vector2(530, Y - 50), 32.0, 1, Y)
	DeathFloor.draw_fist(self, hp[0], hp[1])
