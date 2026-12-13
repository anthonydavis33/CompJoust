class_name Replay
extends RefCounted
## Match input log. A replay is everything needed to re-simulate a match exactly:
## sim version, seed, sim tunables (which include both players' kits), and the inputs.
## Hash checkpoints every CHECKPOINT_INTERVAL ticks pinpoint where a desync starts.
##
## Binary format (little-endian), see DESIGN.md "Replay format":
##   "CJRP" | u32 format_version | u32 sim_version | i64 seed
##   u32 n_tunables | n × (pascal_string key, i64 value)       (sorted by key)
##   pascal_string meta_json
##   u32 n_ticks | 2 × n_ticks bytes (per tick: P1 input, P2 input)   (format 2; format 1 packed
##                 both 4-bit inputs into one byte per tick)
##   u32 n_checkpoints | n × i64 hash
##   i64 final_tick | i64 final_hash | u32 result

const MAGIC := "CJRP"
const FORMAT_VERSION := 2
const CHECKPOINT_INTERVAL := 60
const EXTENSION := "cjr"

var format_version := FORMAT_VERSION
var sim_version := SimConst.SIM_VERSION
var match_seed := 0
var tunables := {}
var inputs := PackedByteArray()  ## 2 bytes per tick: P1, P2
var checkpoints := PackedInt64Array()
var final_tick := 0
var final_hash := 0
var result := MatchState.RESULT_NONE
var meta := {}


func begin(t: SimTunables, p_seed: int, mode: String) -> void:
	match_seed = p_seed
	tunables = t.to_sim_dict()
	inputs = PackedByteArray()
	checkpoints = PackedInt64Array()
	meta = {
		"mode": mode,
		"created": Time.get_datetime_string_from_system(),
		"platform": OS.get_name(),
	}


## Call once per simulated tick, after SimStep.step.
func record(in0: int, in1: int, after: MatchState) -> void:
	inputs.append(in0 & SimInput.MASK)
	inputs.append(in1 & SimInput.MASK)
	if ticks() % CHECKPOINT_INTERVAL == 0:
		checkpoints.append(after.checksum())


func finish(s: MatchState) -> void:
	final_tick = s.tick
	final_hash = s.checksum()
	result = s.result


func ticks() -> int:
	return inputs.size() / 2


func input_at(tick: int, idx: int) -> int:
	if tick < 0 or tick >= ticks():
		return SimInput.NONE
	return inputs[tick * 2 + idx] & SimInput.MASK


func make_tunables() -> SimTunables:
	var t := SimTunables.new()
	t.apply_dict(tunables)
	return t


func save(path: String) -> Error:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_buffer(MAGIC.to_ascii_buffer())
	f.store_32(format_version)
	f.store_32(sim_version)
	f.store_64(match_seed)
	var keys := tunables.keys()
	keys.sort()
	f.store_32(keys.size())
	for k in keys:
		f.store_pascal_string(str(k))
		f.store_64(int(tunables[k]))
	f.store_pascal_string(JSON.stringify(meta))
	f.store_32(ticks())
	f.store_buffer(inputs)
	f.store_32(checkpoints.size())
	for h in checkpoints:
		f.store_64(h)
	f.store_64(final_tick)
	f.store_64(final_hash)
	f.store_32(result)
	f.close()
	return OK


static func load_file(path: String) -> Replay:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return null
	if f.get_buffer(4).get_string_from_ascii() != MAGIC:
		return null
	var r := Replay.new()
	r.format_version = f.get_32()
	if r.format_version != FORMAT_VERSION:
		return null
	r.sim_version = f.get_32()
	r.match_seed = f.get_64()
	var n := f.get_32()
	for i in n:
		var k := f.get_pascal_string()
		r.tunables[k] = f.get_64()
	var m: Variant = JSON.parse_string(f.get_pascal_string())
	r.meta = m if m is Dictionary else {}
	var n_ticks := f.get_32()
	r.inputs = f.get_buffer(n_ticks * 2)
	var n_cp := f.get_32()
	for i in n_cp:
		r.checkpoints.append(f.get_64())
	r.final_tick = f.get_64()
	r.final_hash = f.get_64()
	r.result = f.get_32()
	return r


static func result_text(res: int) -> String:
	match res:
		MatchState.RESULT_P1:
			return "P1 wins"
		MatchState.RESULT_P2:
			return "P2 wins"
		MatchState.RESULT_DRAW:
			return "Draw"
	return "unfinished"
