class_name Game
extends Node2D
## One match on screen. Runs the sim at a fixed 60 Hz from _process, decoupled from
## the render rate; views only READ state (interpolated between the last two ticks).
##
## Modes: "bot" (touch/keyboard vs bot), "local2p" (two players on one keyboard),
##        "botbot" (watch), "replay" (play back a .cjr file and verify its hash).
##
## Debug keys: F1 overlay, F2 tunables menu, F3 pause, F4 single-step, F5 restart,
##             F6 replay speed (replay mode), Esc menu.

signal exit_requested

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
var debug_menu: DebugMenu

var _acc := 0.0
var _ended := false
var post_ticks := 0  ## visual ticks elapsed since the match ended (sim is frozen)
var _ui: CanvasLayer
var _dbg_button: Button
var _end_panel: PanelContainer
var _end_label: Label
var _last_warn_sec := -1
var _fxlog := OS.get_cmdline_user_args().has("--fxlog")  ## dev: print hit/dash events


func setup(p_mode: String, p_tunables: SimTunables, p_playback: Replay = null, p_bot_level: int = 1) -> void:
	mode = p_mode
	tunables = p_tunables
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
	_ui.add_child(_dbg_button)
	debug_menu = DebugMenu.new()
	debug_menu.game = self
	debug_menu.visible = false
	_ui.add_child(debug_menu)
	_build_end_panel()
	start_match()


func start_match() -> void:
	var match_seed: int
	if playback != null:
		tunables = playback.make_tunables()
		match_seed = playback.match_seed
	else:
		match_seed = randi() & 0x7FFFFFFF
	state = SimStep.new_match(tunables, match_seed)
	prev_state = state.copy()
	replay = Replay.new()
	replay.begin(tunables, match_seed, mode)
	sources = _make_sources()
	tainted = false
	_ended = false
	post_ticks = 0
	_acc = 0.0
	_last_warn_sec = -1
	_end_panel.visible = false
	if debug_menu.is_node_ready():
		debug_menu.refresh_values()


func _make_sources() -> Array[InputSource]:
	match mode:
		"local2p":
			return [HumanInputSource.new(0, true, self), HumanInputSource.new(1, false, self)]
		"botbot":
			return [BotInputSource.new(randi(), bot_level), BotInputSource.new(randi(), bot_level)]
		"replay":
			return [ReplayInputSource.new(playback), ReplayInputSource.new(playback)]
	return [HumanInputSource.new(0, true, self), BotInputSource.new(randi(), bot_level)]


# ---------------------------------------------------------------- loop

func _process(delta: float) -> void:
	if not paused:
		_acc += delta * speed
		var steps := 0
		var cap := MAX_STEPS_PER_FRAME * speed
		while _acc >= TICK_DT and steps < cap:
			_acc -= TICK_DT
			if _ended:
				_post_tick()
			else:
				_tick()
			steps += 1
		if steps >= cap:
			_acc = 0.0  # fell too far behind (debugger pause, hitch): drop time instead of spiralling
	alpha = clampf(_acc / TICK_DT, 0.0, 1.0) if (interpolate and not paused and not _ended) else 1.0
	arena.refresh()
	overlay.queue_redraw()
	hud.queue_redraw()


func _tick() -> void:
	if state.result != MatchState.RESULT_NONE:
		return
	if mode == "replay" and state.tick >= playback.inputs.size():
		_on_end()
		return
	var i0 := sources[0].poll(state, tunables, 0)
	var i1 := sources[1].poll(state, tunables, 1)
	prev_state.copy_from(state)
	SimStep.step(state, tunables, i0, i1)
	replay.record(i0, i1, state)
	_play_events()
	if state.result != MatchState.RESULT_NONE:
		_on_end()


## Tick used by views for animation and effect ages: the sim tick, plus the epilogue.
func view_tick() -> int:
	return state.tick + post_ticks


func is_over() -> bool:
	return _ended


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
		_end_panel.visible = true


func step_once() -> void:
	paused = true
	if _ended:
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
		if r.ev_dash == last:
			Sfx.play("dash")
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
	if state.ev_bounce == last:
		Sfx.play("bounce")
	# Countdown beeps before the ground sinks.
	var to_sink := tunables.normal_ticks - state.tick
	if to_sink > 0 and to_sink <= 180:
		var sec := (to_sink + 59) / 60
		if sec != _last_warn_sec:
			_last_warn_sec = sec
			Sfx.play("warn")


# ---------------------------------------------------------------- end of match

func _on_end() -> void:
	if _ended:
		return
	_ended = true
	if _fxlog:
		print("FX tick=%d end %s" % [state.tick, Replay.result_text(state.result)])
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
	return "Replay saved: " + path.get_file()


func quit_to_menu() -> void:
	# Keep a partial replay of abandoned matches: handy for reproducing bugs.
	if not _ended and mode != "replay" and state.tick > 60:
		replay.finish(state)
		_save_replay()
	exit_requested.emit()


func _build_end_panel() -> void:
	_end_panel = PanelContainer.new()
	_end_panel.position = Vector2(170, 212)  # below the zoomed-in winner
	_end_panel.size = Vector2(300, 140)
	_end_panel.custom_minimum_size = Vector2(300, 140)
	var v := VBoxContainer.new()
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	_end_panel.add_child(v)
	_end_label = Label.new()
	_end_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_end_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_end_label.custom_minimum_size = Vector2(280, 0)
	v.add_child(_end_label)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_child(row)
	var again := Button.new()
	again.text = "Watch again" if mode == "replay" else "Rematch"
	again.pressed.connect(start_match)
	row.add_child(again)
	var menu := Button.new()
	menu.text = "Menu"
	menu.pressed.connect(quit_to_menu)
	row.add_child(menu)
	_end_panel.visible = false
	_ui.add_child(_end_panel)


# ---------------------------------------------------------------- input & UI

## True if a touch at `pos` (logical coords) lands on UI and must not flap.
func ui_blocks(pos: Vector2) -> bool:
	if _end_panel.visible:
		return true
	if _dbg_button.get_global_rect().grow(4).has_point(pos):
		return true
	return debug_menu.visible and debug_menu.get_global_rect().has_point(pos)


func toggle_debug_menu() -> void:
	debug_menu.visible = not debug_menu.visible
	if debug_menu.visible:
		debug_menu.refresh_values()


func _unhandled_input(event: InputEvent) -> void:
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
	for s in sources:
		s.handle_event(event)


## Interpolated render position of rider `p` in logical pixels.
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
