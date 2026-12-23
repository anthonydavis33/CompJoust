extends Node
## Autoload "Sfx": sound effects (placeholder tones synthesized at startup, no asset files),
## music (art/audio/, made by tools/audio/make_music.py), haptics, and the audio settings
## (user://settings.cfg). Client-side only: floats and engine RNG are fine here.

const RATE := 22050
const VOICES := 8
const SETTINGS_PATH := "user://settings.cfg"
const TRACKS := {"menu": "res://art/audio/music_menu.wav", "battle": "res://art/audio/music_battle.wav"}
const FADE := 0.6  ## seconds to cross-fade between tracks

## Settings (0..1 volumes); change with set_setting().
var music_volume := 0.6
var sfx_volume := 0.8
var haptics := true

var muted := false
var _streams := {}
var _players: Array[AudioStreamPlayer] = []
var _next := 0
var _music: Array[AudioStreamPlayer] = []  ## two players for cross-fades
var _music_on := 0
var _track := ""


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for bus in ["Music", "SFX"]:
		AudioServer.add_bus()
		var i := AudioServer.bus_count - 1
		AudioServer.set_bus_name(i, bus)
		AudioServer.set_bus_send(i, "Master")
	_load_settings()
	_streams["flap"] = _tone(200.0, 120.0, 0.06, 0.35, 0.22)
	_streams["ceiling"] = _tone(1500.0, 500.0, 0.14, 0.45, 0.55)
	_streams["hit"] = _tone(320.0, 60.0, 0.28, 0.75, 0.75)
	_streams["bounce"] = _tone(900.0, 1300.0, 0.09, 0.1, 0.4)
	_streams["dash"] = _tone(350.0, 950.0, 0.13, 0.6, 0.35)
	_streams["lava"] = _tone(140.0, 40.0, 0.5, 0.9, 0.65)
	_streams["grab"] = _tone(90.0, 45.0, 0.45, 0.35, 0.75)
	_streams["respawn"] = _tone(500.0, 1000.0, 0.16, 0.0, 0.3)
	_streams["warn"] = _tone(700.0, 700.0, 0.08, 0.0, 0.25)
	_streams["end"] = _tone(300.0, 650.0, 0.6, 0.0, 0.4)
	_streams["click"] = _tone(1200.0, 900.0, 0.03, 0.0, 0.25)
	# Arsenal (sim v8)
	_streams["swing"] = _tone(600.0, 180.0, 0.16, 0.85, 0.4)  # axe whoosh
	_streams["throw"] = _tone(500.0, 1100.0, 0.14, 0.6, 0.35)  # chakram leaves the hand
	_streams["catch"] = _tone(1500.0, 1900.0, 0.05, 0.05, 0.25)
	_streams["parry"] = _tone(2400.0, 1700.0, 0.18, 0.15, 0.55)  # sword ring
	_streams["block"] = _tone(260.0, 420.0, 0.2, 0.3, 0.55)  # shield thud
	_streams["blink"] = _tone(1800.0, 300.0, 0.14, 0.2, 0.3)
	_streams["shrink"] = _tone(900.0, 1800.0, 0.2, 0.0, 0.3)
	_streams["shield"] = _tone(400.0, 800.0, 0.18, 0.05, 0.3)
	_streams["pickup"] = _tone(700.0, 1600.0, 0.2, 0.0, 0.35)
	_streams["ward"] = _tone(1300.0, 500.0, 0.25, 0.25, 0.5)  # temporary shield breaks
	_streams["item"] = _tone(1000.0, 1200.0, 0.1, 0.0, 0.18)  # a pickup appears
	for i in VOICES:
		var p := AudioStreamPlayer.new()
		p.bus = "SFX"
		add_child(p)
		_players.append(p)
	for i in 2:
		var m := AudioStreamPlayer.new()
		m.bus = "Music"
		m.volume_db = -80.0
		add_child(m)
		_music.append(m)
	_apply()


func play(sound: String) -> void:
	if muted or not _streams.has(sound):
		return
	var p := _players[_next]
	_next = (_next + 1) % _players.size()
	p.stream = _streams[sound]
	p.play()


## Start a music track ("menu", "battle"), or "" for silence, cross-fading from the current one.
## Asking for the track already playing does nothing.
func music(track: String) -> void:
	if track == _track:
		return
	_track = track
	var old := _music[_music_on]
	if old.playing:
		var tw := create_tween()
		tw.tween_property(old, "volume_db", -80.0, FADE).set_trans(Tween.TRANS_SINE)
		tw.tween_callback(old.stop)
	if track == "" or not TRACKS.has(track) or not ResourceLoader.exists(TRACKS[track]):
		return
	_music_on = 1 - _music_on
	var p := _music[_music_on]
	var w := load(TRACKS[track]) as AudioStreamWAV
	if w != null:
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_begin = 0
		w.loop_end = int(w.get_length() * w.mix_rate)
	p.stream = w
	p.volume_db = -30.0
	p.play()
	create_tween().tween_property(p, "volume_db", 0.0, FADE).set_trans(Tween.TRANS_SINE)


## A short vibration (phones only; off in settings = nothing). `strength` 0..1.
func buzz(ms: int, strength: float = 1.0) -> void:
	if haptics and OS.has_feature("mobile"):
		Input.vibrate_handheld(ms, clampf(strength, 0.05, 1.0))


## Change a setting ("music", "sfx" volume 0..1; "haptics" bool), apply it and save.
func set_setting(key: String, value: Variant) -> void:
	match key:
		"music":
			music_volume = clampf(float(value), 0.0, 1.0)
		"sfx":
			sfx_volume = clampf(float(value), 0.0, 1.0)
		"haptics":
			haptics = bool(value)
	_apply()
	var cf := ConfigFile.new()
	cf.load(SETTINGS_PATH)
	cf.set_value("audio", "music", music_volume)
	cf.set_value("audio", "sfx", sfx_volume)
	cf.set_value("audio", "haptics", haptics)
	cf.save(SETTINGS_PATH)


func _load_settings() -> void:
	var cf := ConfigFile.new()
	if cf.load(SETTINGS_PATH) == OK:
		music_volume = float(cf.get_value("audio", "music", music_volume))
		sfx_volume = float(cf.get_value("audio", "sfx", sfx_volume))
		haptics = bool(cf.get_value("audio", "haptics", haptics))


func _apply() -> void:
	for pair in [["Music", music_volume], ["SFX", sfx_volume]]:
		var i := AudioServer.get_bus_index(pair[0])
		AudioServer.set_bus_mute(i, pair[1] <= 0.001)
		AudioServer.set_bus_volume_db(i, linear_to_db(pair[1]))


func _tone(f0: float, f1: float, dur: float, noise: float, vol: float) -> AudioStreamWAV:
	var n := int(dur * RATE)
	var data := PackedByteArray()
	data.resize(n * 2)
	var rng := RandomNumberGenerator.new()
	rng.seed = 1234
	var ph := 0.0
	for i in n:
		var k := float(i) / n
		ph += lerpf(f0, f1, k) / RATE
		var s := sin(TAU * ph)
		s = signf(s) * 0.5 + s * 0.5
		var v := lerpf(s, rng.randf_range(-1.0, 1.0), noise)
		var env := (1.0 - k) * (1.0 - k) * minf(1.0, i / 40.0)
		data.encode_s16(i * 2, int(clampf(v * env * vol, -1.0, 1.0) * 32767.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.stereo = false
	w.data = data
	return w
