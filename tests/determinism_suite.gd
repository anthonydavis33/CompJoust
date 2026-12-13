class_name DeterminismSuite
extends RefCounted
## Shared by the headless CLI runner (tests/run_determinism.gd) and the in-app
## "Determinism tests" screen, so the exact same checks run on desktop and Android.
##
## Checks:
##  1. sim purity lint (no floats / engine RNG / Nodes in res://sim) - desktop only
##  2. every state field is an int
##  3. snapshot round-trip (to_array -> from_array) preserves the checksum
##  4. repeatability: generating a scenario twice gives identical inputs and hashes
##  5. rollback consistency: restoring old snapshots and re-simulating matches a straight run
##  6. golden replays in res://tests/golden replay to their recorded hashes
##  7. timing benchmark (informational)

const GOLDEN_DIR := "res://tests/golden"
const SCENARIOS := ["botbot_a", "botbot_b", "random_c", "idle", "ceiling_dash"]

var report: PackedStringArray = []
var failures := 0


func run_all(record := false) -> bool:
	report = PackedStringArray()
	failures = 0
	_log("CompJoust determinism suite | sim v%d | %s | Godot %s" % [
		SimConst.SIM_VERSION, OS.get_name(), Engine.get_version_info().string])
	_check_sim_purity()
	_check_types()
	_check_snapshot_roundtrip()
	_check_joust_rules()
	_check_ceiling_camping()
	_check_hand_grab()
	_check_repeatability()
	_check_rollback()
	_check_netplay()
	if record:
		_record_goldens()
	_verify_goldens()
	_benchmark()
	_log("RESULT: %s" % ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	return failures == 0


# ---------------------------------------------------------------- scenarios

static func generate(scenario: String) -> Replay:
	var t := SimTunables.new()
	var srcs: Array[InputSource] = []
	var match_seed := 1
	match scenario:
		"botbot_a":
			match_seed = 11
			srcs = [BotInputSource.new(101, 1), BotInputSource.new(202, 2)]
		"botbot_b":
			match_seed = 22
			srcs = [BotInputSource.new(303, 2), BotInputSource.new(404, 0)]
		"random_c":
			match_seed = 33
			srcs = [TestInputSources.RandomSource.new(505, 12), TestInputSources.RandomSource.new(606, 20)]
		"idle":
			match_seed = 44
			srcs = [InputSource.new(), InputSource.new()]
		"ceiling_dash":
			match_seed = 55
			srcs = [TestInputSources.PatternSource.new(4, 1, 0, 1), TestInputSources.PatternSource.new(9, -1, 45, -1)]
		_:
			push_error("unknown scenario " + scenario)
			return null
	var s := SimStep.new_match(t, match_seed)
	var r := Replay.new()
	r.begin(t, match_seed, "golden:" + scenario)
	while s.result == MatchState.RESULT_NONE:
		var i0 := srcs[0].poll(s, t, 0)
		var i1 := srcs[1].poll(s, t, 1)
		SimStep.step(s, t, i0, i1)
		r.record(i0, i1, s)
	r.finish(s)
	return r


# ---------------------------------------------------------------- checks

func _check_sim_purity() -> void:
	var dir := DirAccess.open("res://sim")
	if dir == null:
		_log("SKIP purity lint: res://sim not listable")
		return
	var forbidden := {
		"float": "\\bfloat\\b", "float literal": "\\b\\d+\\.\\d*\\b", "randf/randi": "\\brand[fi]\\w*\\(",
		"trig/sqrt": "\\b(sin|cos|tan|atan2?|sqrt|pow|exp|log)\\(", "Node": "extends\\s+Node",
		"_process": "_(physics_)?process", "Vector": "\\bVector[234]", "Time/OS": "\\b(Time|OS)\\.",
		"delta": "\\bdelta\\b",
	}
	var regexes := {}
	for k in forbidden:
		var re := RegEx.new()
		re.compile(forbidden[k])
		regexes[k] = re
	var strip_strings := RegEx.new()
	strip_strings.compile("\"[^\"]*\"")
	var checked := 0
	var bad := 0
	for file in dir.get_files():
		if not file.ends_with(".gd"):
			continue
		var text := FileAccess.get_file_as_string("res://sim/" + file)
		if text.is_empty():
			continue
		checked += 1
		var line_no := 0
		for line in text.split("\n"):
			line_no += 1
			var code := line
			var hash_at := code.find("#")
			if hash_at >= 0:
				code = code.substr(0, hash_at)
			code = strip_strings.sub(code, "\"\"", true)
			for k in regexes:
				if (regexes[k] as RegEx).search(code) != null:
					_fail("purity: %s in sim/%s:%d -> %s" % [k, file, line_no, line.strip_edges()])
					bad += 1
	if checked == 0:
		_log("SKIP purity lint: sources not readable (exported build)")
	elif bad == 0:
		_pass("purity lint: %d sim files, no floats / engine RNG / Nodes" % checked)


func _check_types() -> void:
	var t := SimTunables.new()
	var s := SimStep.new_match(t, 7)
	for i in 120:
		SimStep.step(s, t, SimInput.FLAP_RIGHT if i % 5 == 0 else 0, SimInput.FLAP_LEFT if i % 7 == 0 else 0)
	var bad := PackedStringArray()
	for obj: Object in [s, s.riders[0], s.riders[1], t]:
		for p in obj.get_script().get_script_property_list():
			if p.usage & PROPERTY_USAGE_SCRIPT_VARIABLE == 0:
				continue
			var v: Variant = obj.get(p.name)
			if v is Array:
				continue
			if typeof(v) != TYPE_INT:
				bad.append("%s.%s is %s" % [obj.get_script().get_global_name(), p.name, type_string(typeof(v))])
	if bad.is_empty():
		_pass("all state + tunable fields are int")
	else:
		_fail("non-int fields: " + ", ".join(bad))


## The hand (overtime): it grabs a rider who stays in its reach, then drags them down.
## Idle: dragged into the hazard, which loses the match. Mashing 10 taps a second: breaks
## free. Held: loses a clash even from above.
func _check_hand_grab() -> void:
	var t := SimTunables.new()
	var results := []
	for mash in [0, 6]:
		var s := SimStep.new_match(t, 1)
		s.tick = t.normal_ticks + t.sink_ticks + 10
		var a := s.riders[0]
		a.x = 320 * SimConst.SUB
		a.y = SimConst.LAVA_Y - t.hand_zone / 2 - t.rider_h / 2
		a.grounded = 0
		a.invuln = 0
		s.riders[1].y = 140 * SimConst.SUB - t.rider_h / 2  # parked on the middle ledge, out of reach
		s.riders[1].grounded = 1
		var grab_tick := -1
		for i in 600:
			var input := SimInput.NONE
			if mash > 0 and grab_tick >= 0 and (s.tick - grab_tick) % mash == 0:
				input = SimInput.flap(1)
			elif grab_tick < 0 and a.vy > 128:
				input = SimInput.flap(1)  # hover inside the hand's reach until it grabs
			SimStep.step(s, t, input, SimInput.NONE)
			if a.grabbed != 0 and grab_tick < 0:
				grab_tick = s.tick
			if s.result != MatchState.RESULT_NONE or (grab_tick >= 0 and a.grabbed == 0):
				break
		results.append([grab_tick >= 0, s.result, a.lives, a.grabbed])
	# Held rider above an opponent still loses the clash.
	var s2 := SimStep.new_match(t, 1)
	var h := s2.riders[0]
	var o := s2.riders[1]
	for r in [h, o]:
		r.invuln = 0
		r.grounded = 0
		r.vx = 0
		r.vy = 0
	h.x = 200 * SimConst.SUB
	o.x = h.x + t.rider_w / 2
	h.y = 200 * SimConst.SUB
	o.y = h.y + t.rider_h / 3
	h.facing = 1
	o.facing = -1
	h.grabbed = 1
	SimStep._collide(s2, t)
	var held_lost := h.lives < t.lives and o.lives == t.lives
	var idle: Array = results[0]
	var mashed: Array = results[1]
	if idle[0] and idle[1] == MatchState.RESULT_P2 and idle[2] == 0 and mashed[0] \
			and mashed[1] == MatchState.RESULT_NONE and mashed[3] == 0 and mashed[2] == t.lives and held_lost:
		_pass("hand grab: idle rider dragged under (match lost), mashing breaks free, held rider loses clashes")
	else:
		_fail("hand grab: idle %s, mashing %s, held rider lost the clash: %s" % [str(idle), str(mashed), held_lost])


## Anti ceiling-camping: a rider tapping as fast as possible at the ceiling must not stay
## pinned there. Flapping every 2 ticks for 3 s, the ceiling daze has to drop it well clear
## of the ceiling (40 px) at least once, and it must spend most of the time out of the top band.
func _check_ceiling_camping() -> void:
	var t := SimTunables.new()
	var s := SimStep.new_match(t, 1)
	var a := s.riders[0]
	a.invuln = 0
	a.x = 100 * SimConst.SUB
	a.y = 20 * SimConst.SUB
	var deepest := 0
	var pinned := 0
	for i in 180:
		var input := SimInput.flap(1) if i % 2 == 0 else SimInput.NONE
		SimStep.step(s, t, input, SimInput.NONE)
		var top := (a.y - t.rider_h / 2) / SimConst.SUB
		if i > 30:
			deepest = maxi(deepest, top)
			if top < 6:
				pinned += 1
	if deepest >= 40 and pinned < 90:
		_pass("ceiling camping: dazed down to %d px, pinned %d / 149 ticks" % [deepest, pinned])
	else:
		_fail("ceiling camping: deepest %d px, pinned %d / 149 ticks (rapid taps keep you at the top)" % [deepest, pinned])


## Contact rules on hand-placed riders: height decides face-to-face; a back hit
## always wins for the rider behind, even when it is lower.
func _check_joust_rules() -> void:
	var t := SimTunables.new()
	var cases := [
		# [a.facing, b.facing, a lower than b?, expected loser index, dy px (b.y - a.y, optional)]
		[1, -1, false, 1],  # face to face, a higher -> b loses
		[1, -1, true, 0],   # face to face, a lower  -> a loses
		[1, 1, true, 1],    # both face right, a behind b and lower -> b still loses (back hit)
		[-1, -1, false, 0], # both face left, b behind a, b lower -> a loses (back hit)
		# Replay 2026-12-09_20-21-56 tick 906: a dashed over b and ended 6 px ahead, a full
		# body above, both facing left. b's lance passes under a: height decides, b loses.
		[-1, -1, false, 1, 27],
		# Ceiling daze (6th field = which rider is dazed): the dazed one loses even when higher.
		[1, -1, false, 0, 0, 0],   # face to face, a higher but dazed -> a loses
		[1, 1, true, 0, 0, 0],     # a behind b would win by back hit, but a is dazed -> a loses
	]
	var ok := true
	for c in cases:
		var s := SimStep.new_match(t, 1)
		var a := s.riders[0]
		var b := s.riders[1]
		for r in [a, b]:
			r.vx = 0
			r.vy = 0
			r.invuln = 0
			r.grounded = 0
		a.x = 200 * SimConst.SUB
		b.x = a.x + t.rider_w / 2
		a.y = 120 * SimConst.SUB
		b.y = a.y + (-t.rider_h / 3 if c[2] else t.rider_h / 3)
		if c.size() > 4 and c[4] != 0:
			b.y = a.y + c[4] * SimConst.SUB
		if c.size() > 5:
			(a if c[5] == 0 else b).dazed = 1
		a.facing = c[0]
		b.facing = c[1]
		SimStep._collide(s, t)
		var loser := 0 if a.lives < t.lives else (1 if b.lives < t.lives else -1)
		if loser != c[3]:
			ok = false
			_fail("joust rule %s: loser P%d, expected P%d" % [str(c), loser + 1, c[3] + 1])
	if ok:
		_pass("joust rules: height face-to-face, lance-level back hits beat height, ceiling daze loses")


func _check_snapshot_roundtrip() -> void:
	var t := SimTunables.new()
	var s := SimStep.new_match(t, 99)
	for i in 300:
		SimStep.step(s, t, (i * 7) % 16, (i * 11) % 16)
	var a := s.to_array()
	var b := MatchState.from_array(a)
	var c := s.copy()
	if b.checksum() == s.checksum() and c.checksum() == s.checksum() and b.to_array() == a:
		_pass("snapshot round-trip (%d ints)" % a.size())
	else:
		_fail("snapshot round-trip changed the state")


func _check_repeatability() -> void:
	for sc in ["botbot_a", "random_c"]:
		var r1 := generate(sc)
		var r2 := generate(sc)
		if r1.inputs == r2.inputs and r1.final_hash == r2.final_hash and r1.checkpoints == r2.checkpoints:
			_pass("repeatable: %s (%d ticks, %s)" % [sc, r1.final_tick, SimHash.to_hex(r1.final_hash)])
		else:
			_fail("NOT repeatable: " + sc)


func _check_rollback() -> void:
	var r := generate("botbot_a")
	var t := r.make_tunables()
	var n := r.inputs.size()
	var straight := PackedInt64Array()
	var s := SimStep.new_match(t, r.match_seed)
	for i in n:
		SimStep.step(s, t, r.input_at(i, 0), r.input_at(i, 1))
		straight.append(s.checksum())

	var s2 := SimStep.new_match(t, r.match_seed)
	var snaps: Array[PackedInt64Array] = []
	var rollbacks := 0
	var bad_tick := -1
	for i in n:
		snaps.append(s2.to_array())  # state before tick i
		SimStep.step(s2, t, r.input_at(i, 0), r.input_at(i, 1))
		if i >= 8 and i % 7 == 0:
			var back := 1 + (i % 6)
			var j := i - back
			s2 = MatchState.from_array(snaps[j])
			for k in range(j, i + 1):
				SimStep.step(s2, t, r.input_at(k, 0), r.input_at(k, 1))
			rollbacks += 1
		if s2.checksum() != straight[i]:
			bad_tick = i
			break
	if bad_tick < 0:
		_pass("rollback consistency: %d rollbacks over %d ticks" % [rollbacks, n])
	else:
		_fail("rollback diverged at tick %d" % bad_tick)


## Two RollbackSessions and a ServerMatch through a fake network with latency, jitter,
## 10% loss on input packets and different input delays. Both clients and the server
## must finish on the same tick with the same hash, and every checkpoint must agree.
func _check_netplay() -> void:
	_run_netplay(-1)
	_run_netplay(200)


## Two rollback clients and a server over a fake lossy network. With leave_at >= 0, client 2
## disconnects at that frame: it stops playing, and the server makes its inputs NONE
## (ServerMatch.leave); client 1 and the server must still agree on every hash.
func _run_netplay(leave_at: int) -> void:
	var t := SimTunables.new()
	t.normal_ticks = 600
	t.sudden_death_tick = 1500
	t.hard_cap_tick = 2400
	var seed := 4242
	var server := ServerMatch.new(t, seed, 1)
	var cl: Array[RollbackSession] = [RollbackSession.new(t, seed, 0, 2), RollbackSession.new(t, seed, 1, 1)]
	var bots := [BotInputSource.new(7, 2), BotInputSource.new(9, 2)]
	var acked := [0, 0]  # client inputs the server holds
	var hashes_sent := [0, 0]
	var x := 0x1234567
	var wire: Array = []  # [deliver_frame, to (0/1 client, 2 server), from, payload Dictionary]
	var frame := 0
	var desync := 0
	while frame < 8000:
		frame += 1
		if frame == leave_at:
			server.leave(1)
		# Deliver due messages.
		var keep: Array = []
		for m in wire:
			if m[0] > frame:
				keep.append(m)
				continue
			var d: Dictionary = m[3]
			if m[1] == 2:
				var p: int = m[2]
				if d.has("hash"):
					desync += server.receive_hash(p, d["tick"], d["hash"]).size()
				else:
					server.opp_acked[p] = maxi(server.opp_acked[p], d["have"])
					server.receive_inputs(p, d["start"], d["inputs"])
					desync += server.advance().size()
					for q in 2:
						var out := server.outgoing_for(q)
						x = _xs(x)
						if x % 10 != 0:
							wire.append([frame + 2 + x % 5, q, 2, {"acked": server.logs[q].size(), "start": out[0], "inputs": out[1]}])
			elif not (m[1] == 1 and leave_at >= 0 and frame >= leave_at):
				acked[m[1]] = maxi(acked[m[1]], d["acked"])
				cl[m[1]].receive_remote(d["start"], d["inputs"])
		wire = keep
		# Each client: advance one tick (client 1 runs a little slower), then send.
		for c in 2:
			if c == 1 and leave_at >= 0 and frame >= leave_at:
				continue  # gone: no more ticks, no more packets
			var ss := cl[c]
			ss.apply_rollback()
			if ss.can_advance() and not (c == 1 and frame % 9 == 0):
				ss.advance(bots[c].poll(ss.state, t, c))
			var start: int = acked[c]
			var mine := ss.local_inputs.slice(start, start + NetProtocol.MAX_INPUTS_PER_PACKET)
			x = _xs(x)
			if x % 10 != 0:  # 10% loss
				wire.append([frame + 1 + x % 7, 2, c, {"have": ss.remote_inputs.size(), "start": start, "inputs": mine}])
			while hashes_sent[c] < ss.confirmed_hashes.size():
				var h: Array = ss.confirmed_hashes[hashes_sent[c]]
				wire.append([frame + 3, 2, c, {"tick": h[0], "hash": h[1]}])
				hashes_sent[c] += 1
		if server.is_over() and cl[0].ended_confirmed() and (leave_at >= 0 or cl[1].ended_confirmed()):
			break
	var hs := [cl[0].state.checksum(), cl[1].state.checksum(), server.state.checksum()]
	var ok: bool = server.is_over() and hs[0] == hs[2] and desync == 0 and cl[0].state.tick == server.state.tick
	if leave_at < 0:
		ok = ok and hs[1] == hs[2] and cl[1].state.tick == server.state.tick
	else:  # the one who stayed should win against a rider with no inputs
		ok = ok and server.state.result == MatchState.RESULT_P1
	var detail := "%d ticks, %s, rollbacks %d/%d (max depth %d/%d), %d checkpoints" % [server.state.tick,
		Replay.result_text(server.state.result), cl[0].rollbacks, cl[1].rollbacks, cl[0].max_depth, cl[1].max_depth,
		hashes_sent[0] + hashes_sent[1]]
	if leave_at >= 0:
		if ok:
			_pass("netplay: P2 leaves at frame %d, P1 and server agree, P1 wins: %s" % [leave_at, detail])
		else:
			_fail("netplay with a leaver: hashes %s, desyncs %d, %s" % [str(hs), desync, detail])
	elif ok and cl[0].rollbacks > 0 and cl[1].rollbacks > 0:
		_pass("netplay: 2 rollback clients + server over a lossy link agree: " + detail)
	else:
		_fail("netplay disagreement: hashes %s, desyncs %d, %s" % [str(hs), desync, detail])


static func _xs(v: int) -> int:
	v ^= (v << 13) & 0xFFFFFFFF
	v ^= v >> 17
	v ^= (v << 5) & 0xFFFFFFFF
	return v & 0x7FFFFFFF


func _record_goldens() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(GOLDEN_DIR))
	for sc in SCENARIOS:
		var r := generate(sc)
		var path := "%s/%s.%s" % [GOLDEN_DIR, sc, Replay.EXTENSION]
		var err := r.save(path)
		if err == OK:
			_log("recorded %s: %d ticks, %s, %s" % [path, r.final_tick, Replay.result_text(r.result), SimHash.to_hex(r.final_hash)])
		else:
			_fail("could not write %s (%s)" % [path, error_string(err)])


