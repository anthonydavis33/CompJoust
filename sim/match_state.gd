class_name MatchState
extends RefCounted
## The entire state of one round. Small on purpose: a snapshot is ~100 ints, so the
## rollback layer can save one every tick.

enum Phase { NORMAL, SINKING, OVERTIME, SUDDEN_DEATH, ENDED }

const RESULT_NONE := 0
const RESULT_P1 := 1
const RESULT_P2 := 2
const RESULT_DRAW := 3

const HEADER_COUNT := 14

var tick := 0  ## index of the next tick to simulate (= ticks simulated so far)
var phase: int = Phase.NORMAL
var result := RESULT_NONE
var rng := 1
var ground_top := SimConst.GROUND_Y
var lava_y := SimConst.LAVA_Y
var ev_bounce := -1  ## last tick an equal-height bounce happened
var sim_version := SimConst.SIM_VERSION
# The pickup on the field (one at a time): SimStep.ITEM_* (0 = none), where, ticks left.
var item_kind := 0
var item_x := 0
var item_y := 0
var item_ticks := 0
var item_next := 0  ## tick the next pickup appears (while none is on the field)
var ev_item := -1  ## last tick a pickup appeared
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
	a.append(item_kind)
	a.append(item_x)
	a.append(item_y)
	a.append(item_ticks)
	a.append(item_next)
	a.append(ev_item)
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
	item_kind = a[8]
	item_x = a[9]
	item_y = a[10]
	item_ticks = a[11]
	item_next = a[12]
	ev_item = a[13]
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
	item_kind = o.item_kind
	item_x = o.item_x
	item_y = o.item_y
	item_ticks = o.item_ticks
	item_next = o.item_next
	ev_item = o.ev_item
	riders[0].copy_from(o.riders[0])
	riders[1].copy_from(o.riders[1])


func copy() -> MatchState:
	var m := MatchState.new()
	m.copy_from(self)
	return m


## Desync-detection checksum of the full state.
func checksum() -> int:
	return SimHash.hash_array(to_array())
