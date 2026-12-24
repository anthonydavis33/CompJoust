class_name Game
extends Node2D
## One match on screen. Runs the sim at a fixed 60 Hz from _process, decoupled from
## the render rate; views only READ state (interpolated between the last two ticks).
##
## Modes: "bot" (touch/keyboard vs bot), "local2p" (two players on one keyboard),
##        "botbot" (watch), "replay" (play back a .cjr file and verify its hash),
##        "online" (vs a remote player through the match server, with rollback).
##
## Debug keys: F1 overlay, F2 tunables menu, F3 pause, F4 single-step, F5 restart,
##             F6 replay speed (replay mode), Esc menu.

signal exit_requested
signal search_requested  ## online: leave this opponent and find a new one

const TICK_DT := 1.0 / 60.0
const MAX_STEPS_PER_FRAME := 8
## Visual-only epilogue (VictoryView's sequence) before the results panel appears.
## Not part of the sim.
const POST_END_TICKS := 160  ## = VictoryView.PANEL_AT
const REPLAY_DIR := "user://replays"

var mode := "bot"
var tunables: SimTunables
var playback: Replay = null
var bot_level := 1

var state: MatchState
var prev_state: MatchState
var sources: Array[InputSource] = []
var replay: Replay
var alpha := 1.0
var paused := false
var interpolate := true
var tainted := false  ## a sim tunable changed mid-match: the replay can't reproduce it
var speed := 1

var arena: ArenaView
var overlay: DebugOverlay
var hud: Hud
var phrases: PhraseView
var debug_menu: DebugMenu

var _acc := 0.0
var _ended := false
var post_ticks := 0  ## visual ticks elapsed since the match ended (sim is frozen)
var intro_ticks := IntroView.TOTAL  ## visual ticks of the "P1 VS P2" intro (sim not started)
var skip_intro := OS.get_cmdline_user_args().has("--nointro")
var _ui: CanvasLayer
var _dbg_button: Button
var _end_panel: PanelContainer
var _end_label: Label
var _last_warn_sec := -1
var _fxlog := OS.get_cmdline_user_args().has("--fxlog")  ## dev: print hit/dash events

# Online
var net: NetClient = null
var _menu_btn: Button
var net_info := {}  ## the server's START message
var session: RollbackSession = null
var event := ""  ## offline: practise this event's rules (Events id)
var input_delay := 2
var local_bot := false  ## dev: a bot plays our side (automated network tests)
var auto_quit := false  ## dev: print a summary and quit when the match is settled
var auto_rematch := false  ## dev: instead of quitting, ask for a rematch (net_test -Rematches)
var net_result := {}  ## the server's RESULT message, once it arrives
var net_desync := {}
var net_note := ""  ## "opponent left" / "connection lost: ..."
var stalls := 0  ## ticks we couldn't advance (prediction window full)
var sync_skips := 0  ## frames slowed down to let the opponent catch up
var _cosmetics_backup: Array = []
var _replay_note := ""
var _frame := 0
var opp_left_tick := -1  ## online: the opponent disconnected mid-match; their inputs are NONE from this tick
var opp_gone := false  ## online: the opponent has left the server (no rematch possible)
var rematch := ""  ## online, after the match: "", "asked" (we did), "offered" (they did)
var _stall_since_ms := 0  ## when we last started waiting on the opponent's inputs (0 = not waiting)
var _again_btn: Button
var _report_btn: Button
var _report_tag_btn: Button
var pages: AccountPages  ## online with an account: for reporting the opponent's name
var _pause_panel: PanelContainer
var tutorial: TutorialView  ## mode "tutorial" only
var _new_btn: Button
const LAG_SHOW_MS := 300  ## waiting this long on the opponent shows the connection icon


## Online match from the server's START message. Must be called before the node enters the tree.
func setup_online(p_net: NetClient, info: Dictionary, p_delay: int, p_bot: bool, p_bot_level := 2) -> void:
	mode = "online"
	net = p_net
	net_info = info
	input_delay = p_delay
	local_bot = p_bot
	bot_level = p_bot_level
	tunables = SimTunables.new()
	tunables.apply_dict(info.get("tunables", {}))
	net.result_received.connect(_on_net_result)
	net.desync_reported.connect(func(d: Dictionary) -> void:
		if net_desync.is_empty():
			net_desync = d
		push_warning("DESYNC reported by server: %s" % str(d)))
	net.opponent_left.connect(_on_opponent_left)
	net.rematch_offered.connect(func() -> void:
		if rematch == "":
			rematch = "offered"
		_refresh_end_label())
	net.connection_lost.connect(func(why: String) -> void: _net_abort("Connection lost: " + why))
	# Show each player's own cosmetics: ours from our P1 loadout, theirs from the server.
	_cosmetics_backup = [Cosmetics.loadouts.duplicate(true), Cosmetics.arena.duplicate()]
	var me := Cosmetics.resolved_loadout(0)
	var them: Dictionary = (info.get("opponent_loadout", {}) as Dictionary).duplicate()
	var lp: int = info.get("player", 0)
	# Each player keeps their own look, even in a mirror match: a look-alike opponent gets a
	# red outline on this screen instead (enemy_outlined).
	Cosmetics.loadouts[0] = me if lp == 0 else them
	Cosmetics.loadouts[1] = them if lp == 0 else me
	var ar: Dictionary = info.get("arena", {})
	if not ar.is_empty():
		Cosmetics.arena = ar.duplicate()


