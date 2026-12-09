class_name SimHash
extends RefCounted
## Word-wise FNV-1a (32-bit) over a snapshot array. Implemented here rather than
## using Godot's hash() so the value can never change between engine versions and
## can be reproduced by any other tool. Every intermediate fits in 57 bits.

const FNV_OFFSET := 2166136261
const FNV_PRIME := 16777619
const MASK32 := 0xFFFFFFFF


static func hash_array(a: PackedInt64Array) -> int:
	var h := FNV_OFFSET
	for v in a:
		h = ((h ^ (v & MASK32)) * FNV_PRIME) & MASK32
		h = ((h ^ ((v >> 32) & MASK32)) * FNV_PRIME) & MASK32
	return h


static func to_hex(h: int) -> String:
	return "%08x" % (h & MASK32)
