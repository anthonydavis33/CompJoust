extends SceneTree
## Hit audit: replays .cjr files and explains every blow that landed (hit, temporary shield,
## parry, block): what caused it (axe arc or body contact, which rule decided it), both
## riders' positions, facing, dash, and whether the winner was facing the loser.
##   godot --headless --path . -s tools/audit_hits.gd -- <file.cjr> [more.cjr ...]

const SUB := SimConst.SUB


func _init() -> void:
	for path in OS.get_cmdline_user_args():
		_audit(path)
	quit()


func _audit(path: String) -> void:
	var rp := Replay.load_file(path)
	if rp == null:
		print("unreadable: ", path)
		return
	var t := rp.make_tunables()
	var s := SimStep.new_match(t, rp.match_seed)
	print("\n== %s  sim v%d  P1 %s+%s vs P2 %s+%s  %d ticks  %s" % [path.get_file(), rp.sim_version,
		SimStep.WEAPON_NAMES[s.riders[0].weapon], SimStep.ABILITY_NAMES[s.riders[0].ability],
		SimStep.WEAPON_NAMES[s.riders[1].weapon], SimStep.ABILITY_NAMES[s.riders[1].ability],
		rp.ticks(), Replay.result_text(rp.result)])
	for tk in rp.ticks():
		var i0 := rp.input_at(tk, 0)
		var i1 := rp.input_at(tk, 1)
		# The same tick up to the collision, on a copy, to see what the collision saw.
		var c := s.copy()
		SimStep._update_timeline(c, t)
		SimStep._apply_input(c, t, c.riders[0], i0 & SimInput.MASK)
		SimStep._apply_input(c, t, c.riders[1], i1 & SimInput.MASK)
		SimStep._move(c, t, c.riders[0])
		SimStep._move(c, t, c.riders[1])
		SimStep.step(s, t, i0, i1)
		for p in 2:
			var r := s.riders[p]
			for ev in [["HIT", r.ev_hit], ["WARD", r.ev_ward], ["PARRIED BY", r.ev_parry], ["BLOCKED", r.ev_block]]:
				if ev[1] == tk:
					_explain(t, c, tk, p, ev[0])
		if s.result != MatchState.RESULT_NONE:
			break


## Rider `p` had event `what` on tick `tk`; `c` is the state just before the collision.
func _explain(t: SimTunables, c: MatchState, tk: int, p: int, what: String) -> void:
	var me := c.riders[p]  # the one hit (or the parrier / blocker)
	var op := c.riders[1 - p]
	var dx := SimConst.wrap_delta(op.x - me.x)
	var dy := op.y - me.y
	var a := c.riders[0]
	var b := c.riders[1]
	var cause := "body"
	if op.weapon == SimStep.WEAPON_CHAKRAM:  # it can only hit with a throw
		var was := "out" if op.disc == SimStep.DISC_OUT else "back"
		SimStep._disc_move(c, t, op)
		cause = "CHAKRAM by P%d on the way %s, at (%.0f,%.0f), touching: %s" % [2 - p, was, op.disc_x / float(SUB),
			op.disc_y / float(SUB), "yes" if SimStep._disc_touches(t, op, me) else "NO"]
	elif SimStep._arc_hits(t, op, me):
		cause = "AXE ARC by P%d (atk %d)" % [2 - p, op.atk]
	elif SimStep._arc_hits(t, me, op):
		cause = "AXE ARC by P%d (atk %d)" % [p + 1, me.atk]
	else:
		var sx := SimStep._contact_side(a, b, SimConst.wrap_delta(b.x - a.x))
		var overlap := SimStep._overlap(t, a, b, SimConst.wrap_delta(b.x - a.x), b.y - a.y)
		var tips := (SimStep.lance_tip_y(me, t) - SimStep.lance_tip_y(op, t)) / float(SUB)
		if not overlap:
			cause = "NO OVERLAP?"
		elif SimStep.weak(me) != SimStep.weak(op):
			cause = "body: weak rider (dazed %d/%d grabbed %d/%d stun %d/%d)" % [me.dazed, op.dazed, me.grabbed, op.grabbed, me.stun, op.stun]
		elif SimStep.is_back_hit(a, b, sx, t):
			cause = "body: BACK HIT"
		else:
			cause = "body: height (my tip %+.1f px vs theirs)" % tips
	var faces := op.facing == signi(-dx) if dx != 0 else true  # the other rider faces me?
	print("  t%5d %-10s P%d  | cause: %s" % [tk, what, p + 1, cause])
	print("         P%d at (%.0f,%.0f) face %+d dash %d vy%+d atk %d  |  P%d at (%.0f,%.0f) face %+d dash %d vy%+d atk %d  | dx %.1f dy %.1f  other faces P%d: %s" % [
		p + 1, me.x / float(SUB), me.y / float(SUB), me.facing, me.dash_ticks, me.dash_vy, me.atk,
		2 - p, op.x / float(SUB), op.y / float(SUB), op.facing, op.dash_ticks, op.dash_vy, op.atk,
		dx / float(SUB), dy / float(SUB), p + 1, "yes" if faces else "NO"])