func local_player() -> int:
	return session.local if session != null else 0


## True if player p is your opponent and looks like you (same mount and rider): drawn with
## a red outline so you can tell who the bad guy is. Not in local 2-player or replays.
func enemy_outlined(p: int) -> bool:
	if not (mode in ["bot", "online"]) or p == local_player():
		return false
	var a := Cosmetics.resolved_loadout(p)
	var b := Cosmetics.resolved_loadout(local_player())
	return a.get("mount") == b.get("mount") and a.get("rider") == b.get("rider")


func _exit_tree() -> void:
	if not _cosmetics_backup.is_empty():
		Cosmetics.loadouts = _cosmetics_backup[0]
		Cosmetics.arena = _cosmetics_backup[1]
		_cosmetics_backup = []


func setup(p_mode: String, p_tunables: SimTunables, p_playback: Replay = null, p_bot_level: int = 1) -> void:
	mode = p_mode
	tunables = p_tunables.copy()  # our own copy: the kits are set per match (start_match)
	if mode == "tutorial":  # no time pressure while learning: the ground never sinks
		tunables.normal_ticks = 36000
		tunables.sudden_death_tick = 36000
		tunables.hard_cap_tick = 54000
		skip_intro = true
	playback = p_playback
	bot_level = p_bot_level


func _ready() -> void:
	arena = ArenaView.new()
	arena.game = self
	add_child(arena)
	overlay = DebugOverlay.new()
	overlay.game = self
	overlay.visible = false
	add_child(overlay)

	var hud_layer := CanvasLayer.new()
	hud_layer.layer = 1
	add_child(hud_layer)
	hud = Hud.new()
	hud.game = self
	hud_layer.add_child(hud)
	phrases = PhraseView.new()
	phrases.game = self
	hud_layer.add_child(phrases)
	if net != null:
		phrases.limit = net.phrases
		net.said.connect(phrases.hear)

	_ui = CanvasLayer.new()
	_ui.layer = 2
	add_child(_ui)
	_dbg_button = Button.new()
	_dbg_button.text = "DBG"
	_dbg_button.focus_mode = Control.FOCUS_NONE
	_dbg_button.add_theme_font_size_override("font_size", 9)
	_dbg_button.position = Vector2(300, 22)
	_dbg_button.size = Vector2(40, 16)
	_dbg_button.modulate = Color(1, 1, 1, 0.5)
	_dbg_button.pressed.connect(toggle_debug_menu)
	_dbg_button.visible = not (mode in ["online", "tutorial"])  # live tunables would desync an online match
	_ui.add_child(_dbg_button)
	debug_menu = DebugMenu.new()
	debug_menu.game = self
	debug_menu.visible = false
	_ui.add_child(debug_menu)
	_build_end_panel()
	_build_pause_panel()
	if mode == "tutorial":
		tutorial = TutorialView.new()
		tutorial.game = self
		tutorial.finished.connect(func() -> void: exit_requested.emit())
		_ui.add_child(tutorial)
	start_match()


func start_match() -> void:
	var match_seed: int
	if playback != null:
		tunables = playback.make_tunables()
		match_seed = playback.match_seed
	elif mode == "online":
		match_seed = int(net_info.get("seed", 0))
	else:
		match_seed = randi() & 0x7FFFFFFF
		_pick_kits()
		Events.apply(tunables, event, match_seed)
	if mode == "online":
		session = RollbackSession.new(tunables, match_seed, int(net_info.get("player", 0)), input_delay)
		net.session = session
		state = session.state
		prev_state = session.prev
	else:
		state = SimStep.new_match(tunables, match_seed)
		prev_state = state.copy()
	replay = Replay.new()
	replay.begin(tunables, match_seed, mode)
	replay.meta["event"] = event_id()
	sources = _make_sources()
	_dress_bots()
	tainted = false
	_ended = false
	post_ticks = 0
	intro_ticks = IntroView.TOTAL if (mode == "replay" or skip_intro) else 0
	_acc = 0.0
	_last_warn_sec = -1
	_end_panel.visible = false
	phrases.new_match()
	if mode == "bot":
		phrases.bot_event("start")
	elif local_bot:  # dev: net_test checks that it arrives
		phrases.say(Phrases.LUCK)
	if debug_menu.is_node_ready():
		debug_menu.refresh_values()


