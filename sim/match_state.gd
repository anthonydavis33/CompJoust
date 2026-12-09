class_name MatchState
extends RefCounted
## The entire state of one round. Small on purpose: a snapshot is ~50 ints, so the
## rollback layer can save one every tick.

enum Phase { NORMAL, SINKING, OVERTIME, SUDDEN_DEATH, ENDED }

const RESULT_NONE := 0
const RESULT_P1 := 1
const RESULT_P2 := 2
const RESULT_DRAW := 3

const HEADER_COUNT := 8

var tick := 0  ## index of the next tick to simulate (= ticks simulated so far)
var phase: int = Phase.NORMAL
var result := RESULT_NONE
var rng := 1
var ground_top := SimConst.GROUND_Y
var lava_y := SimConst.LAVA_Y
var ev_bounce := -1  ## last tick an equal-height bounce happened
var sim_version := SimConst.SIM_VERSION
var riders: Array[RiderState] = [RiderState.new(), RiderState.new()]


func ground_solid() -> bool:
	return ground_top < lava_y


func to_array() -> PackedInt64Array:
	var a := PackedInt64Array()
	a.append(sim_version)
	a.append(tick)
	a.append(phase)
	a.append(result)
	a.append(rng)
	a.append(ground_top)
	a.append(lava_y)
	a.append(ev_bounce)
	riders[0].write_to(a)
	riders[1].write_to(a)
	return a


func load_array(a: PackedInt64Array) -> void:
	sim_version = a[0]
	tick = a[1]
	phase = a[2]
	result = a[3]
	rng = a[4]
	ground_top = a[5]
	lava_y = a[6]
	ev_bounce = a[7]
	var o := riders[0].read_from(a, HEADER_COUNT)
	riders[1].read_from(a, o)


static func from_array(a: PackedInt64Array) -> MatchState:
	var m := MatchState.new()
	m.load_array(a)
	return m


func copy_from(o: MatchState) -> void:
	sim_version = o.sim_version
	tick = o.tick
	phase = o.phase
	result = o.result
	rng = o.rng
	ground_top = o.ground_top
	lava_y = o.lava_y
	ev_bounce = o.ev_bounce
	riders[0].copy_from(o.riders[0])
	riders[1].copy_from(o.riders[1])


func copy() -> MatchState:
	var m := MatchState.new()
	m.copy_from(self)
	return m


## Desync-detection checksum of the full state.
func checksum() -> int:
	return SimHash.hash_array(to_array())
