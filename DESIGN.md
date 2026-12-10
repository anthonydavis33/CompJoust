# CompJoust: design record

Living record of every decision and tunable. Update it in the same commit as the code change.

## Status

- **Phase 1 (deterministic sim + local play):** done. The determinism suite passes on Windows and on a Samsung S24 Ultra (SM-S928U, Snapdragon 8 Gen 3, Android build), with identical golden hashes on both.
- **Phase 2 (online prototype):** not started.

## Non-negotiables (from the brief)

1. Exact, fair hitboxes. Every rider uses `rider_w × rider_h` from `SimTunables`. Skins (`RiderSkin`) are visual only and never touch the sim.
2. Readability is fairness. The lance is drawn identically for every skin (white core, black outline, tip exactly at the sim lance height). Skins must keep the default silhouette.
3. Instant input. A flap is queued on touch-**down** (`InputEventScreenTouch.pressed`) and consumed on the next sim tick.
4. Determinism. Same inputs give the same state hash on every device and on the server.

## Architecture

| Layer | Folder | Rules |
|---|---|---|
| Sim | `sim/` | `RefCounted`/`Resource` only. No Nodes, floats, engine RNG, trig or `Time`/`OS`. Linted by the test suite. |
| Shared | `shared/` | Replay format and runner. Used by client, tests and (later) the server. |
| Client | `client/` | Fixed 60 Hz tick from `_process`, render interpolation, input, bot, debug, audio. Reads sim state, never writes it. |
| Tests | `tests/` | `DeterminismSuite` (shared by CLI and in-app screen), golden replays. |
| Net | `net/` | Phase 2. |

- **Engine:** Godot 4.7.2 stable, GDScript, GL Compatibility renderer (widest Android support).
- **Entry point:** `SimStep.step(state, tunables, input_p1, input_p2)` mutates `state` in place. Snapshot with `MatchState.to_array()` (48 × int64) or `copy()`.
- **Integer conventions.** GDScript `int` is 64-bit everywhere. `/` truncates toward zero. Wrapping uses `posmod`. Velocities and positions are subpixels (256 = 1 px).
- **Hash:** word-wise FNV-1a 32-bit over the snapshot (`SimHash`). Custom rather than Godot's `hash()`, so engine upgrades can't change it.
- **RNG:** xorshift32 stored in `MatchState.rng`. Unused by the rules so far; any future randomness must go through it.
- **Fairness in code.** Each per-rider phase runs for both riders before the next phase. Collision is symmetric. Only the exact-overlap tie-break (`_contact_side`) can fall back to a fixed side, and only when position, velocity and facing are all identical.
- **Tunables in the match config.** `SimTunables.SIM_KEYS` are stored in every replay and hashed separately (`tunables.checksum()`). In Phase 2 the server sends them at match start. `CLIENT_KEYS` (swipe detection) are local only.
- **Best-of-N later.** `MatchState` is one round. A series wrapper will own several rounds; the sim doesn't need changes.

## Input

- Per tick, per player: 4-bit field `FLAP_LEFT=1, FLAP_RIGHT=2, DASH_LEFT=4, DASH_RIGHT=8`. Both bits of a pair set means none (sanitised in the sim).
- Same-tick order: flap first, then dash. So flap+dash in one tick still dashes.
- **Touch:** the left or right half of the screen chooses the direction. The client queues inputs (max 4) and the sim consumes one per tick, so fast taps are never lost.
- **Swipe dash:** horizontal travel ≥ `swipe_min_px` (40) within `swipe_max_ms` (120) of touch-down queues a dash in the swipe direction. The flap already fired on touch-down.
- **Keyboard dev mode:**
  - P1: A/D flap; Left-Shift+A/D or Q/E dash.
  - P2: ←/→ flap; Right-Shift+←/→ dash.
- **Touch exclusion:** touches on the DBG button, the debug menu or the end panel don't flap (`Game.ui_blocks`).

## Rules as implemented

- **Arena:** 640×360 logical, horizontal wrap, ceiling at y=0.
  - Full-width ground top at y=328.
  - Lava surface at y=336.
  - Three one-way ledges, mirror-symmetric: (40–180, y240), (460–600, y240), (250–390, y140).
