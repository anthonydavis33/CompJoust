extends SceneTree
## Kit league, headless: Hard bot vs Hard bot for every pair of kits (weapon + ability),
## both sides, and prints each weapon's and ability's win rate, how often the axe hits,
## the sword parries, the shield blocks, and pickups taken. A balance smoke test, not a verdict
## (the bot is the player here).
##   godot --headless --path . -s tools/kit_league.gd -- [matches per pairing, default 4] [key=value ...]
## key=value overrides any sim tunable, to try a change before making it.


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var n := int(args[0]) if args.size() > 0 else 4
	var seed0 := 0  ## seed=K: other matches; run several at once and add up the "RAW" lines
	var over := {}
	for a in args:
		if a.begins_with("seed="):
			seed0 = int(a.get_slice("=", 1)) * 1000
		elif "=" in a:
			over[a.get_slice("=", 0)] = int(a.get_slice("=", 1))
	var w_win := [0, 0, 0]
	var w_games := [0, 0, 0]
	var vs_win := [[0, 0, 0], [0, 0, 0], [0, 0, 0]]  ## [mine][theirs]: my wins
	var vs_games := [[0, 0, 0], [0, 0, 0], [0, 0, 0]]
	var a_win := [0, 0, 0]
	var a_games := [0, 0, 0]
	var ev := {"parry": 0, "block": 0, "ward": 0, "pickup": 0, "ability": 0, "hit": 0, "hazard": 0, "noswing": 0, "knock": 0, "catch": 0}
	var total_ticks := 0
	var games := 0
	for k1 in 9:
		for k2 in 9:
			if k1 == k2:
				continue
			for m in n:
				var t := SimTunables.new()
				t.apply_dict(over)
				t.kit_p1 = SimStep.kit(SimStep.WEAPONS_OFFERED[k1 % 3], k1 / 3)
				t.kit_p2 = SimStep.kit(SimStep.WEAPONS_OFFERED[k2 % 3], k2 / 3)
				var srcs := [BotInputSource.new(31 + m * 7 + k1 + seed0, 2), BotInputSource.new(57 + m * 13 + k2 + seed0, 2)]
				var s := SimStep.new_match(t, 1 + m + k1 * 9 + k2 + seed0)
				while s.result == MatchState.RESULT_NONE:
					SimStep.step(s, t, srcs[0].poll(s, t, 0), srcs[1].poll(s, t, 1))
					var last := s.tick - 1
					for r in s.riders:
						for e in [["parry", r.ev_parry], ["block", r.ev_block], ["ward", r.ev_ward],
								["pickup", r.ev_pickup], ["ability", r.ev_ability], ["hit", r.ev_hit], ["hazard", r.ev_lava], ["noswing", r.ev_noswing], ["knock", r.ev_knock], ["catch", r.ev_catch]]:
							if e[1] == last:
								ev[e[0]] += 1
				games += 1
				total_ticks += s.tick
				for p in 2:
					var r := s.riders[p]
					var w := SimStep.WEAPONS_OFFERED.find(r.weapon)
					var ow := SimStep.WEAPONS_OFFERED.find(s.riders[1 - p].weapon)
					w_games[w] += 1
					vs_games[w][ow] += 1
					a_games[r.ability] += 1
					var won := (s.result == MatchState.RESULT_P1 and p == 0) or (s.result == MatchState.RESULT_P2 and p == 1)
					if won:
						w_win[w] += 1
						vs_win[w][ow] += 1
						a_win[r.ability] += 1
	print("%d matches, avg %.1f s" % [games, total_ticks / 60.0 / games])
	for w in 3:
		print("  %-7s wins %d%%" % [SimStep.WEAPON_NAMES[SimStep.WEAPONS_OFFERED[w]], 100 * w_win[w] / maxi(1, w_games[w])])
	for w in 3:
		var row := "  %-7s vs" % SimStep.WEAPON_NAMES[SimStep.WEAPONS_OFFERED[w]]
		for o in 3:
			row += "  %s %d%%" % [SimStep.WEAPON_NAMES[SimStep.WEAPONS_OFFERED[o]], 100 * vs_win[w][o] / maxi(1, vs_games[w][o])]
		print(row)
	for a in 3:
		print("  %-6s wins %d%%" % [SimStep.ABILITY_NAMES[a], 100 * a_win[a] / maxi(1, a_games[a])])
	print("  per match: hits %.1f, parries %.2f, blocks %.2f, temp shields used %.2f, pickups %.2f, abilities %.1f, hazard deaths %.2f, idle axe/sword bounces %.2f" % [
		ev["hit"] / float(games), ev["parry"] / float(games), ev["block"] / float(games), ev["ward"] / float(games),
		ev["pickup"] / float(games), ev["ability"] / float(games), ev["hazard"] / float(games), ev["noswing"] / float(games)])
	print("  chakram: caught %.2f, deflected %.2f per match" % [ev["catch"] / float(games), ev["knock"] / float(games)])
	print("RAW ", JSON.stringify([games, w_win, w_games, vs_win, vs_games, a_win, a_games, ev["hit"], ev["hazard"], ev["knock"], total_ticks]))
	quit()
