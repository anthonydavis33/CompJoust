class_name SimInput
extends RefCounted
## Per-tick input for one player: a 7-bit field. The sim never sees screen
## coordinates; touch/keyboard translation lives entirely in the client.
##
## A dash is any dash bit: left/right pick the direction, up/down tilt it 45 degrees.
## Up or down alone dashes diagonally the way the rider is facing.

const NONE := 0
const FLAP_LEFT := 1
const FLAP_RIGHT := 2
const DASH_LEFT := 4
const DASH_RIGHT := 8
const DASH_UP := 16
const DASH_DOWN := 32
const ABILITY := 64
const MASK := 127


## -1, 0 or +1. Both flap bits set cancel out (no flap).
static func flap_dir(input: int) -> int:
	return _dir((input & FLAP_LEFT) != 0, (input & FLAP_RIGHT) != 0)


## -1, 0 or +1. Both dash bits set cancel out (no dash).
static func dash_dir(input: int) -> int:
	return _dir((input & DASH_LEFT) != 0, (input & DASH_RIGHT) != 0)


## -1 up, +1 down, 0 level. Both set cancel out.
static func dash_vdir(input: int) -> int:
	return _dir((input & DASH_UP) != 0, (input & DASH_DOWN) != 0)


static func wants_ability(input: int) -> bool:
	return (input & ABILITY) != 0


static func flap(dir: int) -> int:
	if dir < 0:
		return FLAP_LEFT
	if dir > 0:
		return FLAP_RIGHT
	return NONE


## A dash: `dir` -1/0/+1 horizontal (0 = the way you face), `vdir` -1 up, +1 down, 0 level.
static func dash(dir: int, vdir: int = 0) -> int:
	var v := NONE
	if dir < 0:
		v |= DASH_LEFT
	elif dir > 0:
		v |= DASH_RIGHT
	if vdir < 0:
		v |= DASH_UP
	elif vdir > 0:
		v |= DASH_DOWN
	return v


static func describe(input: int) -> String:
	var parts: PackedStringArray = []
	if input & FLAP_LEFT:
		parts.append("FL")
	if input & FLAP_RIGHT:
		parts.append("FR")
	if input & DASH_LEFT:
		parts.append("DL")
	if input & DASH_RIGHT:
		parts.append("DR")
	if input & DASH_UP:
		parts.append("DU")
	if input & DASH_DOWN:
		parts.append("DD")
	if input & ABILITY:
		parts.append("AB")
	return "-" if parts.is_empty() else "+".join(parts)


static func _dir(left: bool, right: bool) -> int:
	if left == right:
		return 0
	return -1 if left else 1