## Offline: you play your kit; a bot gets a random one each match (both random in bot vs
## bot). Local 2P: both play the saved kit unless --kit2 is given. The tutorial dummy has the lance.
func _pick_kits() -> void:
	match mode:
		"bot":
			tunables.kit_p1 = Kit.mine()
			tunables.kit_p2 = Kit.for_bot()
		"botbot":
			var k1 := Kit._flag("--kit=")
			tunables.kit_p1 = k1 if k1 >= 0 else Kit.random_kit()
			tunables.kit_p2 = Kit.for_bot()
		"local2p":
			tunables.kit_p1 = Kit.mine()
			var k2 := Kit._flag("--kit2=")
			tunables.kit_p2 = k2 if k2 >= 0 else Kit.mine()
		"tutorial":
			tunables.kit_p1 = Kit.mine()
			tunables.kit_p2 = 0


## Bots wear random gear and play in a random arena, new for every match (user rule). The player's own loadouts are
## restored when the game screen closes (_exit_tree).
func _dress_bots() -> void:
	var bots: Array[int] = []
	match mode:
		"bot":
			bots = [1]
		"botbot":
			bots = [0, 1]
	if bots.is_empty():
		return
	if _cosmetics_backup.is_empty():
		_cosmetics_backup = [Cosmetics.loadouts.duplicate(true), Cosmetics.arena.duplicate()]
	for p in bots:
		if not Cosmetics.cmdline_fixed(p):
			Cosmetics.loadouts[p] = Cosmetics.random_loadout()
	if not Cosmetics.cmdline_arena():
		Cosmetics.arena = Cosmetics.random_arena()


func _make_sources() -> Array[InputSource]:
	match mode:
		"local2p":
			return [HumanInputSource.new(0, true, self), HumanInputSource.new(1, false, self)]
		"botbot":
			return [BotInputSource.new(randi(), bot_level), BotInputSource.new(randi(), bot_level)]
		"replay":
			return [ReplayInputSource.new(playback), ReplayInputSource.new(playback)]
		"tutorial":
			if OS.get_cmdline_user_args().has("--tutorialbot"):  # dev: a bot plays the tutorial (tests)
				return [BotInputSource.new(randi(), BotInputSource.HARD), TutorialDummy.new()]
			return [HumanInputSource.new(0, true, self), TutorialDummy.new()]
		"online":  # only our own side; the opponent's inputs come from the network
			if local_bot:
				return [BotInputSource.new(randi(), bot_level)]
			return [HumanInputSource.new(0, true, self)]
	return [HumanInputSource.new(0, true, self), BotInputSource.new(randi(), bot_level)]


# ---------------------------------------------------------------- loop

func _process(delta: float) -> void:
	_frame += 1
	if mode == "online" and not _ended and not in_intro() and _time_sync_skip():
		delta = 0.0  # we're ahead of the opponent: hold this frame so they catch up
	if not paused:
		_acc += delta * speed
		var steps := 0
		var cap := MAX_STEPS_PER_FRAME * speed
		while _acc >= TICK_DT and steps < cap:
			_acc -= TICK_DT
			if in_intro():
				_intro_tick()
			elif _ended:
				_post_tick()
			else:
				_tick()
			steps += 1
		if steps >= cap:
			_acc = 0.0  # fell too far behind (debugger pause, hitch): drop time instead of spiralling
	if mode == "bot" and not paused:
		phrases.bot_tick()
	if mode == "online" and net != null:
		session.apply_rollback()  # late remote inputs: fix the present before drawing it
		net.send_inputs()  # every frame, even when stalled or ended (redundant, unreliable)
		if not _ended and session.ended_confirmed():
			_on_end()
	alpha = clampf(_acc / TICK_DT, 0.0, 1.0) if (interpolate and not paused and not _ended and not in_intro()) else 1.0
	arena.refresh()
	overlay.queue_redraw()
	hud.queue_redraw()


func _tick() -> void:
	if mode == "online":
		_net_tick()
		return
	if state.result != MatchState.RESULT_NONE:
		return
	if mode == "replay" and state.tick >= playback.ticks():
		_on_end()
		return
	var i0 := sources[0].poll(state, tunables, 0)
	var i1 := sources[1].poll(state, tunables, 1)
	prev_state.copy_from(state)
	SimStep.step(state, tunables, i0, i1)
	replay.record(i0, i1, state)
	_play_events()
	if tutorial != null:
		tutorial.on_tick(state)
	if state.result != MatchState.RESULT_NONE:
		_on_end()