- **Rider:** 20×20 px box centred on (x, y). The lance tip is 4 px above centre, so comparing lance heights is the same as comparing rider heights. The visual lance extends 6 px beyond the box, but only the box collides.
- **Flap:**
  - Upward impulse is added to vy.
  - With motion (or from standstill), the push is added to vx in the flap direction.
  - Against motion, the flap brakes `reverse_brake_x` toward 0 and clamps at 0. It takes several flaps to reverse.
  - Facing turns immediately.
- **Physics order per rider:**
  1. Apply input.
  2. Gravity.
  3. Ground friction (if grounded last tick) or air drag.
  4. Clamp speeds.
  5. Integrate and wrap x.
  6. Ceiling bounce.
  7. Landing.
- **Ceiling:** reflects upward speed downward at `ceiling_restitution_pct`, with an impact flash and sound.
- **Landing:** one-way surfaces, only while vy ≥ 0. Landing stops vy. Ground friction removes vx/16 per tick and snaps below 1/16 px.
- **Dash:**
  - 8 ticks at 6 px/tick with vy held at 0 (true horizontal line). At the end, vx clamps to the max.
  - **Cooldown** 90 ticks, counted from dash start.
  - **Dash cancel (decided):** a flap during a dash ends it immediately (vx clamped to max) and the flap applies. Toggle with `flap_cancels_dash`.
  - Collisions cancel dashes.
- **Joust:**
  - Contact when the boxes overlap (wrap-aware).
  - If lance tips are within `equal_height_threshold`, both bounce with no damage:
    - Horizontal speed is `bounce_base_x` + half the closing speed.
    - The vertical split is proportional to the contact offset around the pair's average vy.
  - Otherwise the lower rider loses a tier, gets knocked back away and up, and becomes invulnerable for 60 ticks. The winner recoils slightly.
  - If the loser is already invulnerable, the contact is a bounce instead.
  - Both riders are then separated so the overlap is resolved.
  - Invulnerable riders can still score hits (tuning item).
- **Lives:** 3. Armor, then helmet, then round lost. Lava touch and hand grab also cost a tier and respawn the rider at the top centre (x 280 for P1, x 360 for P2) with 90 ticks of invulnerability.
  - `invuln_protects_env=0`: invulnerability does **not** protect from lava or the hand (tuning item).
- **Timeline (ticks):**
  - 0–3599 NORMAL.
  - 3600–3779 SINKING: the ground sinks 24 px linearly. It is removed once its top reaches the lava, about 1 s in, so riders left standing on it get burned.
  - 3780–7199 OVERTIME: the hand is active.
  - From 7200 SUDDEN_DEATH: lava rises 1 px every 6 ticks, never above y=60.
  - At 9000, hard cap: more lives wins, otherwise a draw.
- **Troll hand:** one per rider, so it is fair when both are low. It counts consecutive ticks with the rider's bottom inside `hand_zone` above the lava. At `hand_delay` it grabs. The telegraph is the hand rising under the rider and turning red, plus a dashed zone line.
- **Ledges in sudden death:** they stay until the lava reaches them, then stop being solid.
- **Match end:** checked after each tick. Both riders out on the same tick is a draw.

## Tunables (start values; live-editable via F2 / DBG)

| Key | Value | Meaning |
|---|---|---|
| rider_w / rider_h | 5120 / 5120 | 20×20 px hitbox |
| lance_tip_offset_y | −1024 | tip 4 px above centre |
| gravity | 38 | 0.15 px/tick² |
| flap_impulse_y | 512 | 2.0 px/tick up per flap |
| flap_push_x | 128 | 0.5 px/tick per flap |
| reverse_brake_x | 192 | 0.75 px/tick brake |
| max_speed_x / max_rise / max_fall | 1024 / 1536 / 1280 | 4 / 6 / 5 px/tick |
| air_drag_div / ground_friction_div | 128 / 16 | lose 1/div of vx per tick |
| ceiling_restitution_pct | 80 | |
| dash_speed / dash_ticks / dash_cooldown | 1536 / 8 / 90 | |
| flap_cancels_dash | 1 | |
| equal_height_threshold | 1024 | 4 px |
| hit_invuln | 60 | 1.0 s |
| hit_knockback_x / _y | 768 / 512 | 3.0 / 2.0 px/tick |
| hit_winner_recoil_x | 256 | 1 px/tick |
| bounce_base_x / bounce_offset_y | 384 / 384 | tie-bounce shape |
| lives | 3 | |
| normal_ticks / sink_ticks / sink_depth | 3600 / 180 / 6144 | 60 s / 3 s / 24 px |
| hand_zone / hand_delay | 10240 / 30 | 40 px / 0.5 s |
| respawn_invuln / invuln_protects_env | 90 / 0 | |
| sudden_death_tick / lava_rise_interval / lava_rise_step / lava_min_y | 7200 / 6 / 256 / 15360 | 120 s, 1 px per 6 ticks, cap at y=60 |
| hard_cap_tick | 9000 | 150 s |
| swipe_min_px / swipe_max_ms (client) | 40 / 120 | |

