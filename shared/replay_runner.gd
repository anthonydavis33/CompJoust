class_name ReplayRunner
extends RefCounted
## Re-simulates a replay headlessly and checks it against the recorded hashes.


## Returns {ok, ticks, hash, expected, first_bad_tick, sim_version_ok, message}.
static func verify(r: Replay) -> Dictionary:
	var out := {
		"ok": false, "ticks": 0, "hash": 0, "expected": r.final_hash,
		"first_bad_tick": -1, "sim_version_ok": r.sim_version == SimConst.SIM_VERSION,
		"message": "",
	}
	var t := r.make_tunables()
	var s := SimStep.new_match(t, r.match_seed)
	var cp := 0
	for i in r.inputs.size():
		var b := r.inputs[i]
		SimStep.step(s, t, b & SimInput.MASK, (b >> 4) & SimInput.MASK)
		if (i + 1) % Replay.CHECKPOINT_INTERVAL == 0:
			if cp < r.checkpoints.size() and out.first_bad_tick < 0 and s.checksum() != r.checkpoints[cp]:
				out.first_bad_tick = i
			cp += 1
	out.ticks = s.tick
	out.hash = s.checksum()
	out.ok = out.hash == r.final_hash and s.tick == r.final_tick and out.first_bad_tick < 0
	if out.ok:
		out.message = "OK  %s  %d ticks  %s" % [SimHash.to_hex(out.hash), s.tick, Replay.result_text(s.result)]
	else:
		out.message = "MISMATCH  got %s expected %s" % [SimHash.to_hex(out.hash), SimHash.to_hex(r.final_hash)]
		if out.first_bad_tick >= 0:
			out.message += "  (first diverged before tick %d)" % out.first_bad_tick
		if not out.sim_version_ok:
			out.message += "  [recorded with sim v%d, running v%d]" % [r.sim_version, SimConst.SIM_VERSION]
	return out