func _net_tick() -> void:
	session.apply_rollback()
	if not session.can_advance():
		stalls += 1
		if _stall_since_ms == 0:
			_stall_since_ms = Time.get_ticks_msec()
		return
	_stall_since_ms = 0
	session.advance(sources[0].poll(state, tunables, session.local))
	_play_events()


## Frame advantage over the opponent, in ticks: how far our sim runs ahead of theirs
## (their last reported tick plus the time that report spent travelling, about one RTT).
func frame_advantage() -> int:
	if net == null or session == null:
		return 0
	return state.tick - (net.opp_tick + int(net.rtt_ms() * 60 / 1000))


## The opponent's connection, for the icon over their rider: 0 fine, 1 lagging (we're
## waiting on their inputs), 2 gone (disconnected; their rider has no inputs).
func opponent_link() -> int:
	if mode != "online":
		return 0
	if opp_left_tick >= 0 or opp_gone:
		return 2
	if _stall_since_ms > 0 and Time.get_ticks_msec() - _stall_since_ms > LAG_SHOW_MS and not _ended:
		return 1
	return 0


func _on_opponent_left(d: Dictionary) -> void:
	if bool(d.get("in_match", false)) and not _ended:
		opp_left_tick = int(d.get("tick", state.tick))
		Sfx.play("warn")
	else:
		opp_gone = true
		rematch = ""
	_refresh_end_label()


func _time_sync_skip() -> bool:
	if opp_left_tick >= 0:
		return false  # nobody to wait for
	if net.opp_tick == 0 or frame_advantage() < 2 or _frame % 4 != 0:
		return false
	sync_skips += 1
	return true


func _on_net_result(res: Dictionary) -> void:
	net_result = res
	phrases.limit.new_round()  # the server's count started over when it sent this
	_add_report_button()
	if _ended:
		_refresh_end_label()


func _net_abort(why: String) -> void:
	if _ended:
		return
	net_note = why
	_ended = true
	post_ticks = POST_END_TICKS  # no victory sequence: the sim never reached a result
	_refresh_end_label()
	_show_end_panel()
	if auto_quit:
		_auto_quit_report()


func _refresh_end_label() -> void:
	var lines := PackedStringArray()
	if net_note != "":
		lines.append(net_note)
	else:
		lines.append(Replay.result_text(state.result).to_upper())
		if net_result.is_empty():
			lines.append("Waiting for the server to confirm ...")
		elif int(net_result.get("hash", -1)) == state.checksum() and int(net_result.get("tick", -1)) == state.tick:
			lines.append("against " + tagged_name(1 - local_player()))
		else:
			lines.append("SERVER RESULT DIFFERS: %s at tick %d" % [Replay.result_text(int(net_result.get("result", 0))), int(net_result.get("tick", 0))])
		if opp_left_tick >= 0:
			lines.append("Your opponent disconnected")
		if net_info.get("tourney", false):
			lines.append("+%d points for your guild" % tourney_points())
		lines.append(_replay_note)
	if not net_desync.is_empty():
		lines.append("Desync detected at tick %d" % int(net_desync.get("tick", 0)))
	if mode == "online":
		var can := net_note == "" and not opp_gone and opp_left_tick < 0 and not net_result.is_empty()
		match rematch:
			"asked":
				lines.append("Waiting for your opponent ...")
			"offered":
				lines.append("%s wants a rematch!" % tagged_name(1 - local_player()))
		if opp_gone and opp_left_tick < 0:
			lines.append("Your opponent left")
		if net_info.get("tourney", false):
			_again_btn.visible = false
			_new_btn.visible = false
			_menu_btn.text = "Back to the Tourney"
		elif _again_btn != null:
			_again_btn.visible = not net_info.get("bot", false)
			_new_btn.text = "Play again" if net_info.get("bot", false) else "New opponent"
			_again_btn.disabled = not can or rematch == "asked"
			_again_btn.text = "Accept rematch" if rematch == "offered" and can else "Rematch"
	_end_label.text = "\n".join(lines)
	if auto_quit and not net_result.is_empty():
		_auto_quit_report()


## Dev: one machine-readable line for tools/net_test, then quit.
func _auto_quit_report() -> void:
	print("NETRESULT player=%d result=%s tick=%d hash=%s server_tick=%d server_hash=%s match=%s rollbacks=%d max_depth=%d resim=%d stalls=%d sync_skips=%d desync=%s note=%s heard=%d vs=%s record=%s" % [
		local_player() + 1, Replay.result_text(state.result), state.tick, SimHash.to_hex(state.checksum()),
		int(net_result.get("tick", -1)), SimHash.to_hex(int(net_result.get("hash", 0))),
		"yes" if int(net_result.get("hash", -1)) == state.checksum() else "NO",
		session.rollbacks, session.max_depth, session.resimulated, stalls, sync_skips,
		"none" if net_desync.is_empty() else str(net_desync), net_note if net_note != "" else "-", phrases.heard,
		player_name(1 - local_player()).replace(" ", "_"), net_result.get("record", "")])
	auto_quit = false
	if auto_rematch:
		_request_rematch()
		return
	get_tree().create_timer(0.5).timeout.connect(func() -> void: get_tree().quit())


