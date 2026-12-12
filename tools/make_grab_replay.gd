extends SceneTree
## Writes a scripted replay that shows the hand: P1 hovers in its reach, is grabbed,
## struggles slowly, then mashes and breaks free; later it is grabbed again, gives up and is
## dragged under (P2 wins). P2 waits on the middle ledge. Play it with
##   godot --path . -- --playreplay=<out.cjr>
##   godot --headless --path . -s tools/make_grab_replay.gd -- <out.cjr>

const SUB := SimConst.SUB


func _init() -> void:
	var out := OS.get_cmdline_user_args()[0]
	var t := SimTunables.new()
	t.normal_ticks = 240  # reach overtime quickly
	t.sink_ticks = 60
	var rp := Replay.new()
	rp.begin(t, 7, "grabdemo")
	var s := SimStep.new_match(t, 7)
	var grabs := 0
	var grab_at := -1
	var was := 0
	while s.result == MatchState.RESULT_NONE and s.tick < 2400:
		var a := s.riders[0]
		var b := s.riders[1]
		var in0 := SimInput.NONE
		var in1 := SimInput.NONE
		var hh := t.rider_h / 2
		if a.grabbed != 0 and was == 0:
			grabs += 1
			grab_at = s.tick
		was = a.grabbed
		# P1 steers into the gap between the left and middle ledges (x 215).
		var steer := 1 if SimConst.wrap_delta(215 * SUB - a.x) > 0 else -1
		if a.grabbed != 0:
			var held := s.tick - grab_at
			if grabs == 1:
				# Struggle: slow taps first, then a frantic mash that breaks free.
				var gap := 12 if held < 20 else 4
				if held % gap == 0:
					in0 = SimInput.flap(steer)
		else:
			var target := 150 * SUB  # cruise height before overtime and after escaping
			if s.tick >= t.normal_ticks + t.sink_ticks and not (grabs == 1 and s.tick - grab_at < 240):
				target = s.lava_y - t.hand_zone / 2 - hh  # hover inside the hand's reach
			if (a.y > target and a.vy > -150) or a.grounded != 0:
				in0 = SimInput.flap(steer)
		# P2: fly to the middle ledge and wait there.
		if b.grounded == 0 or b.y > 200 * SUB:
			var dx := SimConst.wrap_delta(320 * SUB - b.x)
			if b.y > 100 * SUB and b.vy > -150:
				in1 = SimInput.flap(signi(dx) if absi(dx) > 8 * SUB else b.facing)
		SimStep.step(s, t, in0, in1)
		if OS.get_cmdline_user_args().has("--trace") and (a.grabbed != 0 or a.hand_timer != 0):
			print("t%d grabbed %d timer %d bottom-above-lava %d px vy %d in %d" % [s.tick, a.grabbed, a.hand_timer,
				(s.lava_y - a.y - t.rider_h / 2) / SUB, a.vy, in0])
		rp.record(in0, in1, s)
	rp.finish(s)
	print("grabs %d, result %s, %d ticks" % [grabs, Replay.result_text(s.result), s.tick])
	print("saved: ", rp.save(out))
	quit()
