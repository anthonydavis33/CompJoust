class_name Hud
extends Node2D
## Timer, phase banners and life tiers (armor, helmet, core).

const COLORS := RiderView.COLORS

var game: Game


func _draw() -> void:
	var s := game.state
	var t := game.tunables
	var font := ThemeDB.fallback_font
	if game.in_intro() and IntroView.hides_hud(game.intro_time()):
		var it := game.intro_time()
		var sg := IntroView.segment(it)
		if sg[0] >= 0 and IntroView.on_stage(it, sg[0]):
			IntroStage.draw(self, sg[0], sg[1])
		IntroView.draw_screen(self, font, it, game.intro_labels(), game.event_id())
		return
	var secs := s.tick / 60
	var label := "%d:%02d" % [secs / 60, secs % 60]
	draw_string(font, Vector2(0, 16), label, HORIZONTAL_ALIGNMENT_CENTER, 640, 14)
	if game.event_id() != "":
		draw_string(font, Vector2(180, 15), Events.title(game.event_id()), HORIZONTAL_ALIGNMENT_RIGHT, 115, 10, UiStyle.GOLD)

	for p in 2:
		_draw_lives(font, p, s.riders[p].lives, t.lives)
		_draw_kit(font, p, s.riders[p], t)
	if game.shows_ability_button():
		_draw_ability_button(font, s.riders[game.touch_player()], t)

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
	if game.in_intro():
		banner = ""
		IntroView.draw_screen(self, font, game.intro_time(), game.intro_labels(), game.event_id())
	elif s.tick < IntroView.JOUST_TICKS and not game.skip_intro and game.mode != "replay":
		IntroView.draw_go(self, font, s.tick + game.alpha)
	if game.is_over():
		banner = ""
		_draw_victory(font)
	if banner != "":
		draw_string(font, Vector2(0, 70), banner, HORIZONTAL_ALIGNMENT_CENTER, 640, 18, bcol)

	if game.mode == "online" and game.session != null:
		_draw_net(font)
	if game.mode == "replay":
		draw_string(font, Vector2(0, 352), "REPLAY  x%d  (F6 speed)" % game.speed, HORIZONTAL_ALIGNMENT_CENTER, 640, 10, Color(1, 1, 1, 0.7))
	if game.paused and not game._pause_panel.visible:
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


# ---------------------------------------------------------------- arsenal (sim v8)

const WEAPON_ICONS := ["lance", "axe", "sword", "chakram"]  ## by SimStep.WEAPON_*; also the cosmetic slot names
const ABILITY_ICONS := ["blink", "shrink", "shield"]


static func ability_cd(r: RiderState, t: SimTunables) -> int:
	return [t.blink_cd, t.shrink_cd, t.shield_cd][r.ability]


## Under each player's pips: weapon, ability (with its cooldown), and any pickup running.
## Both players' are shown: what the opponent can do is part of reading the fight.
func _draw_kit(font: Font, p: int, r: RiderState, t: SimTunables) -> void:
	var right := p == 1
	var y := 20.0
	var icons: Array = [[WEAPON_ICONS[r.weapon], -1.0]]
	# The dash (the weapon's attack): a ring fills while it recharges; dim while staggered.
	var dcd: int = SimStep.weapon_dash(r, t)[1]
	if r.disc != SimStep.DISC_HELD and r.dash_cd == 0:
		icons.append(["dash", 0.98])  # recharged, but the chakram isn't back yet
	else:
		icons.append(["dash", 1.0 - r.dash_cd / float(maxi(1, dcd)) if r.dash_cd > 0 else (0.999 if r.stun > 0 else 1.0)])
	if t.abilities_on != 0:
		var cd := ability_cd(r, t)
		icons.append([ABILITY_ICONS[r.ability], 1.0 - r.ab_cd / float(maxi(1, cd)) if r.ab_cd > 0 else 1.0])
	if r.ward > 0:
		icons.append(["ward", r.ward / float(maxi(1, t.ward_ticks))])
	if r.speed > 0:
		icons.append(["speed", r.speed / float(maxi(1, t.speed_ticks))])
	for i in icons.size():
		var x := (624.0 - i * 18.0) if right else (8.0 + i * 18.0)
		var c := Vector2(x + 8, y + 8)
		var tex := RiderView.icon(icons[i][0])
		var k: float = icons[i][1]
		draw_circle(c, 9.0, Color(0, 0, 0, 0.45))
		if tex != null:
			draw_texture_rect(tex, Rect2(x - 1, y - 1, 18, 18), false, Color(1, 1, 1, 1.0 if k >= 1.0 or k < 0.0 else 0.45))
		if k >= 0.0 and k < 1.0:
			draw_arc(c, 9.0, -PI / 2.0, -PI / 2.0 + TAU * k, 16, Color(1, 1, 1, 0.9), 1.5)
		if icons[i][0] == "dash":  # just recharged: a quick bright ring, like the rider's flash
			var rv := game.arena.rider_view(p) if game.arena != null else null
			var age := rv.ready_age() if rv != null else -1
			if age >= 0 and age < RiderView.READY_OUTLINE:
				var f := 1.0 - age / float(RiderView.READY_OUTLINE)
				draw_arc(c, 9.0 + 4.0 * (1.0 - f), 0, TAU, 20, Color(1, 1, 1, f), 2.0)


