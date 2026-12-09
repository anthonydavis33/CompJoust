class_name FxView
extends Node2D
## Short-lived effects driven purely by the event ticks stored in state.

const PX := 1.0 / SimConst.SUB

var game: Game


func _draw() -> void:
	var s := game.state
	var last := s.tick - 1
	for p in 2:
		var r := s.riders[p]
		var pos := game.render_pos(p)
		# Ceiling bounce: flash bar + downward sparks at the impact point.
		var age := last - r.ev_ceiling
		if r.ev_ceiling >= 0 and age < 14:
			var k := 1.0 - age / 14.0
			draw_rect(Rect2(pos.x - 24, 0, 48, 3), Color(1, 1, 1, k))
			for i in 7:
				var ang := PI * (0.15 + 0.7 * i / 6.0)
				var d := Vector2(cos(ang), sin(ang))
				draw_line(Vector2(pos.x, 2) + d * age * 1.2, Vector2(pos.x, 2) + d * (age * 1.2 + 8 * k),
					Color(1, 0.95, 0.6, k), 1.5)
		# Hit: expanding white ring on the loser.
		age = last - r.ev_hit
		if r.ev_hit >= 0 and age < 18:
			var k2 := 1.0 - age / 18.0
			draw_arc(pos, 6.0 + age * 2.0, 0, TAU, 20, Color(1, 1, 1, k2), 2.0)
		# Lava splash.
		age = last - r.ev_lava
		if r.ev_lava >= 0 and age < 30:
			var k3 := 1.0 - age / 30.0
			var bx := r.death_x * PX
			var ly := s.lava_y * PX
			for i in 6:
				var dx := (i - 2.5) * 5.0
				var h := (age * (2.4 - 0.1 * age)) * (1.0 - absf(dx) / 20.0) * 4.0
				draw_circle(Vector2(bx + dx * (1 + age * 0.08), ly - maxf(h, 0.0)), 2.0, Color(1, 0.6, 0.1, k3))
		# Dash streaks.
		if r.dash_ticks > 0:
			for i in 3:
				var y := pos.y - 6 + i * 6
				draw_line(Vector2(pos.x - r.dash_dir * 14, y), Vector2(pos.x - r.dash_dir * 30, y),
					Color(1, 1, 1, 0.6), 1.0)
		# Respawn shimmer.
		age = last - r.ev_respawn
		if r.ev_respawn >= 0 and age < 20:
			draw_arc(pos, 20.0 - age, 0, TAU, 20, Color(0.6, 0.9, 1, 1.0 - age / 20.0), 1.5)
	# Equal-height clash spark between the riders.
	var bage := last - s.ev_bounce
	if s.ev_bounce >= 0 and bage < 10:
		var a := game.render_pos(0)
		var b := game.render_pos(1)
		if a.distance_to(b) < 80.0:
			var mid := (a + b) * 0.5
			var k4 := 1.0 - bage / 10.0
			for i in 8:
				var ang := TAU * i / 8.0
				draw_line(mid, mid + Vector2(cos(ang), sin(ang)) * (4 + bage * 1.5), Color(1, 1, 0.5, k4), 1.5)
