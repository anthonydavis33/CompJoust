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
const SCENARIOS := ["botbot_a", "botbot_b", "random_c", "idle", "ceiling_dash", "arsenal_a", "arsenal_b", "chakram_a", "chakram_b"]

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
	_check_arsenal()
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
		"arsenal_a":  # sim v8 kits: axe + shrink vs sword + shield
			match_seed = 66
			t.kit_p1 = SimStep.kit(SimStep.WEAPON_AXE, SimStep.ABILITY_SHRINK)
			t.kit_p2 = SimStep.kit(SimStep.WEAPON_SWORD, SimStep.ABILITY_SHIELD)
			srcs = [BotInputSource.new(707, 2), BotInputSource.new(808, 1)]
		"arsenal_b":  # lance + blink vs axe + shield, random inputs on top of pickups
			match_seed = 77
			t.kit_p1 = SimStep.kit(SimStep.WEAPON_LANCE, SimStep.ABILITY_BLINK)
			t.kit_p2 = SimStep.kit(SimStep.WEAPON_SWORD, SimStep.ABILITY_SHRINK)
			srcs = [BotInputSource.new(909, 2), TestInputSources.RandomSource.new(111, 25)]
		"chakram_a":  # sim v13: chakram + blink vs axe + shield
			match_seed = 88
			t.kit_p1 = SimStep.kit(SimStep.WEAPON_CHAKRAM, SimStep.ABILITY_BLINK)
			t.kit_p2 = SimStep.kit(SimStep.WEAPON_AXE, SimStep.ABILITY_SHIELD)
			srcs = [BotInputSource.new(121, 2), BotInputSource.new(232, 2)]
		"chakram_b":  # chakram vs chakram, one of them on random inputs
			match_seed = 99
			t.kit_p1 = SimStep.kit(SimStep.WEAPON_CHAKRAM, SimStep.ABILITY_SHRINK)
			t.kit_p2 = SimStep.kit(SimStep.WEAPON_CHAKRAM, SimStep.ABILITY_BLINK)
			srcs = [BotInputSource.new(343, 2), TestInputSources.RandomSource.new(454, 20)]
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
		[-1, -1, false, -1, 27],  # (sim v8: a is higher but faces away from b: a bounce)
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
		_pass("joust rules: height face-to-face, lance-level back hits beat height, ceiling daze loses, facing away bounces")


## Two riders face to face in mid-air, a to the left of b; b `dy_px` lower than a (negative: higher).
static func _duel(t: SimTunables, gap_px: int, dy_px: int) -> MatchState:
	var s := SimStep.new_match(t, 1)
	var a := s.riders[0]
	var b := s.riders[1]
	for r in [a, b]:
		r.vx = 0
		r.vy = 0
		r.invuln = 0
		r.grounded = 0
		r.weapon = SimStep.WEAPON_LANCE
	a.x = 200 * SimConst.SUB
	b.x = a.x + gap_px * SimConst.SUB
	a.y = 140 * SimConst.SUB
	b.y = a.y + dy_px * SimConst.SUB
	a.facing = 1
	b.facing = -1
	return s