## The on-screen ability button for the touch player: a raised square key (round glowing
## things on the field are pickups; this must read as something you press). Its face sinks
## for a moment when used; while it recharges the face is dark, wiping up as it fills, with
## the seconds left; a coloured bar shows a running Shrink / Shield; a gold rim pulses when ready.
func _draw_ability_button(font: Font, r: RiderState, t: SimTunables) -> void:
	var rect := Game.ABILITY_BTN_RECT
	var ready := r.ab_cd == 0 and r.stun == 0 and r.lives > 0
	var pressed := r.ev_ability >= 0 and game.state.tick - 1 - r.ev_ability < 6
	var depth := 1.0 if pressed else 4.0
	var face := Rect2(rect.position + Vector2(0, 4.0 - depth), rect.size - Vector2(0, 4))
	# The key's side (its thickness), then its face.
	var side := StyleBoxFlat.new()
	side.bg_color = Color(0.03, 0.04, 0.09, 0.85)
	side.set_corner_radius_all(8)
	draw_style_box(side, Rect2(rect.position + Vector2(0, 4), rect.size - Vector2(0, 4)))
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.2, 0.24, 0.42) if ready else Color(0.12, 0.13, 0.22)
	sb.set_corner_radius_all(8)
	sb.set_border_width_all(2)
	var pulse := 0.65 + 0.35 * sin(Time.get_ticks_msec() / 180.0)
	sb.border_color = Color(UiStyle.GOLD, pulse) if ready else Color(0.45, 0.48, 0.6)
	draw_style_box(sb, face)
	draw_line(face.position + Vector2(8, 3), face.position + Vector2(face.size.x - 8, 3), Color(1, 1, 1, 0.25), 1.0)  # top light
	var tex := RiderView.icon(ABILITY_ICONS[r.ability])
	var ic := Rect2(face.get_center() - Vector2(13, 17), Vector2(26, 26))
	if tex != null:
		draw_texture_rect(tex, ic, false, Color(1, 1, 1, 1.0 if ready else 0.35))
	var name: String = Kit.ABILITIES[r.ability][0]
	draw_string(font, Vector2(face.position.x, face.end.y - 4), name, HORIZONTAL_ALIGNMENT_CENTER, face.size.x, 8,
		Color(1, 1, 1, 0.9 if ready else 0.5))
	if r.ab_cd > 0:
		var k := r.ab_cd / float(maxi(1, ability_cd(r, t)))
		var shade := Rect2(face.position.x + 2, face.position.y + 2, face.size.x - 4, (face.size.y - 4) * k)
		draw_rect(shade, Color(0, 0, 0, 0.4))
		var secs := "%d" % ceili(r.ab_cd / 60.0)
		var at := Vector2(face.position.x, face.get_center().y + 3)
		draw_string_outline(font, at, secs, HORIZONTAL_ALIGNMENT_CENTER, face.size.x, 16, 4, Color(0, 0, 0))
		draw_string(font, at, secs, HORIZONTAL_ALIGNMENT_CENTER, face.size.x, 16, Color(1, 1, 1))
	if r.ab_ticks > 0:
		var dur := t.shrink_ticks if r.ability == SimStep.ABILITY_SHRINK else t.shield_ticks
		var w := (face.size.x - 12) * r.ab_ticks / float(maxi(1, dur))
		draw_rect(Rect2(face.position.x + 6, face.position.y - 5, w, 3), FxView.ABILITY_COL[r.ability])


# ---------------------------------------------------------------- match-end sequence

## The winner's height on screen (the zoom is clamped to the arena, so a winner near the
## ceiling or the floor stays near the top or bottom of the screen); 180 without one.
func winner_screen_y(w: int) -> float:
	var rv := game.arena.rider_view(w) if w >= 0 and game.arena != null else null
	if rv == null:
		return 180.0
	return game.arena.position.y + game.arena.scale.y * rv.position.y


## The banner's height on screen: near the top, unless the winner is up there: then near
## the bottom, so it never covers them.
func banner_y(w: int) -> float:
	return 76.0 if winner_screen_y(w) > 160.0 else 292.0


