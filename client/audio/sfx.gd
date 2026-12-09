extends Node
## Autoload "Sfx". Placeholder sound effects synthesized at startup (no asset files).
## Client-side only: floats and engine RNG are fine here.

const RATE := 22050
const VOICES := 8

var muted := false
var _streams := {}
var _players: Array[AudioStreamPlayer] = []
var _next := 0


func _ready() -> void:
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
	for i in VOICES:
		var p := AudioStreamPlayer.new()
		add_child(p)
		_players.append(p)


func play(sound: String) -> void:
	if muted or not _streams.has(sound):
		return
	var p := _players[_next]
	_next = (_next + 1) % _players.size()
	p.stream = _streams[sound]
	p.play()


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