## Tick used by views for animation and effect ages: the sim tick, plus the epilogue.
func view_tick() -> int:
	return state.tick + post_ticks


func is_over() -> bool:
	return _ended


func in_intro() -> bool:
	return intro_ticks < IntroView.TOTAL


## Smooth intro time (ticks, fractional) for the camera and cards.
func intro_time() -> float:
	return intro_ticks + (clampf(_acc / TICK_DT, 0.0, 1.0) if not paused else 0.0)


func _intro_tick() -> void:
	intro_ticks += 1
	var u := intro_ticks % IntroView.SEG
	if intro_ticks < IntroView.VS_AT and u == IntroView.MOUNT_AT:
		Sfx.play("respawn")  # lands in the saddle
	elif intro_ticks < IntroView.VS_AT and u == IntroView.LEAP_AT:
		Sfx.play("flap")
	match intro_ticks:
		1, IntroView.P2_AT:
			Sfx.play("dash")
		IntroView.VS_AT:
			Sfx.play("hit")
		IntroView.TOTAL:
			Sfx.play("end")


## Display name of player p: your profile name, the opponent's (online), BOT, or PLAYER n.
func player_name(p: int) -> String:
	match mode:
		"online":
			if p == local_player():
				return Profile.player_name if Profile.has_name() else "YOU"
			var n := Profile.sanitize(str(net_info.get("opponent_name", "")), Profile.MAX_SHOWN)
			return n if n != "" else "OPPONENT"
		"bot":
			if p == 1:
				return "BOT"
		"botbot":
			return "BOT %d" % (p + 1)
		"tutorial":
			if p == 1:
				return "DUMMY"
		"replay":
			return "PLAYER %d" % (p + 1)
	if p == 0 and Profile.has_name():
		return Profile.player_name
	return "PLAYER %d" % (p + 1)


## The same with the guild's tag in front: "[OWL] Redderick".
func tagged_name(p: int) -> String:
	var t := str(net_info.get("tag" if p == local_player() else "opponent_tag", "")) if mode == "online" else ""
	return ("[%s] " % t if t != "" else "") + player_name(p)


## Name cards for the intro: [name, "P1  YOU", weapon name, weapon art]. The weapon is the
## equipped skin of the kit's weapon ("Void Axe"): what you are about to fight.
func intro_labels() -> Array:
	var out: Array = []
	for p in 2:
		var tag := "P%d" % (p + 1)
		if (mode == "online" and p == local_player()) or (mode in ["bot", "local2p"] and p == 0):
			tag += "  YOU"
		var slot: String = Hud.WEAPON_ICONS[state.riders[p].weapon]
		var skin := Cosmetics.item(p, slot)
		out.append([tagged_name(p).to_upper(), tag, skin.get("name", Kit.WEAPONS[state.riders[p].weapon][0]),
			Cosmetics.tex(skin, slot + ".png")])
	return out


## The event whose rules this match is played under: Events id, or "".
func event_id() -> String:
	var e: Variant = net_info.get("event") if mode == "online" else playback.meta.get("event") if playback != null else event
	return e if Events.valid(e) else ""


## Smooth epilogue time (ticks, fractional) for camera and animation easing.
func post_time() -> float:
	if not _ended:
		return 0.0
	return post_ticks + (clampf(_acc / TICK_DT, 0.0, 1.0) if not paused else 0.0)


func _post_tick() -> void:
	post_ticks += 1
	var has_loser: bool = not VictoryView.losers(state).is_empty()
	if post_ticks == VictoryView.BLINK_TICKS and has_loser:
		Sfx.play("hit")
		Sfx.play("lava")
	if post_ticks == VictoryView.BANNER_AT and state.result != MatchState.RESULT_NONE:
		Sfx.play("end")
	if post_ticks == POST_END_TICKS:
		if tutorial != null:
			tutorial.on_match_end(state.result == MatchState.RESULT_P1)
		else:
			_show_end_panel()


func step_once() -> void:
	paused = true
	if in_intro():
		_intro_tick()
	elif _ended:
		_post_tick()
	else:
		_tick()