## Screen-space parts of VictoryView's sequence: flashes, the winner banner and confetti.
func _draw_victory(font: Font) -> void:
	var t := game.post_time()
	var s := game.state
	if s.result == MatchState.RESULT_NONE:
		return
	# Flashes: a light one on the final death, a strong one on the shatter.
	if t < 6.0:
		draw_rect(Rect2(0, 0, 640, 360), Color(1, 1, 1, 0.25 * (1.0 - t / 6.0)))
	var st: float = t - VictoryView.BLINK_TICKS
	if st >= 0.0 and st < 10.0:
		draw_rect(Rect2(0, 0, 640, 360), Color(1, 1, 0.95, 0.45 * (1.0 - st / 10.0)))
	var bt: float = t - VictoryView.BANNER_AT
	if bt < 0.0 or game.end_panel_shown():
		return  # (the results panel names the winner, and may sit where the banner was)
	var w := VictoryView.winner(s)
	var col: Color = COLORS[w] if w >= 0 else Color(0.9, 0.9, 0.9)
	VictoryFx.draw_confetti(self, Cosmetics.item(w, "confetti") if w >= 0 else {}, bt, col, Vector2(640, 360))
	var text := "DRAW" if w < 0 else "%s WINS!" % game.player_name(w).to_upper()
	# Slam in: big and transparent -> normal size with a little overshoot.
	var k := clampf(bt / 10.0, 0.0, 1.0)
	var sc := 1.0 + 2.2 * pow(1.0 - k, 3.0) - 0.12 * sin(clampf((bt - 10.0) / 8.0, 0.0, 1.0) * PI)
	var center := Vector2(320, banner_y(w))
	draw_set_transform(center, 0.0, Vector2(sc, sc))
	var size := 36
	while font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x > 600.0:  # long names
		size -= 1
	var width := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	var at := Vector2(-width * 0.5, size * 0.35)
	var a := k
	draw_string_outline(font, at + Vector2(2, 3), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, 8, Color(0, 0, 0, 0.6 * a))
	draw_string_outline(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, 6, Color(0.1, 0.05, 0.0, a))
	draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, Color(col.lerp(Color(1, 0.9, 0.4), 0.35), a))
	# Shine sweeping across once.
	var sweep := (bt - 12.0) / 20.0
	if sweep > 0.0 and sweep < 1.0:
		var x := lerpf(-width * 0.6, width * 0.6, sweep)
		draw_colored_polygon(PackedVector2Array([Vector2(x - 6, -size * 0.6), Vector2(x + 4, -size * 0.6),
			Vector2(x - 4, size * 0.45), Vector2(x - 14, size * 0.45)]), Color(1, 1, 1, 0.45))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## Online status line: who you are, ping, delay, rollback stats, sync; desync warning.
## Signal-bars icon centred on `c`: link 1 = lagging (amber, pulsing), 2 = gone (red slash, "LEFT").
func _draw_link_icon(font: Font, c: Vector2, link: int) -> void:
	var t := Time.get_ticks_msec() / 1000.0
	var col := Color(1.0, 0.75, 0.2, 0.55 + 0.45 * sin(t * 8.0)) if link == 1 else Color(0.85, 0.85, 0.9)
	draw_circle(c, 10.0, Color(0, 0, 0, 0.55))
	for i in 3:  # signal bars, short to tall
		var h := 3.0 + i * 3.0
		var r := Rect2(c.x - 6.0 + i * 4.5, c.y + 5.0 - h, 3.0, h)
		draw_rect(r, col if (link == 2 or i <= int(t * 4.0) % 3) else Color(col, 0.25))
	if link == 2:
		draw_line(c + Vector2(-7, -7), c + Vector2(7, 7), Color(0, 0, 0), 4.0)
		draw_line(c + Vector2(-7, -7), c + Vector2(7, 7), Color(1, 0.25, 0.2), 2.0)
		draw_string(font, c + Vector2(-20, -12), "LEFT", HORIZONTAL_ALIGNMENT_CENTER, 40, 8, Color(1, 0.35, 0.3))


func _draw_net(font: Font) -> void:
	var ss := game.session
	var you := "P%d (you)" % (ss.local + 1)
	var line := "%s   ping %d ms   delay %d   rollbacks %d (last %d, max %d)   adv %+d   stalls %d" % [
		you, game.net.rtt_ms(), ss.input_delay, ss.rollbacks, ss.last_depth, ss.max_depth,
		game.frame_advantage(), game.stalls]
	if game.net.sim_out.enabled():
		line += "   netsim " + game.net.sim_out.describe()
	draw_string(font, Vector2(0, 352), line, HORIZONTAL_ALIGNMENT_CENTER, 640, 9, Color(1, 1, 1, 0.75))
	# Mark which rider is you.
	var p := game.render_pos(ss.local)
	if not game.is_over() and not game.in_intro():
		draw_string(font, p + Vector2(-20, -22), "YOU", HORIZONTAL_ALIGNMENT_CENTER, 40, 9, COLORS[ss.local])
	# The opponent's connection: a pulsing signal icon while we wait on them, crossed out in
	# red once they've disconnected (their rider plays on with no inputs and falls).
	var link := game.opponent_link()
	if link > 0 and not game.in_intro() and (not game.is_over() or game.post_time() < 30):
		var op := game.render_pos(1 - ss.local) + Vector2(0, -42)
		_draw_link_icon(font, op, link)
	if not game.net_desync.is_empty():
		draw_string(font, Vector2(0, 104), "DESYNC at tick %d - the server's result counts" % int(game.net_desync.get("tick", 0)),
			HORIZONTAL_ALIGNMENT_CENTER, 640, 12, Color(1, 0.3, 0.3))
