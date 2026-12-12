extends SceneTree
## Bot-vs-bot league, headless: plays N matches for each pairing of bot levels and prints
## win rates and how human-like each level plays (taps per second, time near the ceiling,
## ceiling dazes, match length).
##   godot --headless --path . -s tools/bot_league.gd -- [matches per pairing, default 20]

const PAIRS := [[0, 0], [1, 1], [2, 2], [0, 1], [1, 2], [0, 2], [2, 3]]


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var n := int(args[0]) if args.size() > 0 else 20
	var t := SimTunables.new()
	var hh := t.rider_h / 2
	var stats := {}  # level -> [ticks alive, taps, ticks near ceiling, dazes]
	for pair in PAIRS:
		var wins := [0, 0, 0]  # a, b, draw
		var length := 0
		for m in n:
			var srcs := [BotInputSource.new(1000 + m * 7, pair[0]), BotInputSource.new(2000 + m * 13, pair[1])]
			var s := SimStep.new_match(t, 50 + m)
			while s.result == MatchState.RESULT_NONE and s.tick < t.hard_cap_tick + 10:
				var i0: int = srcs[0].poll(s, t, 0)
				var i1: int = srcs[1].poll(s, t, 1)
				SimStep.step(s, t, i0, i1)
				for p in 2:
					var r := s.riders[p]
					if r.lives <= 0:
						continue
					var lv: int = pair[p]
					if not stats.has(lv):
						stats[lv] = [0, 0, 0, 0]
					stats[lv][0] += 1
					if SimInput.flap_dir(i0 if p == 0 else i1) != 0:
						stats[lv][1] += 1
					if r.y - hh < 40 * SimConst.SUB:
						stats[lv][2] += 1
					if r.ev_ceiling == s.tick - 1:
						stats[lv][3] += 1
			length += s.tick
			match s.result:
				MatchState.RESULT_P1:
					wins[0] += 1
				MatchState.RESULT_P2:
					wins[1] += 1
				_:
					wins[2] += 1
		print("%-17s vs %-17s  %2d - %2d  (draws %d)  avg %.1f s" % [BotInputSource.NAMES[pair[0]],
			BotInputSource.NAMES[pair[1]], wins[0], wins[1], wins[2], length / 60.0 / n])
	for lv in [0, 1, 2, 3]:
		if not stats.has(lv):
			continue
		var st: Array = stats[lv]
		print("%-17s taps %.1f/s | near ceiling %d%% | ceiling dazes per minute %.1f" % [BotInputSource.NAMES[lv],
			st[1] * 60.0 / st[0], 100 * st[2] / st[0], st[3] * 3600.0 / st[0]])
	quit()
