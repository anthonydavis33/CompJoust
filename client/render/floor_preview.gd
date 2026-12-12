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
	DeathFloor.draw_floor(self, Y, _time, 640, 360)
	DeathFloor.draw_zone_line(self, Y - 40.0, 640)
	DeathFloor.draw_hand(self, 110, Y, 12.0, false, 0.0)
	DeathFloor.draw_hand(self, 250, Y, 26.0, false, 0.5)
	DeathFloor.draw_hand(self, 390, Y, 40.0, false, 1.0)
	DeathFloor.draw_hand(self, 530, Y, 60.0, true, 1.0)