func _play_events() -> void:
	var last := state.tick - 1
	if _fxlog:
		for p in 2:
			var r := state.riders[p]
			if r.ev_hit == last or r.ev_dash == last:
				print("FX tick=%d p=%d %s lives=%d x=%d y=%d" % [last, p, "hit" if r.ev_hit == last else "dash",
					r.lives, r.x / SimConst.SUB, r.y / SimConst.SUB])
	for r in state.riders:
		if r.ev_flap == last:
			Sfx.play("flap")
		if r.ev_dash == last and r.weapon != SimStep.WEAPON_CHAKRAM:
			Sfx.play("dash")
		if r.disc == SimStep.DISC_OUT and r.disc_t == tunables.chakram_windup:
			Sfx.play("throw")
		if r.ev_catch == last:
			Sfx.play("catch")
		if r.ev_knock == last:
			Sfx.play("parry")
		if r.ev_ceiling == last:
			Sfx.play("ceiling")
		if r.ev_hit == last:
			Sfx.play("hit")
		if r.ev_lava == last:
			Sfx.play("lava")
		if r.ev_grab == last:
			Sfx.play("grab")
		if r.ev_respawn == last:
			Sfx.play("respawn")
		if r.ev_dash == last and r.weapon == SimStep.WEAPON_AXE:
			Sfx.play("swing")
		if r.ev_parry == last:
			Sfx.play("parry")
		if r.ev_block == last:
			Sfx.play("block")
		if r.ev_ward == last:
			Sfx.play("ward")
		if r.ev_pickup == last:
			Sfx.play("pickup")
		if r.ev_ability == last:
			Sfx.play(["blink", "shrink", "shield"][r.ability])
	if state.ev_item == last:
		Sfx.play("item")
	if state.ev_bounce == last:
		Sfx.play("bounce")
	_buzz_events(last)
	if mode == "bot":
		if state.riders[0].ev_hit == last:
			phrases.bot_event("hit_you")
		elif state.riders[1].ev_hit == last:
			phrases.bot_event("got_hit")
	# Countdown beeps before the ground sinks.
	var to_sink := tunables.normal_ticks - state.tick
	if to_sink > 0 and to_sink <= 180:
		var sec := (to_sink + 59) / 60
		if sec != _last_warn_sec:
			_last_warn_sec = sec
			Sfx.play("warn")


## Vibration on the phone for what happened on tick `last`: strong when you are hit or
## fall into the lava or the hand, lighter when you hit the opponent, a tick on a lance clash.
## Off for replays and bot-vs-bot (nobody is playing).
func _buzz_events(last: int) -> void:
	if mode in ["replay", "botbot"]:
		return
	var me := local_player() if mode == "online" else 0
	for p in 2:
		var r := state.riders[p]
		var mine := p == me or mode == "local2p"
		if r.ev_hit == last:
			Sfx.buzz(70 if mine else 35, 1.0 if mine else 0.5)
		if mine and (r.ev_lava == last or r.ev_grab == last):
			Sfx.buzz(110, 1.0)
		if mine and (r.ev_parry == last or r.ev_block == last or r.ev_ward == last):
			Sfx.buzz(40, 0.7)
	if state.ev_bounce == last:
		Sfx.buzz(20, 0.4)


# ---------------------------------------------------------------- end of match

func _on_end() -> void:
	if _ended:
		return
	_ended = true
	if _fxlog:
		print("FX tick=%d end %s" % [state.tick, Replay.result_text(state.result)])
	if mode == "tutorial":
		return  # no replay; TutorialView takes over after the victory sequence
	if mode == "online":
		replay = session.build_replay("online")
		_replay_note = _save_replay()
		_refresh_end_label()
		return
	if mode == "bot":
		phrases.limit.new_round()
		phrases.bot_event("end")
	replay.finish(state)
	var lines := PackedStringArray()
	lines.append(Replay.result_text(state.result).to_upper())
	if mode == "replay":
		var ok := state.checksum() == playback.final_hash and state.tick == playback.final_tick
		lines.append("REPLAY VERIFIED  %s" % SimHash.to_hex(state.checksum()) if ok
			else "REPLAY MISMATCH  got %s expected %s" % [SimHash.to_hex(state.checksum()), SimHash.to_hex(playback.final_hash)])
	else:
		lines.append(_save_replay())
	_end_label.text = "\n".join(lines)
	# The panel appears after POST_END_TICKS of epilogue (see _post_tick).


func _save_replay() -> String:
	if tainted:
		return "Replay not saved: sim tunables changed mid-match"
	DirAccess.make_dir_recursive_absolute(REPLAY_DIR)
	var stamp := Time.get_datetime_string_from_system().replace(":", "-").replace("T", "_")
	var path := "%s/%s_%s.%s" % [REPLAY_DIR, stamp, mode, Replay.EXTENSION]
	var err := replay.save(path)
	if err != OK:
		return "Replay save failed: " + error_string(err)
	return "Replay saved"


