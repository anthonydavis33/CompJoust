class_name SimConst
extends RefCounted
## Fixed units and arena layout. Not tunable at runtime: changing anything here
## changes simulation results, so bump SIM_VERSION and re-record golden replays.

const SIM_VERSION := 10

## 1 px = 256 subpixel units. All sim positions/velocities are in subpixels.
const SUB := 256
const TICK_RATE := 60

const ARENA_W := 640 * SUB
const ARENA_H := 360 * SUB
const CEILING_Y := 0
## Top surface of the full-width ground during the normal phase.
const GROUND_Y := 328 * SUB
## Lava surface before sudden death.
const LAVA_Y := 336 * SUB
## Ledges are one-way: riders land on them from above and pass through from below.
## Thickness is visual only.
const LEDGE_THICKNESS := 8 * SUB
## [left, right, top] in subpixels. Mirror-symmetric so neither spawn side is favoured.
const LEDGES := [
	[40 * SUB, 180 * SUB, 240 * SUB],
	[460 * SUB, 600 * SUB, 240 * SUB],
	[250 * SUB, 390 * SUB, 140 * SUB],
]

## Where pickups appear (centres), mirror-symmetric: over each side ledge, over the top ledge,
## low in the middle, and high on each side. The match RNG picks one.
const ITEM_SPOTS := [
	[110 * SUB, 214 * SUB],
	[530 * SUB, 214 * SUB],
	[320 * SUB, 114 * SUB],
	[320 * SUB, 262 * SUB],
	[150 * SUB, 84 * SUB],
	[490 * SUB, 84 * SUB],
]

const SPAWN_X := [160 * SUB, 480 * SUB]
const SPAWN_FACING := [1, -1]
const RESPAWN_X := [280 * SUB, 360 * SUB]
const RESPAWN_Y := 40 * SUB

## Horizontal speeds below this snap to 0 under ground friction (avoids endless creep
## from truncating division).
const FRICTION_SNAP := 16


static func wrap_x(x: int) -> int:
	return posmod(x, ARENA_W)


## Shortest signed horizontal distance on the wrapping arena, in [-W/2, W/2).
static func wrap_delta(d: int) -> int:
	return posmod(d + ARENA_W / 2, ARENA_W) - ARENA_W / 2
