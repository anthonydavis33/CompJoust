class_name SimInput
extends RefCounted
## Per-tick input for one player: a 4-bit field. The sim never sees screen
## coordinates; touch/keyboard translation lives entirely in the client.

const NONE := 0
const FLAP_LEFT := 1
const FLAP_RIGHT := 2
const DASH_LEFT := 4
const DASH_RIGHT := 8
const MASK := 15


## -1, 0 or +1. Both flap bits set cancel out (no flap).
static func flap_dir(input: int) -> int:
	return _dir((input & FLAP_LEFT) != 0, (input & FLAP_RIGHT) != 0)


## -1, 0 or +1. Both dash bits set cancel out (no dash).
static func dash_dir(input: int) -> int:
	return _dir((input & DASH_LEFT) != 0, (input & DASH_RIGHT) != 0)


static func flap(dir: int) -> int:
	if dir < 0:
		return FLAP_LEFT
	if dir > 0:
		return FLAP_RIGHT
	return NONE


static func dash(dir: int) -> int:
	if dir < 0:
		return DASH_LEFT
	if dir > 0:
		return DASH_RIGHT
	return NONE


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
	return "-" if parts.is_empty() else "+".join(parts)


static func _dir(left: bool, right: bool) -> int:
	if left == right:
		return 0
	return -1 if left else 1
