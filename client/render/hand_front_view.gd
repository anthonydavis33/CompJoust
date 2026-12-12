class_name HandFrontView
extends Control
## The death floor's hands in front of the riders (arm, back of the hand, thumb, open
## fingers, wrist wrap), clipped at the floor surface so nothing shows under it. The fingers
## folded round behind a rider are drawn by ArenaView, under the riders. State: ArenaView.

var arena: ArenaView


func _ready() -> void:
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _draw() -> void:
	for p in 2:
		if arena.arm_on[p]:
			DeathFloor.draw_limb(self, arena.arm_base[p], arena.arm_tip[p], arena.arm_fold[p], arena.arm_f[p], DeathFloor.FRONT, arena.arm_side[p])