func _request_rematch() -> void:
	if mode != "online":
		start_match()
		return
	if rematch == "asked":
		return
	rematch = "asked"
	net.request_rematch()
	_refresh_end_label()


## What this Tourney match brings, as the account server counts it (backend/fwso.js RUN_POINTS).
func tourney_points() -> int:
	var won := {MatchState.RESULT_P1: 0, MatchState.RESULT_P2: 1}.get(state.result, -1) as int
	return (70 if won < 0 else 100 if won == local_player() else 40) / (2 if net_info.get("bot", false) else 1)


func _new_opponent() -> void:
	if net != null:
		net.leave()
	search_requested.emit()


func quit_to_menu() -> void:
	if mode == "online":
		if net != null:
			net.leave()
		exit_requested.emit()
		return
	# Keep a partial replay of abandoned matches: handy for reproducing bugs.
	if not _ended and not (mode in ["replay", "tutorial"]) and state.tick > 60:
		replay.finish(state)
		_save_replay()
	exit_requested.emit()


## Phone: the app went to the background (home button, call, notification opened).
## Online you leave the match (your rider plays on with no inputs and falls); offline the
## game pauses, with a panel to resume.
func _notification(what: int) -> void:
	if what != NOTIFICATION_APPLICATION_PAUSED or _ended:
		return
	if mode == "online":
		if net != null:
			net.leave()
		_net_abort("You left the match (the app was closed)")
	elif mode in ["bot", "local2p", "tutorial"]:
		set_paused_panel(true)


func set_paused_panel(on: bool) -> void:
	paused = on
	_pause_panel.visible = on


func _build_pause_panel() -> void:
	_pause_panel = PanelContainer.new()
	_pause_panel.theme = UiStyle.theme()  # a CanvasLayer doesn't inherit the window's theme
	_pause_panel.position = Vector2(220, 120)
	_pause_panel.custom_minimum_size = Vector2(200, 110)
	var v := VBoxContainer.new()
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	_pause_panel.add_child(v)
	var l := Label.new()
	l.text = "PAUSED"
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", 20)
	l.add_theme_color_override("font_color", UiStyle.GOLD)
	v.add_child(l)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_child(row)
	var go := Button.new()
	go.text = "Resume"
	go.pressed.connect(set_paused_panel.bind(false))
	row.add_child(go)
	var menu := Button.new()
	menu.text = "Menu"
	menu.pressed.connect(quit_to_menu)
	row.add_child(menu)
	_pause_panel.visible = false
	_ui.add_child(_pause_panel)


## The results panel goes above or below the zoomed-in winner, whichever side is clear:
## the band between the two places (y 118..242) is taller than the zoomed rider.
func _show_end_panel() -> void:
	var sy := hud.winner_screen_y(VictoryView.winner(state)) if hud != null else 180.0
	_end_panel.position = Vector2(150, 8 if sy > 180.0 else 242)
	_end_panel.visible = true
	_place_report_button()


## Beside the results panel, away from the buttons people press in a hurry.
func _add_report_button() -> void:
	var record := str(net_result.get("record", ""))
	var who := Profile.sanitize(str(net_info.get("opponent_name", "")), Profile.MAX_SHOWN)
	if pages == null or record == "" or who == "" or _report_btn != null or net_info.get("bot", false):
		return
	_report_btn = Button.new()
	_report_btn.theme = UiStyle.theme()
	_report_btn.add_theme_font_size_override("font_size", 10)
	_report_btn.custom_minimum_size = Vector2(76, 24)
	_ui.add_child(_report_btn)
	pages.report_button(_report_btn, func() -> String: return await pages.account.report_name(record, who))
	var guild_tag := str(net_info.get("opponent_tag", ""))
	if guild_tag != "":
		_report_tag_btn = _report_btn.duplicate(0)
		_ui.add_child(_report_tag_btn)
		pages.report_button(_report_tag_btn, func() -> String: return await pages.account.report("report_guild", {"match": record, "tag": guild_tag}), "Report tag")
	_place_report_button()


func _place_report_button() -> void:
	if _report_btn != null:
		_report_btn.visible = _end_panel.visible
		_report_btn.position = _end_panel.position + Vector2(-82, 4)
	if _report_tag_btn != null:
		_report_tag_btn.visible = _end_panel.visible
		_report_tag_btn.position = _end_panel.position + Vector2(-82, 34)


func end_panel_shown() -> bool:
	return _end_panel != null and _end_panel.visible


func end_panel_rect() -> Rect2:
	return _end_panel.get_rect()