## Sim v8: angled dash, axe arc, sword parry, shield, temporary shield, blink, shrink, pickups.
func _check_arsenal() -> void:
	var t := SimTunables.new()
	var SUB := SimConst.SUB
	var bad := PackedStringArray()
	# Angled dash: down-forward moves as far down as forward.
	var s := _duel(t, 200, 0)
	var a := s.riders[0]
	var x0 := a.x
	var y0 := a.y
	SimStep.step(s, t, SimInput.dash(0, 1), SimInput.NONE)
	if not (a.x - x0 > 0 and a.y - y0 > 0 and (a.x - x0) == (a.y - y0)):
		bad.append("down dash moved %d,%d" % [a.x - x0, a.y - y0])
	# Axe: the swing hits a rider in front even when they are higher.
	s = _duel(t, 40, -16)
	s.riders[0].weapon = SimStep.WEAPON_AXE
	SimStep.step(s, t, SimInput.dash(1), SimInput.NONE)
	if s.riders[1].lives != t.lives:
		bad.append("axe hit during its wind-up")
	for i in t.axe_windup:
		s.riders[1].x = s.riders[0].x + 40 * SUB  # hold the target in front while it winds up
		s.riders[1].y = s.riders[0].y - 16 * SUB
		s.riders[1].vx = 0
		s.riders[1].vy = 0
		SimStep.step(s, t, SimInput.NONE, SimInput.NONE)
	if s.riders[1].lives != t.lives - 1 or s.riders[0].lives != t.lives:
		bad.append("axe swing: lives %d/%d" % [s.riders[0].lives, s.riders[1].lives])
	# ... but not behind it.
	s = _duel(t, 40, 0)
	s.riders[0].weapon = SimStep.WEAPON_AXE
	s.riders[0].facing = -1
	s.riders[0].atk = 5
	SimStep._collide(s, t)
	if s.riders[1].lives != t.lives:
		bad.append("axe hit behind itself")
	# Sword parry: an axe swing into a sword mid-swing, from the front: parried, the axe
	# staggered. (Against a lance, a swinging sword simply wins: see below.)
	s = _duel(t, 24, 0)
	s.riders[0].weapon = SimStep.WEAPON_AXE
	s.riders[0].atk = 5
	var sw := s.riders[1]
	sw.weapon = SimStep.WEAPON_SWORD
	sw.atk = 5
	SimStep._collide(s, t)
	if sw.lives != t.lives or s.riders[0].stun <= 0 or sw.ev_parry < 0:
		bad.append("parry: sword lives %d, attacker stun %d" % [sw.lives, s.riders[0].stun])
	# No parry from behind (sword facing away).
	s = _duel(t, 24, 0)
	s.riders[0].weapon = SimStep.WEAPON_AXE
	s.riders[0].atk = 5
	s.riders[1].weapon = SimStep.WEAPON_SWORD
	s.riders[1].atk = 5
	s.riders[1].facing = 1
	SimStep._collide(s, t)
	if s.riders[1].lives == t.lives:
		bad.append("parried a hit from behind")
	# v11 body contact with a blade: no heights. A lance hits an idle sword above it; a swing
	# beats a lance below it; two idle blades bounce (and say so); two swings clang.
	s = _duel(t, 20, -14)  # the sword (a) is 14 px higher
	s.riders[0].weapon = SimStep.WEAPON_SWORD
	SimStep._collide(s, t)
	if s.riders[0].lives != t.lives - 1 or s.riders[1].lives != t.lives:
		bad.append("lance didn't hit an idle sword above it")
	s = _duel(t, 20, -14)
	s.riders[0].weapon = SimStep.WEAPON_SWORD
	s.riders[0].dash_ticks = 3
	SimStep._collide(s, t)
	if s.riders[1].lives != t.lives - 1 or s.riders[0].lives != t.lives:
		bad.append("swinging sword lost to a lance")
	s = _duel(t, 20, 14)
	s.riders[0].weapon = SimStep.WEAPON_SWORD
	s.riders[1].weapon = SimStep.WEAPON_AXE
	SimStep._collide(s, t)
	if s.riders[0].lives != t.lives or s.riders[1].lives != t.lives or s.riders[0].ev_noswing != s.tick:
		bad.append("two idle blades didn't bounce")
	s = _duel(t, 20, 14)
	s.riders[0].weapon = SimStep.WEAPON_SWORD
	s.riders[1].weapon = SimStep.WEAPON_SWORD
	s.riders[0].dash_ticks = 3
	s.riders[1].dash_ticks = 3
	SimStep._collide(s, t)
	if s.riders[0].lives != t.lives or s.riders[1].lives != t.lives:
		bad.append("two swords swinging didn't clang")
	# A lance dashing into a swing (sword or axe arc) clangs.
	s = _duel(t, 20, 14)
	s.riders[0].weapon = SimStep.WEAPON_SWORD
	s.riders[0].dash_ticks = 3
	s.riders[1].dash_ticks = 3
	SimStep._collide(s, t)
	if s.riders[0].lives != t.lives or s.riders[1].lives != t.lives:
		bad.append("dashing lance vs sword swing didn't clang")
	s = _duel(t, 30, 0)
	s.riders[0].weapon = SimStep.WEAPON_AXE
	s.riders[0].atk = 5
	s.riders[1].dash_ticks = 3
	SimStep._collide(s, t)
	if s.riders[1].lives != t.lives:
		bad.append("axe swing cut through a lance dashing at it")
	# v12 attack directions: up / down beats level; up vs down clangs; through a parry too.
	# [a weapon, a dash_vy, b weapon, b dash_vy, expected: 1 a hits, -1 b hits, 0 clang]
	var L := SimStep.WEAPON_LANCE
	var X := SimStep.WEAPON_AXE
	var W := SimStep.WEAPON_SWORD
	for c in [[W, 1, W, 0, 1], [W, 0, W, -1, -1], [W, 1, W, -1, 0], [W, 0, W, 0, 0], [W, 1, W, 1, 0],
			[W, 0, L, 1, -1], [W, -1, L, 0, 1], [W, 1, L, -1, 0], [X, 0, L, 1, -1], [X, 1, L, 0, 1],
			[X, 0, W, -1, -1], [X, 1, W, 0, 1], [X, 1, X, 0, 1], [X, 1, X, -1, 0]]:
		s = _duel(t, 24, 0)
		for i in 2:
			var r := s.riders[i]
			r.weapon = c[i * 2]
			r.dash_vy = c[i * 2 + 1]
			r.dash_ticks = 2
			r.atk = 6
		SimStep._collide(s, t)
		var got := 0
		if s.riders[1].lives < t.lives:
			got = 1
		elif s.riders[0].lives < t.lives:
			got = -1
		if got != c[4]:
			bad.append("attack directions %s: got %d" % [str(c), got])
	# v13 chakram. Thrown at a rider 80 px away with `prep` applied to them on every tick.
	var throw_at := func(input: int, dx_px: int, dy_px: int, prep: Callable) -> MatchState:
		var m := _duel(t, dx_px, dy_px)
		m.riders[0].weapon = SimStep.WEAPON_CHAKRAM
		m.item_next = 100000
		var at := [m.riders[0].x, m.riders[0].y, m.riders[1].x, m.riders[1].y]
		for i in 60:
			for q in 2:  # both hang still, so only the chakram moves
				m.riders[q].x = at[q * 2]
				m.riders[q].y = at[q * 2 + 1]
				m.riders[q].vx = 0
				m.riders[q].vy = 0
			prep.call(m)
			SimStep.step(m, t, input if i == 0 else SimInput.NONE, SimInput.NONE)
			if m.riders[0].disc == SimStep.DISC_HELD and i > 0:
				break
		return m
	var none := func(_m: MatchState) -> void: pass
	s = throw_at.call(SimInput.DASH_RIGHT, 80, 0, none)
	if s.riders[1].lives != t.lives - 1 or s.riders[0].ev_catch < 0:
		bad.append("chakram: level throw lives %d catch %d" % [s.riders[1].lives, s.riders[0].ev_catch])
	s = throw_at.call(SimInput.DASH_RIGHT, 80, 50, none)
	if s.riders[1].lives != t.lives:
		bad.append("chakram: level throw hit a rider 50 px below")
	s = throw_at.call(SimInput.DASH_RIGHT | SimInput.DASH_DOWN, 60, 60, none)
	if s.riders[1].lives != t.lives - 1:
		bad.append("chakram: down throw missed on the diagonal")
	s = throw_at.call(SimInput.DASH_RIGHT, 150, 0, none)
	if s.riders[1].lives != t.lives:
		bad.append("chakram: hit beyond its range")
	# [throw input, target dy, defender's dash_vy, is it hit?]
	for c in [[SimInput.DASH_RIGHT, 0, 0, false], [SimInput.DASH_RIGHT, 0, 1, false],
			[SimInput.DASH_RIGHT | SimInput.DASH_DOWN, 60, 0, true], [SimInput.DASH_RIGHT | SimInput.DASH_DOWN, 60, -1, false]]:
		s = throw_at.call(c[0], 60, c[1], func(m: MatchState) -> void:
			m.riders[1].facing = -1
			m.riders[1].weapon = SimStep.WEAPON_SWORD  # its swing window, without a dash that moves it
			m.riders[1].atk = 5
			m.riders[1].dash_vy = c[2])
		if (s.riders[1].lives < t.lives) != c[3]:
			bad.append("chakram met by an attack %s: lives %d" % [str(c), s.riders[1].lives])
	s = _duel(t, 80, 0)  # hit in the wind-up: the throw is lost
	s.riders[0].weapon = SimStep.WEAPON_CHAKRAM
	SimStep.step(s, t, SimInput.DASH_RIGHT, SimInput.NONE)
	SimStep._strike(s, t, s.riders[0], s.riders[1], s.riders[1], s.riders[0], 1, 20 * SUB, 0)
	if s.riders[0].disc != SimStep.DISC_HELD or s.riders[0].dash_cd <= 0:
		bad.append("chakram: a hit in the wind-up didn't cancel the throw")
	# It comes back to where you blinked to, and can hit on the way.
	s = _duel(t, 0, 0)
	s.riders[0].weapon = SimStep.WEAPON_CHAKRAM
	s.riders[1].x = s.riders[0].x - 40 * SUB
	s.riders[1].y = s.riders[0].y
	s.riders[0].disc = SimStep.DISC_BACK
	s.riders[0].disc_x = s.riders[0].x + 40 * SUB
	s.riders[0].disc_y = s.riders[0].y
	s.riders[0].x -= 80 * SUB
	for i in 20:
		s.riders[1].x = s.riders[0].x + 40 * SUB
		s.riders[1].y = s.riders[0].y
		SimStep._discs(s, t)
	if s.riders[1].lives != t.lives - 1:
		bad.append("chakram: the way back didn't hit")
	if SimStep.offered_kit(SimStep.kit(SimStep.WEAPON_SWORD, 1)) != SimStep.kit(SimStep.WEAPON_CHAKRAM, 1):
		bad.append("the shelved sword is still on offer")
	# Height needs facing: higher but facing away is a bounce; directly above still counts.
	s = _duel(t, 20, 14)
	s.riders[0].facing = -1  # back to back: a is higher but faces away
	s.riders[1].facing = 1
	SimStep._collide(s, t)
	if s.riders[1].lives != t.lives or s.riders[0].lives != t.lives:
		bad.append("facing away still hit")
	s = _duel(t, 3, 30)
	s.riders[0].facing = -1
	SimStep._collide(s, t)
	if s.riders[1].lives != t.lives - 1:
		bad.append("stomp from straight above missed")
	# Axe wedge: a rider far below the swing's line is out of it, even when close.
	s = _duel(t, 10, 44)  # in reach, but 77 degrees below the swing's line
	s.riders[0].weapon = SimStep.WEAPON_AXE
	s.riders[0].atk = 5
	SimStep._collide(s, t)
	if s.riders[1].lives != t.lives:
		bad.append("axe hit outside its wedge")
	# A staggered rider loses even from above.
	s = _duel(t, 20, 10)
	s.riders[0].stun = 10
	SimStep._collide(s, t)
	if s.riders[0].lives != t.lives - 1:
		bad.append("staggered rider didn't lose")
	# Shield ability blocks the hit; the temporary shield takes it instead of the armor.
	s = _duel(t, 200, 10)
	s.riders[1].ability = SimStep.ABILITY_SHIELD
	SimStep.step(s, t, SimInput.NONE, SimInput.ABILITY)
	s.riders[0].x = s.riders[1].x - 20 * SUB
	s.riders[0].y = s.riders[1].y - 10 * SUB
	SimStep._collide(s, t)
	if s.riders[1].lives != t.lives or s.riders[1].ev_block < 0 or s.riders[1].ab_ticks != 0:
		bad.append("shield didn't block")
	s = _duel(t, 20, 10)
	s.riders[1].ward = 100
	SimStep._collide(s, t)
	if s.riders[1].lives != t.lives or s.riders[1].ward != 0 or s.riders[1].invuln == 0:
		bad.append("ward didn't absorb")
	# Blink: the dash's distance the way you face.
	s = _duel(t, 200, 0)
	x0 = s.riders[0].x
	SimStep.step(s, t, SimInput.ABILITY, SimInput.NONE)
	if s.riders[0].x - x0 - s.riders[0].vx != t.blink_dist or s.riders[0].ab_cd <= 0:
		bad.append("blink moved %d" % (s.riders[0].x - x0))
	# Shrink: a pass 28 px apart vertically misses while shrunk, hits at full size.
	for shrink in [false, true]:
		s = _duel(t, 20, 28)
		if shrink:
			s.riders[1].ability = SimStep.ABILITY_SHRINK
			s.riders[1].ab_ticks = 50
		SimStep._collide(s, t)
		var hit := s.riders[1].lives < t.lives
		if hit == shrink:
			bad.append("shrink=%s hit=%s" % [shrink, hit])
	# Pickups appear at item_first and work on touch.
	s = SimStep.new_match(t, 3)
	for i in t.item_first + 1:
		SimStep.step(s, t, SimInput.NONE, SimInput.NONE)
	if s.item_kind == SimStep.ITEM_NONE:
		bad.append("no pickup at item_first")
	else:
		var kind := s.item_kind
		var r := s.riders[0]
		r.x = s.item_x
		r.y = s.item_y
		r.vy = 0
		SimStep.step(s, t, SimInput.NONE, SimInput.NONE)
		if s.item_kind != SimStep.ITEM_NONE or r.ev_pickup < 0 or (kind == SimStep.ITEM_SPEED and r.speed == 0) \
				or (kind == SimStep.ITEM_WARD and r.ward == 0):
			bad.append("pickup kind %d not taken" % kind)
	if bad.is_empty():
		_pass("arsenal: angled dash, axe arc (front only), sword parry (front only), stagger, shield, temporary shield, blink, shrink, pickups, blade clashes, attack directions, chakram")
	else:
		_fail("arsenal: " + "; ".join(bad))


func _check_snapshot_roundtrip() -> void:
	var t := SimTunables.new()
	var s := SimStep.new_match(t, 99)
	for i in 300:
		SimStep.step(s, t, (i * 7) % 128, (i * 11) % 128)
	var a := s.to_array()
	var b := MatchState.from_array(a)
	var c := s.copy()
	if b.checksum() == s.checksum() and c.checksum() == s.checksum() and b.to_array() == a:
		_pass("snapshot round-trip (%d ints)" % a.size())
	else:
		_fail("snapshot round-trip changed the state")


func _check_repeatability() -> void:
	for sc in ["botbot_a", "random_c", "chakram_a", "chakram_b"]:
		var r1 := generate(sc)
		var r2 := generate(sc)
		if r1.inputs == r2.inputs and r1.final_hash == r2.final_hash and r1.checkpoints == r2.checkpoints:
			_pass("repeatable: %s (%d ticks, %s)" % [sc, r1.final_tick, SimHash.to_hex(r1.final_hash)])
		else:
			_fail("NOT repeatable: " + sc)


func _check_rollback() -> void:
	var r := generate("botbot_a")
	var t := r.make_tunables()
	var n := r.ticks()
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
