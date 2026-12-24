extends SceneTree
## Bot vs bot under one event's rules, headless: how long matches last and what decides them. Every pair of weapons.
##   godot --headless --path . -s tools/event_league.gd -- event=moon [n=matches per pair, 6] [level=1] [seed=0] [key=value ...]
## "event=none" is the normal game, to compare with. key=value overrides any sim tunable.


func _init() -> void:
	var o := {"event": "none", "n": "6", "level": "1", "seed": "0"}
	for a in OS.get_cmdline_user_args():
		o[a.get_slice("=", 0)] = a.get_slice("=", 1)
	var secs: Array[float] = []
	var ev := {"hit": 0, "bounce": 0, "hazard": 0, "ceiling": 0, "ability": 0, "pickup": 0, "grab": 0}
	var ends := {"hit": 0, "hazard": 0, "draw": 0, "time": 0}
	var wins := {}
	var games := {}
	var height := 0.0
	var ticks := 0
	for w1: int in SimStep.WEAPONS_OFFERED:
		for w2: int in SimStep.WEAPONS_OFFERED:
			for m in int(o["n"]):
				var sd := int(o["seed"]) * 10000 + w1 * 1000 + w2 * 100 + m
				var t := SimTunables.new()
				t.kit_p1 = SimStep.kit(w1, m % 3)
				t.kit_p2 = SimStep.kit(w2, (m / 3) % 3)
				Events.apply(t, o["event"], sd)
				t.apply_dict(o)
				var bots := [BotInputSource.new(sd * 2 + 11, int(o["level"])), BotInputSource.new(sd * 3 + 29, int(o["level"]))]
				var s := SimStep.new_match(t, sd + 1)
				var held := [0, 0]
				while s.result == MatchState.RESULT_NONE:
					SimStep.step(s, t, bots[0].poll(s, t, 0), bots[1].poll(s, t, 1))
					var last := s.tick - 1
					for p in 2:
						var r := s.riders[p]
						height += r.y / 256.0
						for e in [["hit", r.ev_hit], ["hazard", r.ev_lava], ["ceiling", r.ev_ceiling], ["ability", r.ev_ability], ["pickup", r.ev_pickup]]:
							ev[e[0]] += 1 if e[1] == last else 0
						ev["grab"] += 1 if r.grabbed != 0 and held[p] == 0 else 0
						held[p] = r.grabbed
					ev["bounce"] += 1 if s.ev_bounce == last else 0
				ticks += s.tick
				secs.append(s.tick / 60.0)
				var last := s.tick - 1
				if s.tick >= t.hard_cap_tick:
					ends["time"] += 1
				elif s.result == MatchState.RESULT_DRAW:
					ends["draw"] += 1
				elif s.riders[0].ev_lava == last or s.riders[1].ev_lava == last:
					ends["hazard"] += 1
				else:
					ends["hit"] += 1
				for p in 2:
					var w: String = SimStep.WEAPON_NAMES[s.riders[p].weapon]
					games[w] = games.get(w, 0) + 1
					wins[w] = wins.get(w, 0) + (2 if s.result == p + 1 else 1 if s.result == MatchState.RESULT_DRAW else 0)
	secs.sort()
	var n := secs.size()
	print("%-7s level %s, %d matches: %.1f s average (%.1f / %.1f / %.1f at 10 / 50 / 90%%)" % [o["event"], o["level"], n, ticks / 60.0 / n, secs[n / 10], secs[n / 2], secs[n * 9 / 10]])
	print("  decided by %s; average height y=%d" % [ends, height / ticks / 2])
	print("  per match: %s" % ", ".join(ev.keys().map(func(k: String) -> String: return "%s %.2f" % [k, ev[k] / float(n)])))
	print("  wins: %s" % ", ".join(games.keys().map(func(k: String) -> String: return "%s %d%%" % [k, 50 * wins[k] / games[k]])))
	quit()
