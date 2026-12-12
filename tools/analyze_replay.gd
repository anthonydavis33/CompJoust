extends SceneTree
## Replays a .cjr headlessly and prints what each rider did: time spent near the ceiling,
## ceiling bounces and slams, flaps, hits (who, where), deaths.
##   godot --headless --path . -s tools/analyze_replay.gd -- <replay path> [--trace]

func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var rp := Replay.load_file(args[0])
	var t := rp.make_tunables()
	var s := SimStep.new_match(t, rp.match_seed)
	var hh := t.rider_h / 2
	var SUB := SimConst.SUB
	var near := [0, 0]
	var top6 := [0, 0]
	var flaps := [0, 0]
	var bounces := [0, 0]
	var slams := [0, 0]
	var alive := [0, 0]
	print("sim v%d  seed %d  %d ticks  result %s" % [rp.sim_version, rp.match_seed, rp.final_tick, Replay.result_text(rp.result)])
	var prev_lives := [s.riders[0].lives, s.riders[1].lives]
	for tk in rp.final_tick:
		var i0 := rp.input_at(tk, 0)
		var i1 := rp.input_at(tk, 1)
		SimStep.step(s, t, i0, i1)
		for p in 2:
			var r := s.riders[p]
			if r.lives < prev_lives[p]:
				var o := s.riders[1 - p]
				print("  t%5d P%d lost a life (now %d)  %s;  P%d top at %d px" % [s.tick, p + 1, r.lives,
					("HIT (dazed)" if r.dazed > 0 else "HIT") if r.ev_hit == s.tick - 1 else ("DRAGGED UNDER" if r.grabbed != 0 else "HAZARD"), 2 - p, (o.y - hh) / SUB])
			prev_lives[p] = r.lives
			if r.lives <= 0:
				continue
			alive[p] += 1
			var top := (r.y - hh) / SUB
			if top < 40:
				near[p] += 1
			if top < 6:
				top6[p] += 1
			if SimInput.flap_dir(i0 if p == 0 else i1) != 0:
				flaps[p] += 1
			if r.ev_ceiling == s.tick - 1:
				bounces[p] += 1
				if r.dazed > 0 and r.ev_ceiling == s.tick - 1:
					slams[p] += 1
					print("  t%5d P%d DAZED" % [s.tick, p + 1])
		if s.ev_bounce == s.tick - 1:
			print("  t%5d clash bounce: P1 top %d px, P2 top %d px" % [s.tick, (s.riders[0].y - hh) / SUB, (s.riders[1].y - hh) / SUB])
		if args.has("--trace") and tk % 30 == 0:
			print("  t%5d  P1 y%4d vy%5d daze%2d | P2 y%4d vy%5d daze%2d" % [tk,
				(s.riders[0].y - hh) / SUB, s.riders[0].vy, s.riders[0].dazed,
				(s.riders[1].y - hh) / SUB, s.riders[1].vy, s.riders[1].dazed])
	for p in 2:
		print("P%d: alive %d ticks | top<40px %d%% | top<6px %d%% | flaps %d (%.1f/s) | ceiling bounces %d | dazed %d" % [
			p + 1, alive[p], 100 * near[p] / maxi(1, alive[p]), 100 * top6[p] / maxi(1, alive[p]),
			flaps[p], flaps[p] * 60.0 / maxi(1, alive[p]), bounces[p], slams[p]])
	quit()