func _verify_goldens() -> void:
	var files := list_replays(GOLDEN_DIR)
	if files.is_empty():
		_fail("no golden replays in %s (run tools/run_tests with --record once)" % GOLDEN_DIR)
		return
	for path in files:
		var r := Replay.load_file(path)
		if r == null:
			_fail("unreadable replay " + path)
			continue
		var res := ReplayRunner.verify(r)
		if res.ok:
			_pass("golden %s: %s" % [path.get_file(), res.message])
		else:
			_fail("golden %s: %s" % [path.get_file(), res.message])


func _benchmark() -> void:
	var t := SimTunables.new()
	var s := SimStep.new_match(t, 5)
	var n := 3000
	var t0 := Time.get_ticks_usec()
	for i in n:
		SimStep.step(s, t, (i * 5) % 16 if i % 3 == 0 else 0, (i * 3) % 16 if i % 4 == 0 else 0)
	var t1 := Time.get_ticks_usec()
	var snap := PackedInt64Array()
	for i in n:
		snap = s.to_array()
		s.load_array(snap)
	var t2 := Time.get_ticks_usec()
	for i in n:
		s.checksum()
	var t3 := Time.get_ticks_usec()
	_log("bench: step %.1f us/tick | snapshot+restore %.1f us | checksum %.1f us" % [
		float(t1 - t0) / n, float(t2 - t1) / n, float(t3 - t2) / n])


# ---------------------------------------------------------------- helpers

static func list_replays(dir_path: String) -> PackedStringArray:
	var out := PackedStringArray()
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return out
	for f in dir.get_files():
		if f.get_extension() == Replay.EXTENSION:
			out.append(dir_path.path_join(f))
	out.sort()
	return out


func _log(line: String) -> void:
	report.append(line)


func _pass(line: String) -> void:
	report.append("  ok   " + line)


func _fail(line: String) -> void:
	failures += 1
	report.append("  FAIL " + line)
