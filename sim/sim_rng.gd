class_name SimRng
extends RefCounted
## xorshift32 kept inside MatchState. Shifts, xors and masks only (no multiplies),
## so it is identical on every platform. Nothing in the rules uses it yet; it exists
## so any future randomness goes through state and stays deterministic.

const MASK32 := 0xFFFFFFFF


static func seed_state(match_seed: int) -> int:
	var x := match_seed & MASK32
	return x if x != 0 else 0x9E3779B9


static func next(x: int) -> int:
	x &= MASK32
	if x == 0:
		x = 0x9E3779B9
	x ^= (x << 13) & MASK32
	x ^= x >> 17
	x ^= (x << 5) & MASK32
	return x


## Advance and return a value in [0, n). Caller stores the returned state.
## Usage: s.rng = SimRng.next(s.rng); var r := SimRng.pick(s.rng, n)
static func pick(x: int, n: int) -> int:
	if n <= 0:
		return 0
	return (x & MASK32) % n