func _build_end_panel() -> void:
	_end_panel = PanelContainer.new()
	_end_panel.theme = UiStyle.theme()
	_end_panel.position = Vector2(150, 242)  # (placed when shown: _show_end_panel)
	_end_panel.size = Vector2(340, 110)
	_end_panel.custom_minimum_size = Vector2(340, 110)
	var v := VBoxContainer.new()
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	_end_panel.add_child(v)
	_end_label = Label.new()
	_end_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_end_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_end_label.custom_minimum_size = Vector2(320, 0)
	v.add_child(_end_label)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_child(row)
	var again := Button.new()
	again.text = "Watch again" if mode == "replay" else "Rematch"
	again.pressed.connect(_request_rematch)
	row.add_child(again)
	_again_btn = again
	if mode == "online":
		_new_btn = Button.new()
		_new_btn.text = "New opponent"
		_new_btn.pressed.connect(_new_opponent)
		row.add_child(_new_btn)
	var menu := Button.new()
	menu.text = "Menu"
	menu.pressed.connect(quit_to_menu)
	row.add_child(menu)
	_menu_btn = menu
	_end_panel.visible = false
	_ui.add_child(_end_panel)


# ---------------------------------------------------------------- input & UI

## The on-screen ability button (touch player only), logical px. A raised square button,
## unlike the round glowing pickups on the field.
const ABILITY_BTN_RECT := Rect2(290, 296, 60, 44)
const ABILITY_BTN := Vector2(320, 318)  ## its centre


## Which player the touch controls drive (the ability button shows their ability).
func touch_player() -> int:
	return local_player() if mode == "online" else 0


func shows_ability_button() -> bool:
	return tunables.abilities_on != 0 and mode in ["bot", "local2p", "online", "tutorial"] \
		and not in_intro() and not _ended and not (tutorial != null and not tutorial.ability_unlocked())


## A touch on the ability button: use the ability (and don't flap).
func ability_button_hit(pos: Vector2, p: int) -> bool:
	if p != 0 or not shows_ability_button() or _end_panel.visible or _pause_panel.visible:
		return false
	return ABILITY_BTN_RECT.grow(6.0).has_point(pos)


## True if a touch at `pos` (logical coords) lands on UI and must not flap.
func ui_blocks(pos: Vector2) -> bool:
	if _end_panel.visible or _pause_panel.visible:
		return true
	if tutorial != null and tutorial.blocks(pos):
		return true
	if _dbg_button.get_global_rect().grow(4).has_point(pos):
		return true
	return debug_menu.visible and debug_menu.get_global_rect().has_point(pos)


func toggle_debug_menu() -> void:
	debug_menu.visible = not debug_menu.visible
	if debug_menu.visible:
		debug_menu.refresh_values()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and mode == "online" \
			and event.physical_keycode in [KEY_F2, KEY_F3, KEY_F4, KEY_F5, KEY_F6]:
		return  # no pausing, stepping, restarting or live tunables in an online match
	if event is InputEventKey and event.pressed and not event.echo:
		var handled := true
		match event.physical_keycode:
			KEY_F1:
				overlay.visible = not overlay.visible
			KEY_F2:
				toggle_debug_menu()
			KEY_F3:
				paused = not paused
			KEY_F4:
				step_once()
			KEY_F5:
				start_match()
			KEY_F6:
				speed = 1 if speed >= 8 else speed * 2
			KEY_ESCAPE:
				quit_to_menu()
			_:
				handled = false
		if handled:
			get_viewport().set_input_as_handled()
			return
	if paused:
		return
	if event is InputEventScreenTouch and event.pressed and phrases.touch(event.position):
		return
	for s in sources:
		s.handle_event(event)


## Interpolated render position of rider `p` in logical pixels.
## The flying chakram of player p, in game px, interpolated like the riders.
func render_disc(p: int) -> Vector2:
	var b := state.riders[p]
	var a := prev_state.riders[p]
	var cur := Vector2(b.disc_x, b.disc_y) / SimConst.SUB
	if alpha >= 1.0 or a.disc < SimStep.DISC_WINDUP:
		return cur
	var from := Vector2(SimConst.wrap_delta(a.disc_x - b.disc_x), a.disc_y - b.disc_y) / SimConst.SUB
	return cur + from * (1.0 - alpha)


func render_pos(p: int) -> Vector2:
	var b := state.riders[p]
	var cur := Vector2(b.x, b.y) / SimConst.SUB
	if alpha >= 1.0:
		return cur
	var a := prev_state.riders[p]
	var dx := SimConst.wrap_delta(b.x - a.x)
	var dy := b.y - a.y
	if absi(dx) > 40 * SimConst.SUB or absi(dy) > 40 * SimConst.SUB:
		return cur  # teleport (respawn): don't smear
	var x := fposmod((a.x + dx * alpha) / SimConst.SUB, SimConst.ARENA_W / SimConst.SUB)
	var y := (a.y + dy * alpha) / SimConst.SUB
	return Vector2(x, y)
