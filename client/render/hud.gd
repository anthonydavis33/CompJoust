class_name Hud
extends Node2D
## Timer, phase banners and life tiers (armor, helmet, core).

const COLORS := RiderView.COLORS

var game: Game


func _draw() -> void:
	var s := game.state
	var t := game.tunables
	var font := ThemeDB.fallback_font
	var secs := s.tick / 60
	var label := "%d:%02d" % [secs / 60, secs % 60]
	draw_string(font, Vector2(0, 16), label, HORIZONTAL_ALIGNMENT_CENTER, 640, 14)

	for p in 2:
		_draw_lives(font, p, s.riders[p].lives, t.lives)

	var banner := ""
	var bcol := Color(1, 0.85, 0.3)
	var to_sink := t.normal_ticks - s.tick
	if s.result != MatchState.RESULT_NONE:
		banner = ""
	elif to_sink > 0 and to_sink <= 180:
		banner = "GROUND SINKS IN %d" % ((to_sink + 59) / 60)
	elif s.phase == MatchState.Phase.SINKING:
		banner = "OVERTIME - GET OFF THE GROUND!"
		bcol = Color(1, 0.4, 0.2)
	elif s.phase == MatchState.Phase.OVERTIME and s.tick - (t.normal_ticks + t.sink_ticks) < 120:
		banner = "OVERTIME - BEWARE THE HAND"
		bcol = Color(1, 0.4, 0.2)
	elif s.phase == MatchState.Phase.SUDDEN_DEATH and s.tick - t.sudden_death_tick < 150:
		banner = "SUDDEN DEATH - THE LAVA RISES"
		bcol = Color(1, 0.25, 0.2)
	if banner != "":
		draw_string(font, Vector2(0, 70), banner, HORIZONTAL_ALIGNMENT_CENTER, 640, 18, bcol)

	if game.mode == "replay":
		draw_string(font, Vector2(0, 352), "REPLAY  x%d  (F6 speed)" % game.speed, HORIZONTAL_ALIGNMENT_CENTER, 640, 10, Color(1, 1, 1, 0.7))
	if game.paused:
		draw_string(font, Vector2(0, 100), "PAUSED (F3)  F4 = step", HORIZONTAL_ALIGNMENT_CENTER, 640, 12)


func _draw_lives(font: Font, p: int, lives: int, max_lives: int) -> void:
	var col: Color = COLORS[p]
	var right := p == 1
	var x := 632.0 if right else 8.0
	var tag := "P%d" % (p + 1)
	if right:
		draw_string(font, Vector2(x - 20, 16), tag, HORIZONTAL_ALIGNMENT_RIGHT, 20, 12, col)
	else:
		draw_string(font, Vector2(x, 16), tag, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, col)
	# Pips: armor, helmet, core (left to right for P1, mirrored for P2).
	for k in max_lives:
		var intact := lives > max_lives - 1 - k
		var px := (x - 32 - k * 12) if right else (x + 24 + k * 12)
		var r := Rect2(px - 4 if right else px, 7, 9, 9)
		if intact:
			draw_rect(r, col if k == max_lives - 1 else Color(0.82, 0.85, 0.92))
		draw_rect(r, col, false, 1.0)