The debug menu's **Save** writes `user://tunables.tres`, which is loaded on the next launch. Golden replays carry their own tunables, so saved values never break the tests.

## Replay format (`.cjr`, little-endian)

```
"CJRP" | u32 format_version(1) | u32 sim_version | i64 seed
u32 n | n × (pascal_string key, i64 value)      sim tunables, sorted by key
pascal_string meta_json                          mode, created, platform
u32 n_ticks | n_ticks bytes                      low nibble P1, high nibble P2
u32 n_cp | n_cp × i64                            state hash every 60 ticks
i64 final_tick | i64 final_hash | u32 result
```

- About 9 KB for a full 150 s match.
- Checkpoints locate the first second where a desync starts.
- Replays save to `user://replays/` at match end, including partial matches when quitting. A match with sim tunables edited mid-match is not saved.
- This format is also the basis for spectating and tournament VODs.

## Determinism testing

`tools/run_tests.ps1` (or `.sh`), or **Determinism tests** in the app menu, runs `DeterminismSuite`:

- **Purity lint** of `sim/`.
- **Type checks:** all fields are int.
- **Snapshot round-trip.**
- **Repeatability.**
- **Rollback consistency:** restore old snapshots, re-simulate, compare every tick against a straight run.
- **Golden replays:** `tests/golden/*.cjr` must reproduce their recorded hashes.
- **Benchmark.**

**Any change to rules or `SimConst` changes hashes.** Bump `SIM_VERSION` and re-record with `-Record`. Then confirm on Android that the new goldens pass there too.

Baselines (Godot 4.7.2):

| Platform | step / tick | snapshot+restore | checksum |
|---|---|---|---|
| Windows desktop | ≈ 10.6–14.8 µs | ≈ 2.6 µs | ≈ 3.5–4.5 µs |
| S24 Ultra, debug APK | ≈ 13.5 µs | ≈ 3.2 µs | ≈ 4.8 µs |

At these costs, an 8-tick rollback re-sim takes about 0.15 ms on the phone, against a 16.7 ms frame.

On Android:
- The purity lint is skipped, because exported builds don't ship `.gd` sources.
- `tools/android_test.ps1` runs the suite through a `user://autotest` trigger file, because launch arguments aren't forwarded.
- Every suite run writes `user://determinism_report.txt`.
- The project enables `import_etc2_astc`, which Android export requires.

## Bot

`BotInputSource` reads state like a player and emits inputs, which are recorded in replays.

- **Strategy:** stays above the opponent, approaches when higher and retreats when lower. It avoids the ceiling and the hand zone, and dashes when it is slightly above and close.
- **Levels:** easy, normal and hard, which change its reaction interval and dash eagerness.

## Rendering

- **Fixed tick:** `_process` runs a 60 Hz accumulator, catching up at most 8 steps per frame and then dropping time.
- **Interpolation:** renders lerp between the previous and current tick, wrap-aware, and snap on teleports. It can be turned off in the debug menu.
- **Stretch:** `canvas_items` with `keep` aspect, so both players see exactly the same arena; wide phones get pillarbox bars. Revisit `viewport` mode for pixel art.
- **Effects:** sounds and effects are driven by event-tick fields in the state (`ev_*`).
  - Phase 2 caveat: re-simulation can re-fire events, so de-duplicate by (event, tick).

## Dev shortcuts

```
godot --path . -- --autostart=bot|local2p|botbot [--overlay] [--short]
```

`--short` compresses the timeline: sinking at 10 s, sudden death at 25 s, hard cap at 40 s.

## Open tuning questions

- Every starting value above, especially the lava/hand penalty and the overtime tiebreak.
- Whether a dash can be chained with a flap mid-air. The current answer is yes: a flap cancels the dash.
- Whether rising lava makes hard-cap draws rare.
- Whether invulnerability should block dealing hits, and whether it should protect from lava and the hand.
- Idle riders on the centre ledge survive until sudden death (seen in the `idle` golden). Is that OK?
- Whether the lance should be part of the hitbox.
