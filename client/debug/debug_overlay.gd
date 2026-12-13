class_name DebugOverlay
extends Node2D
## F1. Hitboxes, lance-tip lines, equal-height bands, surfaces, grab zone, tick,
## state hash and per-rider values. Drawn at the same (interpolated) positions as
## the riders; turn interpolation off in the debug menu to see exact tick positions.

const PX := 1.0 / SimConst.SUB
const COLORS := RiderView.COLORS

var game: Game


func _draw() -> void:
	var s := game.state
	var t := game.tunables
	var font := ThemeDB.fallback_font
	var thr := t.equal_height_threshold * PX
	var tips: Array[float] = []

	for p in 2:
		var r := s.riders[p]
		var pos := game.render_pos(p)
		var col: Color = COLORS[p]
		var tip_y := pos.y + (SimStep.lance_tip_y(r, t) - r.y) * PX
		tips.append(tip_y)
		# Equal-height band: if the other rider's tip is inside it, contact = bounce.
		draw_rect(Rect2(0, tip_y - thr, 640, thr * 2), Color(col, 0.10))
		draw_line(Vector2(0, tip_y), Vector2(640, tip_y), Color(col, 0.8), 1.0)
		# Hitbox (+ wrap copy).
		var hw := SimStep.half_w(r, t) * PX
		var hh := SimStep.half_h(r, t) * PX
		var box := Rect2(pos.x - hw, pos.y - hh, hw * 2.0, hh * 2.0)
		for off in [0.0, -640.0, 640.0]:
			draw_rect(Rect2(box.position + Vector2(off, 0), box.size), Color(0, 1, 1), false, 1.0)
		draw_circle(Vector2(pos.x + r.facing * (hw + RiderView.LANCE_REACH), tip_y), 1.5, Color(1, 0, 1))
		var info := "P%d x%.1f y%.1f v(%.2f,%.2f) L%d inv%d dash%d cd%d hand%d%s" % [
			p + 1, r.x * PX, r.y * PX, r.vx * PX, r.vy * PX, r.lives, r.invuln, r.dash_ticks, r.dash_cd,
			r.hand_timer, " G" if r.grounded else ""]
		draw_string(font, Vector2(4, 300 + p * 11), info, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, col)

	var diff := absf(tips[1] - tips[0])
	var verdict := "EQUAL (bounce)" if diff <= thr else ("P1 higher" if tips[0] < tips[1] else "P2 higher")
	var ra := game.state.riders[0]
	var rb := game.state.riders[1]
	var sx := signi(SimConst.wrap_delta(rb.x - ra.x))
	if sx != 0 and SimStep.is_back_hit(ra, rb, sx, t):
		# On contact the rider behind wins (back hit), whatever the heights.
		verdict = "BACK HIT: P%d behind" % (1 if ra.facing == sx else 2)
	draw_string(font, Vector2(4, 322), "lance diff %.2f px  -> %s" % [diff, verdict], HORIZONTAL_ALIGNMENT_LEFT, -1, 9)

	# Surfaces and the grab zone.
	for ledge in SimConst.LEDGES:
		var top: int = ledge[2]
		draw_line(Vector2(ledge[0] * PX, top * PX), Vector2(ledge[1] * PX, top * PX), Color(0, 1, 0, 0.8), 1.0)
	if s.ground_solid():
		draw_line(Vector2(0, s.ground_top * PX), Vector2(640, s.ground_top * PX), Color(0, 1, 0, 0.8), 1.0)
	draw_line(Vector2(0, s.lava_y * PX), Vector2(640, s.lava_y * PX), Color(1, 0, 0, 0.9), 1.0)
	var zone_y := (s.lava_y - t.hand_zone) * PX
	draw_line(Vector2(0, zone_y), Vector2(640, zone_y), Color(1, 0.4, 0, 0.6), 1.0)

	var phase_name: String = MatchState.Phase.keys()[s.phase]
	var lines := [
		"tick %d  (%.2fs)  %s" % [s.tick, s.tick / 60.0, phase_name],
		"hash %s   tunables %s" % [SimHash.to_hex(s.checksum()), SimHash.to_hex(t.checksum())],
		"fps %d  interp %s  alpha %.2f%s" % [Engine.get_frames_per_second(), "on" if game.interpolate else "off",
			game.alpha, "  TAINTED" if game.tainted else ""],
	]
	for i in lines.size():
		draw_string(font, Vector2(4, 34 + i * 11), lines[i], HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color(0.8, 1, 0.8))
