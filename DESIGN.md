# CompJoust: design record

Living record of every decision and tunable. Update it in the same commit as the code change.

**Working title: Flying With Sharp Objects** (2026-12-12). The app shows this name: the launcher (`config/name`, Android `package/name`) and the home screen title.
- The repo, folder, server and tool names stay "CompJoust".
- The Android package id stays `com.compjoust.prototype`, so testers update in place.
- Renaming moved the PC's `user://` folder (it follows `config/name`), so desktop profiles start fresh. Android isn't affected.

**Baseline before the arsenal** (2026-12-12): the build before weapons, abilities, pickups and angled dashes is tagged `baseline-mvp1` (commit 032889c) and its APK is kept at `build/baseline/FWSO-baseline-mvp1-032889c.apk`. User direction: these are big gameplay changes for testers to try; some may be taken out, so that build is the safe point to return to.

**Made for ages 13 and up** (user decision 2026-12-23; it was about 7+). This lets players type their own names.
- The law and the stores look at who a game appeals to, not only at its label. So the art, name words, store page and ads must suit teens and adults, and lean toward the Void, Bone and lava side.
- We still collect almost nothing about players, and what they type is filtered and can be reported.

**One round per match, no best-of-N** (2026-12-12). A match is meant to be quick: get in, get out. Players who want more will get it from tournaments (a Later item).

## Status

- **Phase 1 (deterministic sim + local play):** done. The determinism suite passes on Windows and on a Samsung S24 Ultra (SM-S928U, Snapdragon 8 Gen 3, Android build), with identical golden hashes on both.
- **Phase 2 (online prototype):** built. Headless ENet relay/authority server, client rollback, network simulator, automatic server finding (LAN beacon, then a built-in internet address). Verified on one PC (`tools/net_test.ps1`: server + two bot clients under simulated lag/loss finish on the server's exact hash) and phone vs PC over home Wi-Fi (2026-12-09: in sync, 1 rollback in a 29 s match). Internet server: a $6/month DigitalOcean droplet (NYC1, 1 vCPU, 1 GB) at 69.55.49.216, set up with `tools/server/setup_vps.sh`; two bot clients from home played a full match through it in sync (2026-12-09).

## Non-negotiables (from the brief)

1. Exact, fair hitboxes. Every rider uses `rider_w × rider_h` from `SimTunables`. Cosmetics (`Cosmetics`, `RiderView`) are visual only and never touch the sim, replays or hashes.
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
| Accounts | `backend/` | Rules that run inside the account server (Nakama). |
| Net | `net/` | Online play: protocol, `RollbackSession` and `ServerMatch` (pure logic, unit-tested), `NetClient`, `NetSim`, `MatchServer` (ENet). |

- **Engine:** Godot 4.7.2 stable, GDScript, GL Compatibility renderer (widest Android support).
- **Entry point:** `SimStep.step(state, tunables, input_p1, input_p2)` mutates `state` in place. Snapshot with `MatchState.to_array()` (48 × int64) or `copy()`.
- **Integer conventions.** GDScript `int` is 64-bit everywhere. `/` truncates toward zero. Wrapping uses `posmod`. Velocities and positions are subpixels (256 = 1 px).
- **Hash:** word-wise FNV-1a 32-bit over the snapshot (`SimHash`). Custom rather than Godot's `hash()`, so engine upgrades can't change it.
- **RNG:** xorshift32 stored in `MatchState.rng`. Unused by the rules so far; any future randomness must go through it.
- **Fairness in code.** Each per-rider phase runs for both riders before the next phase. Collision is symmetric. Only the exact-overlap tie-break (`_contact_side`) can fall back to a fixed side, and only when position, velocity and facing are all identical.
- **Tunables in the match config.** `SimTunables.SIM_KEYS` are stored in every replay and hashed separately (`tunables.checksum()`). In Phase 2 the server sends them at match start. `CLIENT_KEYS` (swipe detection) are local only.
- **One round per match.** `MatchState` is one round, and there is no best-of-N (see the decision at the top). Tournaments will chain matches instead.

## Input

- Per tick, per player: 7-bit field `FLAP_LEFT=1, FLAP_RIGHT=2, DASH_LEFT=4, DASH_RIGHT=8, DASH_UP=16, DASH_DOWN=32, ABILITY=64` (sim v8; 4 bits before). Both bits of a pair set means none (sanitised in the sim). Up or down without left/right dashes 45 degrees the way the rider faces.
- Same-tick order: flap first, then dash. So flap+dash in one tick still dashes.
- **Touch:** the left or right half of the screen chooses the direction. The client queues inputs (max 4) and the sim consumes one per tick, so fast taps are never lost.
- **Swipe dash:** travel ≥ `swipe_min_px` (40) within `swipe_max_ms` (120) of touch-down queues a dash. The flap already fired on touch-down. Direction (`HumanInputSource.swipe_input`): an axis counts if it is at least 0.45 × the other (within about 24 degrees of an axis it is that axis alone), so a sideways swipe dashes level, a diagonal one dashes diagonally that way, and a straight up/down swipe dashes up/down-forward.
- **Ability button:** a raised square key at the bottom centre (`Game.ABILITY_BTN_RECT`, 60x44 px, 6 px of slack) for the touch player. Round glowing things on the field are pickups, so the button is deliberately not round (user, 2026-12-12: "the UX should read as a clickable button"). A touch on it uses the ability and doesn't flap. It shows the ability's icon and name; it sinks for a moment when used; while it recharges its face is dark (the shade shrinks as it fills) with the seconds left; a coloured bar over it shows a running Shrink or Shield; a gold rim pulses when ready.
- **Keyboard dev mode:**
  - P1: A/D flap; Left-Shift+A/D or Q/E dash; hold W/S to tilt the dash up/down (Left-Shift+W/S alone: up/down the way you face); F ability.
  - P2: ←/→ flap; Right-Shift+←/→ dash; hold ↑/↓ to tilt it (Right-Shift+↑/↓ alone); Enter or Right-Ctrl ability.
- **Touch exclusion:** touches on the DBG button, the debug menu or the end panel don't flap (`Game.ui_blocks`).

## Rules as implemented

- **Arena:** 640×360 logical, horizontal wrap, ceiling at y=0.
  - Full-width ground top at y=328.
  - Lava surface at y=336.
  - Three one-way ledges, mirror-symmetric: (40–180, y240), (460–600, y240), (250–390, y140).
- **Rider:** 32×32 px box centred on (x, y). It grew 20 → 24 in the cosmetics pass, 24 → 28 after playtesting and 28 → 32 in the art pass; the user asked for it a little bigger each time. The lance tip is 8.5 px above centre, at the seated rider's waist (it was 5.3 px, at saddle height, which made generated riders hunch down to grip it). Every rider has the same offset, so comparing lance heights is the same as comparing rider heights; the offset only moves the back-hit window. The visual lance reaches 9 px beyond the box (`RiderView.LANCE_REACH`, was 6: the user wanted the lance further forward), but only the box collides.
- **Back hits** (`back_hits` = 1, user decision): if both riders face the same way when their boxes touch, the one behind is riding lance-first into the other's back and wins, whatever the heights, as long as its lance tip is level with the front rider's body (within ±`rider_h`/2 of its centre).
  - If the lance would pass over or under the body, height decides as usual. Replay 2026-12-09_20-21-56 showed why: the player dashed over the bot, ended 6 px ahead and a full body above, and lost to a "back hit" from a lance 23 px under their feet.
  - Face-to-face or back-to-back contact is decided by lance height, and within `equal_height_threshold` (4 px) it's a bounce. Invulnerability still turns any hit into a bounce. The debug overlay shows "BACK HIT" when a contact would count as one.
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
- **Height needs facing** (sim v9, `height_needs_facing`). Winning a clash on height needs the higher rider to face the other one (weapon pointed at them); higher but facing away, it's a bounce. Within `facing_slack` (6 px) of straight above, either way counts (a stomp). Back hits are unchanged (hitting someone from behind, facing them, at lance level). Found by auditing the user's phone replays (2026-12-12, "I ended up hitting the enemy where I was facing away", "I don't want the player to feel like they were cheated out of a hit in a competitive game"): `tools/audit_hits.gd` explained all 29 blows in 7 matches, and 4 body hits were won by a rider facing away from the victim, e.g. 25–32 px apart and 30 px higher, back turned. The lance points forward, so a hit with it pointing away reads as a cheat.
- **Ceiling daze** (sim v6, user direction 2026-12-12: "Ranked games should be about skill, not cheating the top of the map"). Height wins a clash and nobody can get above a rider at the ceiling, so the top band was the safest place in the arena: tapping fast pinned you there, and the aggressive bot spent 56% of a match within 40 px of the top (phone replay 2026-12-12_09-43-55). Touching the ceiling now dazes you **until you land on a platform or the ground**: all your inputs are ignored (you fall) and you lose every clash with an undazed rider, whatever the heights or a back hit. Stars circle the dazed rider's helmet. It's brutal on purpose: falling through a gap once the lava has risen is fatal. Hovering just under the ceiling without touching is still allowed; it takes control. `RiderState.dazed` (1 = dazed); landing and respawn clear it. Tests: two daze cases in `_check_joust_rules`, and `_check_ceiling_camping` (flapping every 2 ticks at the ceiling for 3 s must drop at least 40 px and stay out of the top 6 px most of the time; it drops 208 px). History: sim v5 tried a slam after 3 quick bounces; the bot just climbed back within a second.
- **Replay analysis:** `godot --headless --path . -s tools/analyze_replay.gd -- <file.cjr> [--trace]` prints each rider's time near the ceiling, flaps per second, ceiling bounces and dazes, and every life lost (hit, dazed hit, hazard, or dragged under by the hand). `tools/make_grab_replay.gd` writes a scripted grab-escape-drag replay; watch any replay with the dev flag `--playreplay=<file.cjr>`.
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
- **Lives:** 3. Armor, then helmet, then round lost; a hit respawns the rider at the top centre (x 280 for P1, x 360 for P2) with 90 ticks of invulnerability.
- **The hazard ends the match** (sim v7, user decision 2026-12-12): touching the lava (or the background's own death floor), including burning on the sinking ground or being dragged in by the hand, loses the match on the spot, whatever the lives. The victory screen goes to the rider who isn't in it.
  - `invuln_protects_env=0`: invulnerability does **not** protect from the hazard or the hand (tuning item).
- **Timeline (ticks):**
  - 0–1799 NORMAL (30 s; 60 s before sim v9: user, 2026-12-12: matches against people are mostly over in 15 s, and the minute mark felt too long).
  - 1800–1979 SINKING: the ground sinks 24 px linearly. It is removed once its top reaches the lava, about 1 s in, so riders left standing on it get burned.
  - 1980–5399 OVERTIME: the hand is active.
  - From 5400 (90 s) SUDDEN_DEATH: lava rises 1 px every 6 ticks, never above y=60.
  - At 7200 (120 s), hard cap: more lives wins, otherwise a draw. (Sudden death and the cap moved 30 s earlier with the sink, keeping the same gaps.)
- **The hand** (sim v7, Joust-style; user direction 2026-12-12: "you can flap your way back up and if you get far enough up then you're free. While you're grasped though you can be hit, which is the dangerous part"). One per rider, so it is fair when both are low. It counts consecutive ticks with the rider's bottom inside `hand_zone` above the hazard; at `hand_delay` it **grabs**:
  - The catch stops the rider's fall, then it pulls down (`grab_pull` extra gravity) and drags sideways speed (`grab_hold_vx_div`).
  - While held, only flaps work, at `grab_flap_pct` strength; no dashing, and the rider passes through ledges.
  - Climbing `grab_escape` above where it caught you breaks free; then no new grab for `grab_regrab_ticks`.
  - **A held rider loses every clash** (user choice), like a dazed one: getting grabbed while the opponent is near is the danger.
  - Dragged into the hazard: the match is lost (above).
  - Feel: about 10 taps a second escapes in ~1.3 s, 12 in ~0.6 s; 8.6 or slower is dragged under in about 1 s.
  - Look: the arm comes out of the floor on the side of the arena the rider is on (left half: from the left, about 26 px off to that side), reaching up at a slant as the grab nears, with ripples that brighten. Holding, the arm runs from there to the rider and the fist closes over the mount's legs (drawn over the rider). Look sequence (user direction 2026-12-12), view only, in `ArenaView._draw_arms`:
    - Bursting out: a splash thrown the way the arm comes out (droplets in a fan, a crown on the surface), plus a couple of bones and a skull flung out of the bone river (fat blobs from lava). `DeathFloor.draw_splash`.
    - Reaching: the open hand is **in front of** the rider (user direction 2026-12-12). The hand's front parts are drawn by `HandFrontView`, a layer over the riders clipped at the floor surface, so nothing shows under the water.
    - The grab is a **3-frame close** (3 ticks a frame) ending in a **side grip like a skeleton hand round a candle** (user reference 2026-12-12; the procedurally drawn bones looked wrong, so it is PixelLab art). `tools/art/make_grip.py`: `/generate-with-style-v2` makes the end pose in the open hand's style, gripping a magenta stand-in pillar from the left (chosen: seed 311, image 3); `/interpolation-v2` makes the in-betweens from the open hand beside the pillar (seed 401); the pillar and its outline are keyed out, so the rider shows between the fingers. Frames: `grip_0..2.png` in the Grave Grip item (frame 0 is `hand_open.png`). In game the art is placed with the pillar's middle on the rider's centre at 0.47 scale (mirrored for a grip from the right). While holding, the arm rises out of the floor in line with the art's forearm (`GRIP_FOREARM`), so the wrist never bends (user feedback); a linen wrap marks the join. The art shows the glow strongly, so it gets half the tint.
    - On escape the hand opens again (the close in reverse), then sinks.
    - One limb, not two pieces (user feedback 2026-12-12: the hand was a different colour from the arm and looked disconnected): the radius and ulna use the hand art's own cream and black outline, are spaced to meet the two forearm stubs at the bottom of the art, and share the hand's faint green glow; the art's wrist sits exactly on the arm's end; the holding hand leans along the arm (`DeathFloor.hold_points`). A strip of grave-stained burial linen (two turns, ragged edges, two swaying tatters) binds every wrist and hides the join.
    - Let go (escape, or the rider leaves its reach): the fist disappears, the open hand comes back where it held, waits a beat, sinks, and a small splash goes straight up where it goes under. Dragged under: the hand goes down with the rider, no sink. `RiderState.grabbed`, `grab_side` (visual), `grab_y` (the catch point).
  - Bots mash when held (Easy 8.6, Medium 10, Hard 12 taps/s, so Easy usually gets dragged) and go for a held opponent like a dazed one.
  - Test: `_check_hand_grab` (idle rider dragged under and loses the match; mashing every 6 ticks breaks free; a held rider loses a clash it would win on height).
- **Ledges in sudden death:** they stay until the lava reaches them, then stop being solid.
- **Match end:** checked after each tick. Both riders out on the same tick is a draw.

## Arsenal: weapons, abilities, pickups, angled dashes (sim v8)

User direction (2026-12-12), from tester feedback ("super fun for a base game", then: item pickups like Smash Bros, choosable abilities, weapon types with different swipes, more swipe directions): "go hard and get all of these in", for testers to try; some may be taken out. Each part has a switch (`dash_vertical`, `abilities_on`, `items_on`; weapons are per kit), so any one can be turned off without removing code.

**Kits.** Each player picks a weapon and an ability on the Home tab (left column, under WEAPON and ABILITY, with a one-line description; saved in `user://kit.cfg`, class `Kit`). A kit changes the rules, so unlike cosmetics it is part of the match config: `SimTunables.kit_p1` / `kit_p2` (weapon + 4 × ability). That puts it in replays, in the server's START message and in the tunables hash without new plumbing. Online, each client sends its kit in HELLO and the server sets them per match (`MatchServer._start_match`). Bots get a random kit every match. Local 2P: both play your kit (or `--kit2`). The tutorial dummy has the lance.

**Angled dash** (user: "if you dash down with any weapon, the ability should go off at a 45 degree angle down or up in the direction you're facing"). Swipe up or down: the dash goes 45 degrees, the same distance (each axis gets `dash_speed` × 181/256). Up/down alone go the way you face; a diagonal swipe picks the side too. Every weapon's swipe tilts with it (the axe's arc too). An up-dash into the ceiling dazes like any ceiling touch; a down-dash onto a surface lands and slides along it. The rider leans 0.3 rad into it and the weapon makes up the rest of 45 degrees (visual only).

**Weapons** (the swipe):

| Weapon | Dash | Cooldown | Special |
|---|---|---|---|
| Lance | 10 ticks, 60 px | 90 | none: unchanged, height wins |
| Axe | 5 ticks, 30 px lunge | 180 | A swing. After a 4-tick wind-up (axe raised behind the head: a tell) the arc is live for 10 ticks: a wedge of ±60 degrees round the swing direction (sim v9; a half-circle in v8), reaching 34 px from your centre to their hitbox. Anyone whose centre is in the wedge and whose hitbox is in reach is hit **whatever the heights**. One hit per swing. Behind you is safe. Two axes hitting each other on the same tick clang (a bounce). |
| Sword | 7 ticks, 42 px | 110 | The first 10 ticks of its swing **parry**: a hit that would land on you from the front (a lost clash or an axe swing) is turned back. The attacker is staggered for 50 ticks (no dash or ability, loses every clash; orange stars), knocked back, and your dash recharges at once for the riposte. No parry from behind. |

- **The chakram replaces the sword** (sim v13, user 2026-12-22: "Build the chakram", after playtesters found the sword slightly OP: its swing was live at once, at any height, with no tell). The sword's rules, art and tests stay in the code, but nobody can pick it (`SimStep.WEAPONS_OFFERED`; a saved or sent sword kit becomes the chakram, `offered_kit`).
  - A swipe **throws** it (level or 45 degrees); the rider doesn't dash. It is raised for 8 ticks (the tell; a hit, daze or grab then cancels the throw), flies out 96 px at 6 px/tick, then homes back at 5.5 px/tick. Next throw: 90 ticks after the last one **and** back in hand.
  - It hits whoever its 14 px box touches, at any height, on either leg, once per throw. The thrower gets no recoil. It passes through ledges and turns back at the ceiling, the ground or the lava.
  - **Until it's back you're unarmed**: touching them only bounces, and a lance hits you at any height, as with any blade that isn't swinging.
  - **Deflecting:** a rider attacking toward it (dashing, or an axe swing past its wind-up) knocks it away, by the attack-direction rule: an up / down throw beats a level attack; an up / down attack always knocks it away. On the way back it counts as level. Two chakrams meeting follow the same rule. A deflected or spent one is harmless and drawn dim until caught.
  - Shield blocks it, the temporary shield absorbs it, invulnerable riders are passed through.
  - Drawn in `FxView` (the player's skin, 14 px like the box, spinning, player-colour ring and streaks); the HUD's dash icon stays dim until it's back. Skins: Iron, ★ Bone, ★ Void. The tutorial's dash steps say THROW.
  - Bots throw where they expect you to be (Easy doesn't lead), hold about 55–85 px of range, deflect with up / down attacks (Medium, Hard), and lances rush a chakram.
  - Balance (`tools/league.py 2`, 576 Hard matches): **lance 52, axe 47, chakram 52 %**; lance vs axe 49, chakram vs lance 44, chakram vs axe 60. With a 6-tick wind-up and 102 px of range it won 61 % (79 % vs the axe). Bots missed the sword problem, so playtesters decide.
- The axe wind-up was added after the first recording: with the arc live from the swing's first tick, hits landed while the art still showed the axe raised, so a hit seemed to come from nowhere. Now the chop and the hit line up, and the opponent has a moment to react.
- Body contact still uses the joust rules for every weapon (lance height, back hits). The rider's weapon is held at the same hand and drawn from art (the lance from its cosmetic, the axe and sword from `art/arsenal/`); the player-colour pennant hangs from every weapon. **Weapon skins** (cosmetic, 2026-12-12): Axe and Sword are cosmetic slots like Lance, each Iron (default), ★ Bone and ★ Void (void uses the "void" shader, like the other void items). Drawn by `tools/art/make_arsenal.py` into `art/cosmetics/axe|sword/<id>/` with the grip in `item.json`; that script adds the two slots to `catalog.json`, and `gen_cosmetics.py` carries slots it doesn't make over when it rewrites the catalog. Browsing a weapon's skins makes the Cosmetics previews hold that weapon; the 2-player Cosmetics screen scrolls its slot list (15 rows no longer fit under the previews).
- The held-weapon art: the lance from its cosmetic, the axe and sword from their skins (lance: behind the tip; axe: on the haft; sword: from the pommel).
- **Attack directions** (sim v12, user 2026-12-12: "down slash can only be opposed by an up slash, up slash can only be opposed by a down slash; down or up dash vs right or left slash will result in a hit for the down or up dash"; `vertical_beats_level`). When two attacks meet (the cases that used to clang: swing vs swing, or a lance dashing into a swing, by body or axe arc; `SimStep._attack_duel`), an attack's direction is its dash's (`dash_vy`, kept for the whole swing):

  | Attacks meeting | Result |
  |---|---|
  | up or down vs level | the up / down attack hits (through a sword's parry too) |
  | up vs down | clang |
  | level vs level, or two the same way (up vs up, down vs down) | clang (the user didn't say; neither opposes the other) |

  Lance vs lance still uses height only. A level axe swing into a level sword swing from the front is still the sword's parry; a lance whose up/down dash beats a level axe swing isn't stopped by the arc (body contact then decides it).
  - Teaching: the tutorial's DASH UP OR DOWN step says "Up/down attacks beat sideways ones!".
  - Bots (`DIR_SENSE`: Easy never, Medium half the time, Hard always): in a fight with a blade they attack up or down (toward the opponent's side of level), and when an attack comes at them (within 64 px, 104 px for a lance's longer dash) they answer with the direction that beats it, or the opposite vertical to clang it. Found with a hit classifier: before the fix, 60 of the sword's losses to a lance were its level parry-dash meeting the lance's up-dash.
  - Balance (kit league, 432 matches): with the v11 values it went lance / axe / sword 38 / 60 / 50 % once the bots used directions (an angled axe swing can only be clanged). Now axe wind-up 4 → 7 ticks, reach 34 → 30 px, cooldown 150 → 180; sword cooldown 75 → 110: **lance 47 %, axe 51 %, sword 51 %**, every matchup 45–54 %; matches about 30 s vs bots. Keeping the sword's cooldown under the lance's (the original "shorter cooldown") left the sword at 56–57 % (sword 95 / lance 110, sword 85 / lance 100): a decision for the user.
- **Blade clashes: no heights** (sim v11, user 2026-12-12: "If you're playing against an axe or sword you should bounce off, but if you get hit by a lance and you have sword or axe equipped, it should hit you. Lance v lance is now the only height checking"). Body contact with an axe or sword in it (`SimStep._blade_clash`):

  | Contact | Result |
  |---|---|
  | lance vs lance | height, back hits, as before |
  | lance vs an idle axe / sword | the lance hits, at any height |
  | a swinging axe / sword vs anyone not swinging | the swing hits, at any height |
  | swing vs swing, or swing vs a lance **dashing** at it | clang (a bounce) |
  | idle blade vs idle blade | bounce, "SWING TO HIT!" |
  | anyone vs a weak rider (dazed, held, staggered) | hits if it can (a lance, or a swinging blade) |

  The winner must still face the loser. The axe's arc (which reaches past the body) follows the same table: it cuts down anything but a lance dashing at it, which clangs; the sword parry now only meets axe swings (a swinging sword simply beats a lance).
  - Why the lance-dash clang (`lance_dash_clashes`): without it the lance had no answer to a swing (kit league: lance vs axe 8 %, vs sword 23 %). With it the lance can meet a swing head-on, then punish the recharge.
  - Bots: a lance bot rushes an axe or sword at its height while that swing recharges, and keeps out of reach (80 px) while it is ready; blade bots swing at contact whatever the heights.
  - Balance (kit league, 576 matches, with the matchup table it now prints): axe cooldown 80 → 150, sword cooldown 45 → 75. **Lance 51 %, axe 47 %, sword 50 %**; every matchup 45–54 %; blink 44 %, shrink 52 %, shield 52 %; matches about 27 s vs bots.
- **Swing to hit** (sim v10, user 2026-12-12: "sword and axe do not hit unless swiping is happening ... if you're not swiping and you get hit with lance then you get hit"; `swing_to_hit`). An axe or sword wins a clash only while swinging: dashing, or its swing / parry still running (`SimStep.armed`). Otherwise a clash it would win (on height, from behind, or against a weak rider) is a bounce, and "SWING TO HIT!" pops over it (`RiderState.ev_noswing`). It can still be hit as usual: the lance always hits. So the lance is the steady weapon, and the axe and sword are about timing the swing.
  - Teaching: the Home descriptions say "Hits ONLY while you swing (swipe)"; the tutorial's JOUST step, with an axe or sword, says "Your AXE / SWORD only hits while you SWING! Get close, then swipe into the orange rider"; and the pop-up names it the moment it happens.
  - Bots: a sword bot swings as it closes in (within 44 px, level or above, as well as the parry-dash); the aggressive bot too. While an axe or sword bot's swing recharges (more than 12 ticks left), it backs off and climbs above the opponent instead of bumping into them (idle bounces fell from 1.8 to 1.0 per match).
  - Balance (kit league, 432 matches each). With the v9 values, swing-to-hit moved lance / axe / sword from 45 / 42 / 62 % to 56 / 54 / 38 % (with the smarter bots): the sword had won mostly on passive height. Cooldowns alone barely moved it (sword cooldown 55: 44 %); a longer swing did. Now sword swing (and parry) 7 → 10 ticks, sword cooldown 75 → 45, axe cooldown 90 → 80: **lance 50 %, axe 47 %, sword 51 %**; blink / shrink / shield 48–52 %; matches about 23 s.
- **Axe arc tightened** (sim v9, from the same phone-replay audit): the v8 half-circle hit a rider 50 px straight below a level swing (dx 7, dy 50) because only their hitbox's nearest corner had to be in reach. Now their centre must be inside the swing's ±60 degree wedge (`axe_arc_cos` 128 = cos 60 x 256) and reach is 34 px (was 38). Kit league after: lance 45 %, axe 42 %, sword 62 % (432 matches).
- Readability: the axe's live wedge is drawn as the sim tests it (a faint fill out to where a centre can be, plus a smear of the chop), and the sword shows a bright guard in front while its parry is live.

**Abilities** (the button; one per kit; cooldowns count from use):

| Ability | Effect | Cooldown |
|---|---|---|
| Blink | Teleport the lance dash's distance (60 px) the way you face; speed is kept. A ghost and a purple puff where you left. | 300 (5 s) |
| Shrink | Hitbox and lance height offset at 60 % for 240 ticks (4 s); the art shrinks with it. Feet stay on the ground when it starts and ends. | 600 (10 s) |
| Shield | A bubble for 90 ticks (1.5 s) that blocks the first hit from any side (a bounce instead; the bubble pops, "BLOCKED"). | 720 (12 s) |

No ability while dazed, held by the hand, or staggered.

**Pickups** (user: "these would drop in the map and once picked up they auto activate"). One at a time: the first appears at 8 s, the next 7 s after the last was taken or faded; it fades after 10 s (blinking for the last 2). The match RNG picks the spot (6 mirror-symmetric spots: over each side ledge, over the top ledge, low in the middle, high on each side; `SimConst.ITEM_SPOTS`) and the kind. Touching it uses it; if both riders touch it on the same tick, both get it.

| Pickup | Effect |
|---|---|
| Speed boost (yellow lightning) | Top speed and flap push × 1.5 for 6 s. Speed lines trail the rider. |
| Temporary shield (green shield with a white plus: reads as health) | Absorbs the next hit: knockback and invulnerability as usual, but no armour lost. Lasts until used or 15 s. Two green sparks circle the rider. |

**Order of defences** when a blow lands (`SimStep._strike`): invulnerable (bounce) → Shield ability (blocks) → sword parry (from the front only) → temporary shield (absorbs the damage) → lose a tier.

**HUD.** Under each player's armour pips: weapon, dash, ability (dash and ability are dimmed with a ring that fills while they recharge), and any pickup running (with its time left).

**Dash ready** (user 2026-12-12: "We need an indication that your dash is on cooldown ... AND when it comes off cooldown, make the character flash just slightly"). The dash has its own icon (a chevron with speed lines, `icon_dash.png`) between the weapon and the ability: dimmed with a filling ring while `dash_cd` counts down, dim too while staggered. When it comes off cooldown the icon throws a bright ring, the rider flashes (`RiderView.READY_FLASH` 8 ticks, up to 1.9x brightness on the body, fading), and a 0.5 px yellow outline comes in round the rider (one art px; `READY_OUTLINE` 26 ticks: in over 3, out over the last 10). The first version (a 14-tick 1.5x glow alone) was too subtle (user, 2026-12-12). Visual only: the view notices `dash_cd` reaching 0 itself, so nothing new in the sim. Both players' are shown: what the opponent can do is part of reading the fight.

**Tutorial.** Two steps were added after DASH: DASH UP OR DOWN (one angled dash) and ABILITY (use it once; the ability button only appears from this step on). The tutorial then goes to JOUST as before.

**Balance, as a starting point.** `tools/kit_league.gd` plays Hard bot vs Hard bot for every pair of kits (`-- N key=value ...` tries tunable changes). With the values above, 432 matches: lance 43 %, axe 47 %, sword 59 %; blink 44 %, shrink 54 %, shield 51 %; about 1.1 pickups taken per match. Tuning history: axe reach 30 → 38 px and cooldown 150 → 90, sword cooldown 50 → 75 and parry 9 → 7 ticks. These numbers say as much about how the bot plays each weapon as about the weapons (the axe went from 33 % to 47 % just by letting the bot start its swing earlier), so testers' feel decides.

## Tunables (start values; live-editable via F2 / DBG)

| Key | Value | Meaning |
|---|---|---|
| rider_w / rider_h | 8192 / 8192 | 32×32 px hitbox (28 before the 2026-12-11 art pass) |
| lance_tip_offset_y | −2176 | tip 8.5 px above centre: the seated rider's waist |
| gravity | 38 | 0.15 px/tick² |
| flap_impulse_y | 512 | 2.0 px/tick up per flap |
| flap_push_x | 128 | 0.5 px/tick per flap |
| reverse_brake_x | 192 | 0.75 px/tick brake |
| max_speed_x / max_rise / max_fall | 1024 / 1536 / 1280 | 4 / 6 / 5 px/tick |
| air_drag_div / ground_friction_div | 128 / 16 | lose 1/div of vx per tick |
| ceiling_restitution_pct | 80 | |
| ceiling_daze | 1 | touching the ceiling dazes you until you land (0 = off) |
| dash_speed / dash_ticks / dash_cooldown | 1536 / 10 / 90 | 6 px/tick × 10 = 60 px (was 8 ticks, 48 px; user wanted it to go further) |
| flap_cancels_dash | 1 | |
| equal_height_threshold | 1024 | 4 px |
| hit_invuln | 60 | 1.0 s |
| back_hits | 1 | 1 = a back hit wins regardless of height; 0 = height decides every contact |
| hit_dash_lock | 45 | after being hit, no dash for 0.75 s: the dash cooldown is raised to at least this. The user decided a hit rider shouldn't be able to dash straight out. |
| hit_knockback_x / _y | 768 / 512 | 3.0 / 2.0 px/tick |
| hit_winner_recoil_x | 256 | 1 px/tick |
| bounce_base_x / bounce_offset_y | 384 / 384 | tie-bounce shape |
| lives | 3 | |
| normal_ticks / sink_ticks / sink_depth | 1800 / 180 / 6144 | 30 s / 3 s / 24 px |
| hand_zone / hand_delay | 10240 / 30 | 40 px / 0.5 s |
| grab_flap_pct / grab_pull / grab_escape / grab_regrab_ticks / grab_hold_vx_div | 50 / 4 / 10240 / 60 / 4 | half-strength flaps, +4 gravity, free 40 px above the catch, 1 s before a new grab |
| respawn_invuln / invuln_protects_env | 90 / 0 | |
| sudden_death_tick / lava_rise_interval / lava_rise_step / lava_min_y | 5400 / 6 / 256 / 15360 | 90 s, 1 px per 6 ticks, cap at y=60 |
| hard_cap_tick | 7200 | 120 s |
| height_needs_facing / facing_slack | 1 / 1536 | sim v9: height wins only facing the other rider; 6 px of "straight above" |
| dash_vertical | 1 | angled dashes on (sim v8) |
| axe_dash_ticks / axe_cooldown / axe_swing_ticks / axe_windup / axe_reach / axe_arc_cos | 5 / 180 / 14 / 7 / 7680 / 128 | 30 px lunge; arc live ticks 7–13 of the swing; 30 px; ±60 degrees |
| sword_dash_ticks / sword_cooldown / sword_parry_ticks | 7 / 110 / 10 | 42 px; the swing (hits and parries) lasts 10 ticks (sim v10) |
| swing_to_hit | 1 | sim v10: axe and sword win clashes only mid-swing; v11: and blade clashes ignore heights |
| lance_dash_clashes | 1 | sim v11: a lance dashing at a swing clangs with it |
| vertical_beats_level | 1 | sim v12: attacks meeting: up / down beats level, up vs down clangs |
| chakram_windup / _out_ticks / _speed / _return_speed / _size / _cooldown / _max_ticks | 8 / 16 / 1536 / 1408 / 3584 / 90 / 180 | sim v13; back in hand after 180 ticks whatever happens |
| parry_stun / parry_knockback_x | 50 / 1024 | stagger 0.83 s; 4 px/tick |
| abilities_on / blink_dist / blink_cd | 1 / 15360 / 300 | 60 px, 5 s |
| shrink_ticks / shrink_pct / shrink_cd | 240 / 60 / 600 | |
| shield_ticks / shield_cd | 90 / 720 | |
| items_on / item_first / item_gap / item_life / item_size | 1 / 480 / 420 / 600 / 5120 | 20 px pickup box |
| speed_ticks / speed_pct / ward_ticks | 360 / 150 / 900 | |
| kit_p1 / kit_p2 | 0 / 0 | weapon + 4 × ability, set per match (not a tuning value) |
| swipe_min_px / swipe_max_ms (client) | 40 / 120 | |

The debug menu's **Save** writes `user://tunables.tres`, which is loaded on the next launch. Golden replays carry their own tunables, so saved values never break the tests.

## Replay format (`.cjr`, little-endian)

```
"CJRP" | u32 format_version(2) | u32 sim_version | i64 seed
u32 n | n × (pascal_string key, i64 value)      sim tunables, sorted by key
pascal_string meta_json                          mode, created, platform
u32 n_ticks | 2 × n_ticks bytes                  per tick: P1 input, P2 input (format 1: one byte, a nibble each)
u32 n_cp | n_cp × i64                            state hash every 60 ticks
i64 final_tick | i64 final_hash | u32 result
```

- About 14 KB for a full 120 s match.
- The kits are in the tunables (`kit_p1`, `kit_p2`).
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
- **Arsenal rules** (`_check_arsenal`, sim v8): an angled dash moves equally on both axes; the axe misses during its wind-up, then hits a higher rider in front but nobody behind; a sword parries a higher lance from the front (no damage, attacker staggered) but not from behind; a staggered rider loses from above; (v9) higher but back to back bounces, straight above still hits, and a rider 77 degrees below a level axe swing is out of its wedge; (v10) (v11) a lance hits an idle sword above it, a swinging sword beats a lance below it, two idle blades bounce and flag it, two swings clang, a dashing lance clangs with a sword swing and with an axe arc, and an axe arc into a swinging sword from the front is parried; (v12) 14 attack-direction pairings (up/down beats level, up vs down and same-way clang) across lance, axe and sword; Shield blocks; the temporary shield absorbs; Blink moves `blink_dist`; Shrink makes a 28 px-offset pass miss; a pickup appears at `item_first` and works on touch.
- **Golden replays:** `tests/golden/*.cjr` must reproduce their recorded hashes. `arsenal_a` (axe + shrink vs sword + shield, two bots) and `arsenal_b` (lance + blink vs sword + shrink, a bot vs random inputs) cover the v8 rules; `chakram_a` (vs axe) and `chakram_b` (vs chakram, random inputs) cover v13.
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

`BotInputSource` reads state like a player and emits inputs, which are recorded in replays. It is integer-only with its own seeded RNG, so bot matches are reproducible. The golden replays store their inputs, so changing the bot never breaks them; only `-Record` would regenerate them with the new bot.

**Human-like levels: Easy, Medium, Hard** (user direction 2026-12-12: "mimic player behaviour instead of tapping a bunch to get to the top. They should react to you a bit."). Each level plays like a person:

| Per level (easy / medium / hard) | Value | What it does |
|---|---|---|
| REACT | 24 / 15 / 9 ticks | reaction delay: it acts on where you were that long ago |
| THINK | 22 / 14 / 9 ticks (+ up to half again) | how often it rethinks its plan |
| TAP_GAP + TAP_JITTER | 13+0..8 / 9+0..5 / 7+0..3 ticks | minimum time between taps, so it taps at a human rate |
| AIM | ±20 / ±11 / ±5 px | how far off its height judgement is, per plan |
| AGGRO | 45 / 70 / 90 % | chance a plan update chooses to attack rather than patrol |
| DASH_CHANCE | 1 in 4 / 2 / 1 | takes a dash opening (a little above you, within DASH_REACH 60 / 90 / 115 px) |
| DODGE_CHANCE | never / sometimes / often | dashes away when you're above it and close |
| CEILING_MARGIN | 44 / 32 / 24 px | it never plans to fly higher than this |
| BLUNDER | 1 in 4 / 1 in 10 / never | attacks from underneath anyway (a mistake) |

- **Plans:** ATTACK (aim just above where it saw you, charge, dive or dash in), EVADE (you are above it and close: break away sideways and climb), PATROL (cruise at a mid height, sometimes perch on a ledge for a moment), REGROUP (while anyone is invulnerable), ITEM (go for the pickup: 30 / 50 / 70 % of plan updates while one is out). A dazed, held or staggered opponent is always attacked.
- **Kits (sim v8):** the axe swings at anyone within 72 px in front, high or low (tilting the swing at someone well above or below); the sword dashes into a higher rider coming at it, to parry; any weapon dives with a down-dash at a rider below at about 45 degrees. Abilities (1 in 10 / 5 / 3 per tick when they fit): Blink in when you're a dash away, ahead and lower, or out when you're right above it; Shrink or Shield when you're close and higher (it's about to lose a clash).
- **Difficulty picker:** "Play vs Bot" and "Watch Bot vs Bot" open a "Choose your opponent" screen: Easy, Medium, Hard (each with a one-line description), plus the aggressive test bot in small print. The last pick is remembered in `user://bot.cfg`; Medium by default. Dev flag `--botlevel=0..3` for `--autostart`.
- **Measured** (`tools/bot_league.gd`, 20 matches per pairing): Medium beats Easy 19–1, Hard beats Medium 19–1, Hard beats Aggressive 15–5. Taps per second: 3.4 / 3.9 / 4.0 (a human in the 2026-12-12 phone replay: 4.3). Time within 40 px of the ceiling: 0% / 0% / 11%. Matches last about 15 s.
- **Aggressive (level 3, test bot)** (user direction 2026-12-12: "these bots need to be more aggressive for testing"): no reaction delay, taps as fast as it likes (32/s), never regroups, climbs to just above the opponent (stopping its flaps in time to stay off the ceiling), charges and dashes as soon as they are within 150 px at a winning height, or at any height if they are dazed. It exposed the ceiling camping that led to the ceiling daze. It still dazes itself about 33 times a minute.

## Rendering

- **Fixed tick:** `_process` runs a 60 Hz accumulator, catching up at most 8 steps per frame and then dropping time.
- **Interpolation:** renders lerp between the previous and current tick, wrap-aware, and snap on teleports. It can be turned off in the debug menu.
- **Stretch:** `canvas_items` with `keep` aspect, so both players see exactly the same arena; wide phones get pillarbox bars. Revisit `viewport` mode for pixel art.
- **Effects:** sounds and effects are driven by event-tick fields in the state (`ev_*`).
  - Phase 2 caveat: re-simulation can re-fire events, so de-duplicate by (event, tick).

## Cosmetics

Everything visible about a rider or the arena is a swappable cosmetic. Cosmetics are client-only: they never reach the sim, replays or hashes.

**Slots.**
- **Per player:** mount, **wings**, rider, chest armor, helmet, lance, plus movement trail, dash trail, bounce, hit and death effects.
- **Wings are their own slot** (user idea, 2026-12-12): any wing set on any mount (feathers, bat, butterfly...).

**Starter and premium items** (user direction, 2026-12-12). The first items are fine as starter gear but not "something a player would want to buy". Premium items are marked `"premium": true` (gold ★ on the Profile screen) and should be clearly special, often with motion:
- Mount: Baby Dragon.
- Wings: Bat Wings, Butterfly Wings.
- Rider: Void Walker. The dark parts of the body show a starfield fixed in world space (shader `void`), so stars slide through him as he moves, with a white mask.
- Armor and helmets: Neon Circuit / Neon Visor (cyberpunk, pulsing neon, shader `neon`), Bone Cage / Skull Helm, Smoke Shroud / Smoke Hood (wobbling smoke, shader `smoke`).
- Death: Black Hole. The rider shatters into chunks of its own sprites, and a black hole opens, swirls them in and collapses with a flash (procedural, `PremiumFx`).
- Dash: Sound Barrier. A blue streak with a white core, a shock ring where the dash started, Mach rings along the path and a vapor cone at the nose. `hides_trail` turns the movement trail off while it plays (user: needed for it to look good).
- Lances: Shadow Lance (moving smoke shader), Bone Lance.
- Trails: Void Trail (a tapering black tear that reveals a starfield fixed in world space), Bone Trail (a bone drops out the back every 7 ticks, tumbles and fades over the normal trail length).
- Hits: Iaido Slash (the screen dims for an instant and one straight cut crosses the whole screen through the hit point at a random angle, then splits and fades), Backblast (an explosion behind the loser, on the side away from the attacker: flash, fireball, flame jets, sparks, smoke). Both are pinned where the hit happened and play while the loser is knocked back, instead of a burst out of the lance tip (user idea).
- Bounce: Boing Spring (a coil spring pops out of the contact and shoves the rider off, then wobbles), Parry Cut (like the Iaido Slash but one clean vertical cut between the riders; along the ceiling for a ceiling bounce).
- Win Aura (new `victory` slot, behind the winner at the end of a match; default Sun Rays, the original rays): Ball Lightning (a crackling orb with arcs snapping out), Summoning Circle (a green ritual circle with a turning star and rune ticks, souls rising), Galaxy (a spiral galaxy turning behind the winner).
- Confetti (new `confetti` slot, falling over the whole screen; default paper confetti in the winner's colour): Ritual Bones (tumbling bones, jade and gold glyph tokens, marigold petals, for the Aztec/necromancy theme), Falling Stars (twinkling stars with short tails, for the void theme).
- **Death floor per background** (user direction 2026-12-12: "lava in space doesn't work. We should probably have death floor unique to each level"; trying one first). A background's `"floor"` key picks how the deadly floor and the grabbing hand look; the sim's lava surface and hand zone are unchanged. Drawn by `DeathFloor` (arena) and reviewable with the dev flag `--floorpreview=<background id>` (every hand stage, no match needed).
  - `lava` (default): molten lava and the green troll hand.
  - `bones` (Necropolis Temple): a murky green river in darkening bands, bones and skulls drifting downstream at different depths, current streaks, a green film and glint on the surface, bubbles of grave gas. The hand is a skeleton's: the Grave Grip hand art, rising out of the water (only the part above the waterline is drawn) on radius and ulna bones, with ripples that turn brighter and greener as the grab nears, then the fist for the grab. Green dashed line for its reach.
  - Every background has its own floor and grabber (user direction 2026-12-12: "the magma hand, the void river and void hand", and for the sea "it doesn't always need to be a hand grabbing", chose an anchor on a chain):
    | Background | `floor` | Floor | Grabber (arm from the floor) |
    |---|---|---|---|
    | Dusk Peaks | lava | molten lava, darker bands, drifting crust plates, bubbles | hand of cracked lava rock (rock arm with glowing cracks) |
    | Necropolis Temple | bones | the bone river | skeletal hand (radius and ulna, linen wrap at the wrist) |
    | Deep Space | void | a river of twinkling stars and soft nebula under a glowing violet surface | shadowy void hand with stars (smoky violet-rimmed trail) |
    | Storm Sea | sea | dark storm water, a swell behind, foam on the crests, planks and a barrel bobbing | rusty anchor on its chain (iron chain links) |
  - Art per background, in its own folder: `grab_open.png` (reaching) and `grip_0..2.png` (closing round the rider), made by `tools/art/make_grip.py <step> <theme>`: PixelLab pixen for the reach art, `/generate-with-style-v2` (styled on the reach art) for the grip pose round a stand-in pillar (magenta; green for the purple void hand), `/interpolation-v2` for the in-betweens; the pillar is keyed out. `save` measures where the pillar, the wrist and the forearm are and writes it to the background recipe's `"grab"` (copied into the catalog), which `DeathFloor` uses to place the art. Splashes, ripples and the reach line take the theme's colours; void splashes throw stars, sea splashes foam.
- Both are drawn by `VictoryFx`, in the game (VictoryView, Hud) and in the Profile preview's "Win" action. A draw uses the default confetti.
- Mount: Void Worm (legless, eyeless, a toothy grin; it slithers instead of galloping. The AI animator drew it walking on little legs (it treats any saddled mount as a walker), so its run frames are built in `tools/art/make_worm.py` from its own sprite: a wave travels down the body, strongest at the tail and still from the saddle forward, so the grin and the rider never move; `dash_frame` shows a gaping maw while dashing (user: open as wide as candidate 601, in the worm's own style); void starfield shader).
- Death: Grave Grip. A torn hole rips open in the background, a giant bone hand reaches out, closes around the rider, pulls back through, and the rip seals (~1.2 s).
- Moving shaders are `CosmeticShaders`; procedural effects are `PremiumFx`, shared by the game and the Profile preview. Sprites a procedural effect needs (bone hand, bone) are generated from the recipe's `"art"` map into the item folder.

**Arena.**
- Backgrounds: Dusk Peaks (falling leaves from the big tree), Storm Sea (recoloured in purple, teal and magenta; distant lightning over the sea now and then, kept far back with a glow in the clouds rather than a screen flash, user note), ★Necropolis Temple (aztec pyramids, a necromancer casting; desaturated to 60% so it stays behind the gameplay; souls rise up his beam), ★Deep Space (ringed planet and nebula, toned down; twinkling stars and shooting stars).
- The motion is `ArenaAmbient`, picked by the background's `"ambient"` key. It runs on wall-clock time, never the sim, and is drawn right over the background, behind everything else. The Profile preview shows it too.
- `"post"` in a background recipe tones the generated image down (saturation, contrast, brightness). `"focus"` is where the necromancer's hands are.
- Platforms can have `"variants"`: one image per seed, all aligned on the same walkable row, and each ledge uses a different one. Mossy Stone has three (user: it lacked variation).
- Matching sets: ★Temple Stone ground and ★Temple Ledge platforms for the Necropolis Temple, ★Asteroid Rock ground and ★Asteroid platforms for Deep Space.

**Full bodies** (user: the Void Walker on the dragon had no lower half). Riders were cut out of a horse image, so the hips and thighs that matched the saddle were missing; on other mounts there was a hole. `tools/art/fill_body.py` has the editor redraw each rider alone with the whole body and adds only its pixels below the torso. Every rider is whole on every mount, even when wings or armor cover parts of it.

**Void Walker face:** the all-white head was a blank; it now has a dark opening at the front, like a hood, where the starfield shows through.

**Bone Trail:** four streams of bones at slight side offsets and different sizes. The biggest fades on an ease-out curve (stays solid most of the way); the smaller ones fade faster.

**Bots wear random gear and play in a random arena** (user rule): every rider slot and the background, ground and platforms are picked at random, premium included, new for every match (`Cosmetics.random_loadout`, `random_arena`, `Game._dress_bots`). The player's saved loadouts are untouched and restored when the match screen closes. The Profile's second loadout is now only the local 2-player look.
- **Arena:** background, ground, platforms. Arena slots are a single shared selection, not per player. For online play this will need a rule; host's choice is the default idea.

**Loadouts** are saved to `user://loadout.cfg` from main menu → **Profile**. By default P2 gets the second variant of every slot, so the two players look different out of the box.

**Profile preview stage** (`RiderShowcase`): your rider flies over the selected arena background and platform with its movement trail, and cycles through dash, hit, bounce, landing and death. A button plays each on demand, another switches armor (full, helmet only, none), and a caption names the item drawing what's on screen. It uses the game's own drawing code (`TrailView.draw_ribbon` / `draw_dash_ribbon`, `Cosmetics.draw_fx`, `RiderView`), so it shows exactly what opponents see.

**Look-alike opponent:** each player always keeps their own skins, mirror matches included. When your opponent (bot or online) has the same mount and rider as you, it gets a red 1 px outline on your screen (`Game.enemy_outlined`, `RiderView.outline`). This replaced swapping the opponent to other skins in online mirror matches, which hid what they had chosen. Not used in local 2-player or replays.

### Art scale

- **One pixel size, 2 art px per game px (2026-12-11 art pass).** The first art mixed pixel sizes: rider art was drawn at 0.58 game px per art px while platforms and backgrounds were 1:1, so riders looked like ants next to chunky ledges (user feedback). Rider layers are now drawn at exactly `Cosmetics.ART_SCALE` = 0.5, so there's no fractional scaling, and arena art is moving to the same density (platform test at 280 px wide looked right; arena regeneration is the next pass).
- **Rider size 28 → 32 game px** (user: "up them slightly one more time"); the hitbox is 64 art px. Mounts are generated at 80×80, about 2.5× the pixels of the old 56×56, leaving room for detailed, sellable variants.
- **Effect art** (trails, bounce, hit, death, dash ribbons) keeps its old size relative to the rider: `Cosmetics.FX_SCALE` = 32/48.
- **Rider canvas:** each rider layer is a 128×128 canvas. Its centre (64,64) is the hitbox centre, the hitbox is art px 32..96, and the mount's feet sit on y = 96, the hitbox bottom.
- **Arena art** is still 1:1 game px (background 640×360, ground strip 640×32, platforms 140 px wide) until its pass. PixelLab can't make a 1280×720 background, so backgrounds will stay a softer, distant layer at 1:1.
- **Changing the hitbox again:** update `HITBOX_GAME_PX`, `CANVAS`, `MOUNT_GEN` in `tools/art/gen_cosmetics.py` and the constants in `Cosmetics`, then regenerate the mount, rider, chest, helmet and lance slots.

### Layering and fairness

- **Draw order:** **far wing** → mount (standing body or gallop frame) → rider → chest (lives ≥ 3) → helmet (lives ≥ 2) → lance → **hand on the lance** (rider `hand.png`, then the chest's `chest_hand.png`) → **near wing** → pennant. Armor and helmet remain the life display.
- **One wing in front, one behind** (user: "two in front is silly"). A wing set is one near-side wing in four poses: `fold`, `up`, `mid` (glide) and `down`. Each pose is made as an edit of the canonical mount, so its root sits on the mount's back. `RiderView` draws the sprite twice: as the near wing in front of the rider and lance, and darkened (`FAR_WING_SHADE`), 3 px back and 4 px up (`FAR_WING_OFFSET`), behind the mount as the far wing. Raised wings may cover the rider (user: fine). On other mounts the wings follow `saddle_offset`.
- **Wing poses:** `fold` on the ground; a wing beat for 8 ticks after a flap (up, up, mid, down, down, mid...); `mid` otherwise.
- **Mount animation** (user: still legs looked funny). Mounts are wingless: `body.png` stands, and `run_0..7.png` is a looping gallop made with PixelLab `animate-with-text-v3`. The pipeline animates the standing body into a gallop, then asks for one stride that starts and ends on a mid-gallop frame, so it loops. The gallop plays when moving on the ground (4 ticks per frame), in the air (5, a flying-horse gallop) and dashing (2). Each frame stores a `bob` (art px). Wings and the rider follow it, the rider at most 2 art px (`RIDER_BOB_MAX`) so the hand stays on the lance, which never leaves the sim's lance tip.
  - Every frame is a side profile. Facing switches by an instant left/right flip, with no turn or rotation frames (user decision).
- **Rider pose** (user decision): an aggressive jousting stance, leaning forward with a **straight back** (not rounded), head up, the near hand gripping the lance at the waist with the lance tucked under the arm.
  - The base rider is generated as an edit of the mount with a guide lance drawn exactly where `RiderView` pins every lance, so the hand lands on the real lance line. The hand pixels on the shaft are split into `hand.png` and drawn over whichever lance skin is equipped; chests do the same with `chest_hand.png` (gauntlets).
  - The image editor rounds the back when asked to lean. A pixel shear kept the back straight but squished the art, especially helmets (user), so it's gone (`base_rider_lean` 0). The pose comes from the prompt alone ("upper body pitched forward over the horse's neck, spine straight, head up"); seed 201 was picked from 24 candidates.
  - Restyles and armor are edits of the base composite. Armor pieces are solid shapes (holes inside the rider filled), and restyled riders are trimmed to the shared body wherever armor goes, so no shirt shows through or around armor.
  - Riders, armor and helmets must not change the mount; prompts that say "charging" make the horse gallop.
- **One shared rider body** (user decision): the base rider is the only pose. Other riders are restyles of it (hair, clothes, skin), accepted only if their silhouette overlaps the base body by ≥ 80%, so every chest and helmet fits every rider. The old Squire had a different body with the arm held straight out; that pose is not allowed.
- **Hitbox:** comes only from `SimTunables`; sprites are never used for collision.
- **Lance:** every lance item stores its tip pixel. `RiderView` pins that pixel to the sim lance tip: x = facing·(hw + `LANCE_REACH`), y = `lance_tip_offset_y`. Any lance skin shows the true contact height.
- **Pennant:** a pennant in the player's colour (P1 blue, P2 orange) hangs from every lance. Players stay distinguishable even with identical loadouts. It's procedural, not a cosmetic.
- **State tints:** red for 12 ticks after a hit, grey when out of lives, and the existing invulnerability blink.

### Effects

Effects are PixelLab VFX spritesheets with per-frame durations and a pivot. Each one is triggered by an event tick in the state, so it is rollback- and replay-safe:

| Effect | Trigger | Whose cosmetic | Where |
|---|---|---|---|
| hit | `ev_hit` on the victim | the **attacker's** (a kill-effect style reward) | on the victim |
| bounce | `ev_bounce` (equal-height clash) | each rider's own | on their side of the contact; also used for ceiling bounces |
| death | `ev_lava` (hazard touch, including a drag) | the dying rider's own | at `death_x` on the lava line |
| movement trail | a tapered ribbon along the last 28 ticks of the rider's path, fading with speed (user asked for a beam/ribbon instead of puffs) | the rider's own: colours + style in item.json `ribbon` (`wind`: streak lines; `sparkle`: twinkling stars) | behind the rider |
| dash trail | the whole dash, then a 10-tick fade (from when the dash really ended, including flap-cancels) | the rider's own | behind the rider |
| armor burst | a hit that costs the chest (lives 3→2) or the helmet (2→1) | the victim's own piece | where the piece was |

**Dash trail.** A continuous ribbon texture (bright head on the right) stretched from the dash start to the rider, plus 3 afterimages of the rider tinted with the item's colour.
- It's drawn every frame for the whole dash, replacing the earlier puffs, which sputtered out.
- Ribbon length is the distance actually travelled since `ev_dash`, capped at 90 px.

**Armor burst.** The lost piece's own sprite flashes white with a starburst ring. Then it breaks into 7×7 art px chunks that fly outward and away from the attacker, arc under gravity and spin for 60 ticks.
- Each chunk has a dark backing so it reads on any background.
- The motion is a pure function of (hit tick, chunk index), so re-drawing after a rollback gives the same result.

**Match-end sequence.** When the match ends the sim stops; a visual-only clock (`Game.post_ticks`, 160 ticks ≈ 2.7 s) runs `VictoryView`'s sequence, then the results panel appears. Views take their tick from `Game.view_tick()`; the HUD timer stays on the sim tick. Replays and hashes are unaffected.

| ticks after the end | what happens |
|---|---|
| 0–40 | light screen flash; the loser rises out of the lava and blinks white/red, faster and faster |
| 40 | the loser shatters: every visible layer (mount, rider, armor, lance) breaks into chunks; big flash, starburst, screen shake; the loser's own death cosmetic plays there (instead of at the lava) |
| 30–80 | camera eases to 2× zoom on the winner, who hovers with their Win Aura behind them (default: light rays, gold + player colour) |
| 60 | "P1 WINS!" slams in (near the top; near the bottom when the winner is in the top half of the screen, so it never covers them: user report 2026-12-12) with a shine sweep and the winner's Confetti; end sound |
| 160 | results panel, above or below the winner, whichever side is clear (`Game._show_end_panel`; the band between its two places, y 118–242, is taller than the zoomed rider); the banner hides (the panel names the winner) |

A draw shatters both riders with no zoom. Tunables are constants at the top of `client/render/victory_view.gd`.

**Home screen** (`client/ui/home_screen.gd`, user direction 2026-12-12: model it on other competitive games). The common mobile competitive layout (Brawl Stars, Clash Royale, Marvel Snap): a bottom tab bar (HOME, PROFILE, REPLAYS, SETTINGS), a top bar with your name (opens Profile) and the title.
- HOME: your rider at 3x in a spotlight over your arena's background (dimmed), hovering with slow wing beats; "Knight on a Winged Warhorse" and a Change look button under it. On the right a mode picker and one big PLAY button. Modes: QUICK MATCH (online 1v1, casual), EVENT (see "The Event"), RANKED (locked, "Coming soon": ranking is a Later item), VS BOTS (Easy / Medium / Hard chips appear under it). The last mode is remembered in `user://menu.cfg`.
- PROFILE: name and cosmetics (the old Profile screen). REPLAYS: the replay list. SETTINGS: online options (server, input delay, network simulator; moved off the Quick Match screen), controls, and DEVELOPER tools (Local 2P, Bot vs Bot, Aggressive bot, Determinism tests, Player 2 look).
- Look: `client/ui/ui_style.gd` builds one theme (dark navy panels, blue-grey edges, gold for selected, outlined text, an orange PLAY button). Dev flag `-- --home=<tab>` opens a tab directly.

**Match-start intro.** Before tick 0 a visual-only clock (`Game.intro_ticks`, `IntroView.TOTAL` = 310 ticks, about 5.2 s) shows each rider off, then "VS". The sim doesn't start until it ends, so it can't affect a match; replays (and `--nointro`) skip it. User direction (2026-12-12): show the character off zoomed in, on foot, with an introduction animation per character (a knight kneeling as light shines down from their god, one whose raised hand is struck by lightning, one playing with void in their hand), then they mount and it moves to the next character. User choice: the intro wears the player's own helmet and chest (PixelLab equipment).

Each rider gets a 130-tick segment (`IntroView.SEG`; P1 from 0, P2 from 130). The length is the same for every rider, so online clients agree on when the match starts.

| ticks into the segment | what happens |
|---|---|
| 0–8 | flash cut to the rider's stage: the arena background zoomed and darkened, a pool of light; name card slides in |
| 8–98 | the rider on foot at 2.2x (about twice the in-game rider's detail), playing its intro animation in its own armour, with its effect |
| 98–112 | the rider crouches and leaps up out of the shot (speed lines) |
| 112–130 | flash cut to the arena at 3x: the mounted rider drops into the shot, spotlight rays |

Then 260–285 the camera pulls back with "VS", 282 "READY...", 310 the match starts and "JOUST!" slams in. A rider without intro art holds the arena camera on it, mounted, for its whole segment. P2 is mirrored (faces left).

Effects (`client/render/intro_stage.gd`, drawn in code so the armour layers stay clean): `holy` (Knight) a golden beam on the bowed head with rising motes, rays bursting as he stands; `storm` (Squire) clouds gather, a bolt strikes the raised hand with a white flash, sparks crackle round the arm; `void` (Void) a swirl of void and stars above the open palm, gone when the hand closes.

Art: `tools/art/make_intro.py` (PixelLab characters and equipment). Per base rider: a standing side-view character styled on the in-game rider (`/create-character-pro`, 96 px, about 15 generations), one 17-frame `v3` animation facing east (about 5), each helmet and chest cosmetic as an equipment item (7 each; make them one at a time: an item that grows the canvas misplaces one made alongside it), then the items put on the animation (about 12 per item). `export` writes `art/cosmetics/rider/<id>/intro/bare.png` plus one strip per item (`helmet_<id>.png`, `chest_<id>.png`), aligned pixel for pixel and cropped to one shared box, and the `"intro"` entry (frames, size, feet, effect, items) in the rider's `item.json`, which reaches the catalog. The stage draws bare, chest, helmet for the player's equipped items; an item with no intro layer is left off.

Status (2026-12-12): all three riders have intro art.
- The Knight (holy) has the Great Helm and Steel Breastplate layers.
- The Squire (storm) and the Void (void) are bare only: no helmet or chest layers yet. For the MVP they appear on foot without the equipped armour.
- Still to make, if wanted later: the other 8 items on the Knight, and all 10 on the Squire and the Void.

Without items, PixelLab's equipment export returns 404. `make_intro.py export` then falls back to the plain animation frames, bare layer only.

`export` also records `intro.hand`: one `[x, y]` per frame, in the cropped frame. IntroStage aims the effects there:
- storm: the bolt and the sparks;
- void: the orb, drawn 18 px above the palm.

How the hand is found:
- storm: the highest pixel in front of the face;
- void: the frontmost pixel between the shoulders and the waist.

With no hand data, IntroStage falls back to fixed offsets from the head and feet. The Void also gets a purple backlight, so the black figure reads against dark backgrounds.

Decision (2026-12-12): for now, keep one intro per rider type (Knight holy, Squire storm, Void void). Hold off on more PixelLab spending. Not settled yet: weapon types and battlefield pickups may come later. If they do, intros may move to one per weapon type, with special items as variations of that weapon's intro, so wait before making many intro variants.

**Draw order.** `TrailView` is drawn behind the riders and `FxView` in front of them.

**Rollback and restart.** Trail puffs, position history and bursts are client-side lists. Entries newer than the current tick are dropped.

Every slot without art falls back to a procedural effect.

### Art pipeline (`tools/art/`)

- **Sources:**
  - `recipes.json` holds every prompt and seed.
  - `gen_cosmetics.py` calls the PixelLab v2 API through `pl_client.py`, using the token in `PIXELLAB_API_TOKEN`.
- **Outputs:** go to `art/cosmetics/<slot>/<id>/` with an `item.json` holding the name, anchors and the recipe used.
  - `art/cosmetics/catalog.json` is what the game reads. This avoids directory listing in exported builds; the Android preset includes it.
  - Intermediates and a review contact sheet go to `art/_work/`, which is git-ignored and Godot-ignored.
- **Base parts** (mounts, lances, arena) use PixelLab's `create-image-pixen`. In tests it gave much cleaner sprites than bitforge or mask-constrained inpainting.
- **Layers by difference:**
  - The canonical mount (`canonical: true`) is pixen-edited (`edit-image-pixen`) with "add a rider". The rider layer is the per-pixel difference.
  - Chest and helmet layers are differences of further edits of that composite, so all layers line up by construction.
  - Specks under 5 px are removed.
- **Calibration:**
  - Each other mount gets the same "add a rider" edit (same seed). The offset that best overlaps that rider with the canonical rider becomes its `saddle_offset`.
  - Each other rider stores a `head_offset`, which aligns their upper body with the canonical rider so helmets and chests sit on their heads.
- **Mount poses:** `flap` and `glide` are edits of `stand`, re-aligned onto it.
  - Each pose must stay a side profile. Front views are mirror-symmetric, so a pose whose silhouette is much more mirror-symmetric than `stand` (slack: flap 0.15, glide 0.06) is regenerated with a new seed, falling back to `stand`.
  - `--pose glide` regenerates just that pose and keeps `stand`, so rider alignment is untouched.
- **Dash ribbons** (`dash` slot): pixen 128×32, cropped. Each item stores the afterimage `tint`.
- **Lances:** auto-retried if background removal fails or the result isn't horizontal. The tip is the right-most opaque column.
- **Platforms and ground:** store `surface_y`, the median top opaque row, which is drawn on the collision surface.
- **Cost:** about 1 subscription generation per image or edit, and 1 per "lite" VFX. The starter set (24 items) cost about 35 generations.

**Avoiding Joust's look.** The starter mounts are a winged warhorse and a griffin. A knight on an ostrich is the signature look of *Joust*, and the brief asks for an original look.

## Tutorial (first launch)

**When it runs.** On first launch, after you pick a name and press Back, the game starts the tutorial. It also runs once for anyone who already has a name, so current testers see it once. After that it only runs from Settings > CONTROLS > "Play the tutorial". Skip is always on screen. Finishing or skipping is saved as `[tutorial] done` in `user://menu.cfg`.

**The match.** It's a real match (Game mode "tutorial") against `TutorialDummy`, an opponent that never attacks.
- The dummy hovers at y 240, below the middle, so it's easy to get above. It drifts and turns every 200 ticks, and flaps at most every 11 ticks.
- The ground never sinks. The tutorial uses a copy of the tunables with sink and sudden death at 36000 ticks and the hard cap at 54000.
- No intro, no replay, no DBG button. If the app goes to the background, it pauses like a bot match.

**Steps** (`TutorialView`; one instruction panel at the top, "n/5 TITLE", and a hint drawn on the field):

| Step | Done when | Hint |
|---|---|---|
| FLAP | 5 flaps | pulsing TAP targets on the left and right |
| DASH | 2 dashes | an animated finger SWIPE |
| JOUST | hit the dummy once | a bouncing arrow over the dummy |
| STAY UP | 330 ticks pass (a tip about the lava and the hand) | the floor glows |
| FINISH | win the match | the arrow over the dummy |

- "NICE!" shows for 50 ticks between steps.
- Losing restarts the match at the same step with "Try again! Stay higher than them."
- Winning before the JOUST step restarts too. Winning from JOUST on shows "YOU'RE READY!" with a "Let's go!" button that goes to Home.
- Without a touchscreen, the text names the keys instead.

**Dev flags:**
- `--tutorial` starts it.
- `--tutorialstep=N` starts at step N (for screenshots).
- `--tutorialbot` has a hard bot play it and prints each step.
- A bot run reached every step and completed.

## App icon and splash

The art in `art/brand/` is made from the in-game Knight on the Winged Warhorse (default loadout, wings-up pose) over a pixel dusk sky with a sun.

**How it's made:**
1. `tools/art/render_rider.gd` renders the rider through `RiderView` into `build/icon/`. Run it with a window, not headless:
   `godot --path . --script res://tools/art/render_rider.gd -- build/icon`
2. `tools/art/make_icon.py` composes the images.

**The title** "FLYING WITH / SHARP OBJECTS" uses an original 5x7 pixel font defined in that script, so there are no font files or licences.

| Image | Use |
|---|---|
| `icon_fg_432.png`, `icon_bg_432.png` | Android adaptive icon layers. Drawn on a 108 px grid; the rider sits inside the central 66 px safe circle. |
| `icon_192.png` | Android legacy icon: both layers, cropped to the visible central 72 px. |
| `icon.png` | Project/desktop icon, the same composite at 512 px. |
| `splash.png` | Boot splash, 640x360 at 2x: the title over the rider. Shown with Keep stretch, no filtering, on a navy background colour. |
| `logo.png` | The title alone at 1 px per font pixel, for later use. |
| `discord_icon.png`, `discord_banner.png` | Discord server icon (512, the launcher framing; Discord shows it as a circle) and banner (960x540, the splash scaled down). |

## Audio and feel

`Sfx` (autoload, `client/audio/sfx.gd`) owns sound effects, music, vibration and their settings.

**Buses.** Master has two child buses, Music and SFX, created at startup. A volume at 0 mutes its bus.

**Sound effects.** Placeholder tones synthesized at startup; there are no sound files.

**Music.** Placeholder chiptune loops, made by `tools/audio/make_music.py` (numpy, no samples) into `art/audio/`:

| Track | File | Key | Tempo | Length |
|---|---|---|---|---|
| menu | `music_menu.wav` | D minor | 96 bpm | 40 s |
| battle | `music_battle.wav` | A minor | 150 bpm | 25.6 s |

- The files are 22 kHz mono WAV; Godot compresses them to QOA on import.
- Notes that ring past the end of a loop are wrapped onto its start, so loops don't click.
- `Sfx.music(track)` cross-fades over 0.6 s and sets the loop in code.
- Menu screens play "menu"; matches (including replays) play "battle".

**Vibration** (`Sfx.buzz(ms, strength)`; phones only; needs the Android VIBRATE permission). Triggered from `Game._buzz_events`, once per simulated tick:

| Event | Vibration |
|---|---|
| You are hit | 70 ms, full strength |
| You hit the opponent | 35 ms, half strength |
| You fall in the lava or get grabbed by the hand | 110 ms |
| Lance clash (bounce) | 20 ms |

There is no vibration in replays or bot-vs-bot. In Local 2P both riders count as "you".

**Settings.** The AUDIO & FEEL section at the top of the Settings tab has Music volume (default 0.6), Sound effects volume (default 0.8) and Vibration (default on). They are saved in `user://settings.cfg`.

## Profile

- **Name.** `Profile` (`client/profile.gd`) keeps the player's display name in `user://profile.cfg`. The first launch opens the Profile screen and won't leave it without a name.
- **Rules.** At most 14 characters: letters (any language with upper/lower case), digits, space, `-`, `_`, `.`; repeated spaces collapse. The server runs the same `Profile.sanitize` on names it relays. **No profanity filter yet:** needed before anything public (the brief asks for reporting and filtering with guilds).
- **Where it shows.** The VS intro cards (name in capitals, "P1  YOU", and under it a strip with the equipped weapon's art and skin name, e.g. "Void Axe"; it showed "Knight on a Winged Warhorse" until 2026-12-22, when the user asked for the weapon instead. Rank, title and a chosen card background go here later) and the win banner ("ANTHONY WINS!"). Online, HELLO carries the name and START gives each client `opponent_name`; a missing name shows as OPPONENT. Vs bot: BOT; local 2P: your name and PLAYER 2.
- **Cosmetics.** The Profile screen shows your rider (loadout P1: what opponents see online), the arena and the name. "Player 2 / bot look" opens the full two-player cosmetics screen for local play.
- The look, weapon and ability are also saved to the player's account (see Accounts). The typed name stays on the phone: with accounts on, the account keeps the name (see Accounts), and the old one is suggested on the first screen.

## Accounts

Design approved by the user 2026-12-23, built in stages. **Stages A (automatic accounts), B (tickets and recorded results) and C (names, stats, recovery and delete screens) are built, on the PC only; C is on a phone, with only its first screen checked so far. No released build uses them:** the game needs the dev flags `--account=URL --accountkey=KEY`, and the match server needs `--accounts=FILE`. Without them both work as before, and old and new builds still play together (tested both ways, 2026-12-23).

**Principles** (collect as little as possible):
- **Automatic.** The game makes a random 256-bit ID on first launch, keeps it in `user://account.cfg` and signs in with it. It isn't based on the phone. No email, Google link or password.
- **Recovery code** to change phones, e.g. `K7QM-4TXR-9HWP-3DNC`: 16 characters from 30 that aren't easily confused, about 78 bits. The server keeps only a hash. A new code cancels the old one. Lose the phone without the code and the account is lost.
- **Players type their name** (user decision 2026-12-23; a picker with word lists was built first and replaced the same day). It's the only text a phone can store, and the server checks it.
- **Everything works offline.** Changes made offline are sent at the next connection.

**Pieces:**

| File | Job |
|---|---|
| `backend/fwso.js` | The rules, run inside Nakama 3.43.1. Phones can call `setup_get`, `setup_save`, `name_set`, `account_delete`, `recovery_create`, `recovery_redeem`, `match_ticket`, `stats_get`, `report_name`, the guild calls (`guild_*`, `chat_*`, `block*`, `friendly_*`, `report_guild`), `mail_get`, `mail_read` and `mail_delete`; the match server `match_result` and `cleanup`. |
| `net/account_gate.gd` | `AccountGate`: the match server's side. Checks tickets, reports results. |
| `client/account_client.gd` | `AccountClient`: sign-in, syncing the setup, recovery, tickets, stats. Plain HTTP requests, no Nakama addon. |
| `client/ui/account_pages.gd` | `AccountPages`: name, Mail, stats, recovery code (show, enter), delete. |
| `client/ui/guild_pages.gd` | `GuildPages`: the Guild tab, chat, members, making a guild, blocked players. |
| `client/ui/guild_banner.gd` | `GuildBanner`: draws a banner from its four numbers. |
| `tools/review.py` | The page where we decide about reported names. |
| `tools/backend.py` | Installs, starts and stops Nakama, PostgreSQL 17 and a match server on the PC. Makes random keys in `build/backend` (not in git). Nakama and PostgreSQL listen on 127.0.0.1 only. |
| `tools/backend_test.py` | End-to-end test against throwaway copies, three parts at once (about a minute). `tests/account_screens.gd` presses the real menus' buttons. |

**Decisions:**
- **Everything else in Nakama is refused.** It offers email sign-up, chat, display names, groups and open storage to any phone by default. `fwso.js` blocks each one; open one only when a feature needs it. A typed username sent along with a sign-in is dropped. After upgrading Nakama, run the test: it tries every route.
- **Setup rules.** Only catalog-style ids (`a-z0-9_`) and small numbers are stored, so it can't carry a message. The server doesn't check that an item exists; ownership comes with the shop.
- **Who wins when they differ.** A change made on this phone since the last sync wins; otherwise the server's copy does. A server copy never replaces the setup during a match.
- **After recovery both phones stay signed in** to the account. The account the new phone had before is left behind.
- **Wrong recovery codes:** 5 per account or 20 per internet address, then a 15-minute wait. Counted in memory, so addresses aren't stored.
- **No Docker.** Nakama and PostgreSQL run directly on Windows; the PC has virtualization turned off.
- **Load** (PC, 32 connections, 20 s): about 5,300 calls/s, 99% under 14 ms, no failures. This says nothing about the small live server.

**Joining a match (stage B):**
1. The game saves any changed setup, then asks the account server for a **ticket**: account, look, arena, weapon and ability as saved there, signed (HMAC-SHA256). It works once and for 60 s.
2. HELLO carries only the ticket. The match server checks the signature and uses nothing else the phone says.
3. An account can't play itself for free wins: a second connection takes over from a waiting one and is refused during a match.
- The ticket carries the player's name, so nobody can show up under another one.
- `NetProtocol.PROTOCOL` stays 3 so testers aren't cut off. Raise it when the live server starts requiring tickets.

**Recording a result (stage B):**
- The match server writes each result to a folder (the outbox) first and deletes it once the account server has it. It retries with growing waits up to a minute. So a result survives either server going down; a match still being played when the match server itself stops is lost.
- Each match has a random ID and counts once, however often it is sent. The match, both histories and both totals are written together or not at all.
- Only the match server's private key can report. Phones can't, and can only read their own totals and last 20 matches.
- Both players leaving = "abandoned": recorded with who left when, no win or loss. Ranked decides what that costs.
- Kept: matches and histories 90 days, recordings (inputs only, replayable) 30 days, totals with the account. The match server asks for the cleanup once a day.
- **Match server logs hold connection numbers and account IDs**, never internet addresses or names. This applies without accounts too, from the next server update.

**Database: PostgreSQL** (user decision, 2026-12-23: try it, and switch to CockroachDB if it doesn't work). Nakama officially supports CockroachDB and calls PostgreSQL unofficial. The account rules use Nakama's storage, plus one cleanup query to re-check if we switch.

**Typed names (built 2026-12-23):**
- Typed in Profile and on the first screen. 3 to 14 plain letters and digits, with single spaces, `-`, `_` or `.` between them. Plain letters only, because look-alike letters from other alphabets would get around the filter.
- **One owner each.** Capitals, spaces and the swaps 0/O and 1/L/I don't make a different name, so nobody can pose as "redderick" with "Redder1ck". A name is free again once its owner changes it or deletes the account.
- **Filter** (`nameAllowed` in `fwso.js`): rude words and hate, also when spaced out or written with digits; web addresses; more than 6 digits (phone numbers); and names that pass for us ("Admin"). Words that hide in harmless names ("Bass", "Hancock") are refused only as whole words. It stops the obvious, not everything.
- **Removing a name:** `python tools/backend.py remove-name "Bad Name"`. The owner becomes something like "Rusty Tiger 4821", made from our word lists, until they type another. Nobody can take the removed name again. The owner gets a Mail.
- With no connection the name is used on the phone and asked for later. If it turns out to be taken, the player keeps the name they had, or is asked again.
- 30 tries, then a 15-minute wait. There is no limit on how often a name changes.
- First launch: type a name, then the tutorial. "I have a recovery code" is on the same screen. The look is chosen later in Profile.

**Screens (stage C):**
- **Stats** (Profile): totals, per weapon, last 20 matches. Phones get opponents' names, not account IDs.
- **Recovery code** (Settings > Move to a new phone): the phone remembers its code, so it can be shown again without cancelling the one written down. It asks the server whether that code still works. Codes are typed on our own keys, because the phone's keyboard would cover the screen.
- **Reminder**, once, when leaving an online match, if the player had 10 or more finished matches at launch and has no code. The one before a first purchase comes with the shop.
- **Delete** (Settings): two steps, with the buttons swapped on the second so a double tap can't confirm. Removes the account, name, setup, totals, history and code at once and signs out every phone. Opponents keep the match, with "Deleted player". The phone goes back to the first screen and sends nothing until a new name is picked. A second phone that was signed in starts a new account and asks for the same name.

**Trying it on a phone:** `python tools/backend.py phone`, with a debug build installed. The account server is reached through the USB cable, so nothing new is opened on the Wi-Fi; matches go over Wi-Fi. The game reads its flags from `user://dev_args.txt` (debug builds only). First run 2026-12-23: the phone made its account and showed the name screen; a match from the phone is not yet checked.

**Reporting names (built 2026-12-23):**
- **In the game:** "Report name" beside the results panel after an online match, and on each match in My stats. It asks "Sure?" first. Only with an account.
- **Only someone who played that match can report**, and each player counts once per name. The match server gives both players the match's id with the result (`record`); the phone sends that id and the name it showed, never an account. If the player has another name by then, nothing is reported.
- **3 different reporters hide the name** from other players ("Unnamed player", "OPPONENT" in a match) until we decide. The owner still sees it and gets a Mail that we're checking.
- **We decide** on `python tools/backend.py review`, a page on this PC only: it's fine, take the name away, take it away and warn, or take it away and stop the player choosing their own name (see Suspensions). `status` says how many are waiting.
  - Fine: the name can't be reported again. If it was hidden, the owner gets a Mail that it's back.
  - Taken away: as with `remove-name`.
- **The page shows how often that player lost a name or was warned before.** That's kept in its own record (`RECORD`), because players can delete their Mail.
- Changing the name yourself doesn't drop a report; we can still stop others from using it.
- Reporters are stored only as a hash, enough to count each once. All of it goes with the reported player's account. 20 reports, then a 15-minute wait.
- **Known gap:** three friends can hide someone's name until we look. If it happens, approving the name ends it for good.
- **Not built:** reporting cheating; a review page for the real server (this one works there through an SSH tunnel); a nudge when a report comes in. Guilds and chat messages use the same reports (see Guilds, Guild chat).

**Suspensions (built 2026-12-23):** two separate things, kept in one record per player (`BAN`).
- **No online play**, for cheating or win trading: `python tools/backend.py suspend "Name" 7 cheating|trading`, or `forever` instead of the days. `unsuspend "Name"` ends it early, and so does the review page, which lists everyone suspended.
  - The account server gives no ticket, so the match server never lets them in. Play shows why and until when, and offers a bot.
  - They can still sign in, read Mail, change their look and see their matches; otherwise they'd never learn why.
  - Suspended during a match: the match plays out and counts, so the opponent loses nothing. Then no rematch: the account server answers a result with who must stop (`stop`). A rematch both asked for in the same instant can still start.
- **No name of their own**, for repeated bad names: the first time a warning, the second 30 days, the third for good. The review page outlines the usual step in gold; we still choose. They keep the name we gave them and can play online. Profile says why and until when.
- Each sends one Mail, and one more if we end it early. They end by themselves at the date (UTC), without a Mail.
- `RECORD` counts suspensions too, shown on the review page.
- **Known gap:** accounts are free and hold nothing personal, so a suspended player can delete theirs, or reinstall, and start again with an empty record. They lose their progress, name and later their purchases. Stopping it needs something tied to the phone, such as Google's Play Integrity; decide with the Play release and the privacy policy.
- **Not built:** finding cheaters or fixed matches (we decide by hand, from the saved recordings), and an "Ask us to check again" button.

**Mail (built 2026-12-23):** messages from us to one player. One way: players can't write to us or to each other in it.
- **An envelope** beside the player's name, on every tab. While something is unread it turns gold, glows and shows the number in red. It opens the inbox. Only with an account.
- **What's sent today:** what happens to a reported name, suspensions, and a ready-made warning: `python tools/backend.py warn "Name" name|cheating|trading`.
- **Nothing opens by itself** (user, 2026-12-23). The first version popped messages up on Home, which marked them read before the player ever saw a number.
- **Delete** is on each message: gone at once, on every phone with that account. So Mail is not our record of who was warned (`RECORD` is, see Reporting names).
- **The server writes the texts** (`mailText` in `fwso.js`), so they can be changed or added without a new build. Whoever sends a warning picks a reason; nothing is written by hand. A removed name is never repeated.
- The game looks for Mail at launch, on coming back to the menu or the app, when the inbox opens, and every 4 s or so outside matches. (Once a minute at first: too slow, the envelope seemed broken.) Before a public release, make that longer or have the server tell the phone, because every idle player asks. A name removed while the game is open changes there too, within seconds.
- Opening a message marks it read, on every phone with that account. Read messages are deleted 90 days after they were sent (`cleanup`); unread ones stay. All of it goes with the account.
- **Not built:** rewards, news to everyone, and an "Ask us to check again" button. Each adds a kind to `mailText`.

**Not done yet:** removing accounts unused for 24 months (before launch).

**Unexplained (2026-12-23):** in one headless test run, the player who had been waiting went silent the moment the match started and hung. The server handled it as a player leaving. It didn't happen again in 112 more starts (with and without accounts). If a tester reports a freeze at the start of an online match, begin here.

**Next stages:** D the real server; E privacy policy, last, so it covers both.

## Online (Phase 2)

**Model.** Rollback with a server-authoritative relay, as the brief decided.
- Clients send only their inputs. Each client simulates immediately, predicting the opponent's input, and rolls back and re-simulates when the real input arrives.
- The headless server runs the same sim on real inputs only. Its result is the authority on hits and the winner.

**Pieces** (`net/`):

| Class | Job |
|---|---|
| `NetProtocol` | Wire format. Channel 0 is reliable control messages (`[type] + var_to_bytes(dict)`). Channel 1 is unreliable input packets. |
| `RollbackSession` | Client rollback, pure logic: input delay, prediction, snapshots, re-simulation, confirmed-state hash checkpoints, building the match replay. |
| `ServerMatch` | One match on the server, pure logic: both input logs, the authoritative sim, desync detection from client checkpoints. |
| `MatchServer` | ENet host: pairs clients in join order, relays inputs, reports results, forfeits on disconnect or a 10 s silence. |
| `NetClient` | ENet client: connect, HELLO, decode messages, send inputs, network simulator on both directions. |
| `NetSim` | Adds latency, jitter and loss. Reliable packets are never dropped and stay in order. |
| `ServerFinder` | Play Online's server lookup: a LAN beacon, else the built-in `PUBLIC_SERVER`. |

**Decisions:**
- **Prediction is NONE, not "repeat last input".** This deviates from the brief's default. Inputs here are one-tick impulses (a flap is a single tick), so repeating the last input would predict a flap on every tick.
- **Input delay** defaults to 2 ticks and is chosen per client (0–4) on the online screen. On a clean LAN, 2 ticks means almost no rollbacks.
- **Max prediction is 12 ticks (200 ms).** Beyond that the client stalls instead of predicting further, so rollbacks are never deeper than 12 ticks: about 0.2 ms of re-simulation on the phone.
- **Redundant inputs.** Every input packet carries all of the sender's inputs the other side hasn't acknowledged (up to 64), so a lost packet costs nothing; the next one carries the same inputs. Acknowledgements ride on the packets going the other way.
- **Time sync.** Each client reports its tick, and the server forwards it to the opponent. A client more than 1 tick ahead (opponent's tick plus one round trip) holds every 4th frame until the other catches up. This keeps the rollback load even between the two players.
- **Desync detection.** Every 60 ticks each client sends the hash of its confirmed state (all inputs real) to the server, which compares it with its own sim. A mismatch is logged on the server and shown to both players. The server's result counts either way.
- **Match end.** A client only ends the match when the result is reached on confirmed inputs, never on a prediction. The end panel then waits for the server's RESULT and shows whether it matches.
- **Leaving mid-match (2026-12-12; replaced forfeits).** A disconnect, or 3 s with no packets during a match, makes that player "gone". The match is not abandoned:
  - From the tick their input log ended, the server fills their inputs with NONE (`ServerMatch.leave`). Their rider goes limp, falls, and is easy to finish off.
  - The remaining client gets those NONE inputs like any others, so every sim stays in step, and the match ends with a normal, server-confirmed result and replay.
  - The other client receives `OPPONENT_LEFT {in_match: true, tick}`. It stops time-syncing against the leaver and shows a crossed-out signal icon with "LEFT" over that rider.
  - A pulsing amber signal icon shows while we wait more than 300 ms on the opponent's inputs (a stall past the prediction window).
  - The silence clock starts at match start: a player waiting in the queue sends nothing.
  - If both players leave, the match is dropped.
- **App sent to the background** (`NOTIFICATION_APPLICATION_PAUSED`):
  - Online: you leave the match ("You left the match").
  - Bot and Local 2P: the game pauses, with a Resume / Menu panel.
- **Rematch.** After a match, the two players stay paired on the server until one leaves.
  - The end panel offers Rematch, New opponent and Menu.
  - The first Rematch is sent to the other player as an offer ("NAME wants a rematch!", and their button becomes "Accept rematch").
  - When both have asked, a new match starts with the sides swapped, so the other player's arena is used.
  - If either leaves, the other sees "Your opponent left" and Rematch is disabled.
  - New opponent disconnects and searches again.
  - Messages: REMATCH (client to server), REMATCH_OFFER and OPPONENT_LEFT {in_match: false} (server to client).
- **Protocol 3** (sim v8): inputs are 7 bits (still one byte each on the wire), and HELLO carries the player's kit; the server puts both kits in that match's tunables. Old builds are refused with a version mismatch, so testers and the server update together.
- **Match tag on input packets** (protocol 2). Every INPUT/REMOTE packet carries `match_id & 255`, and packets for another match are dropped. Without it, a packet still in flight from the last match told the client its match-2 inputs were already acknowledged up to tick 700, and the rematch hung (found by `net_test -Rematches 1`).
- **Quick Match screen.** While queued it shows "Searching for an opponent ... 0:12", with Cancel.
- **Finding a server (no typed address).** Play Online starts searching straight away:
  1. **LAN:** every server broadcasts `CJSRV <protocol> <sim> <port>` to UDP 7778 every 500 ms. The client listens for 1.2 s and joins the first matching server. Broadcasting from the server means only the *phone* receives on 7778; the PC needs no extra firewall rule. VPS servers run with `--no-beacon`.
  2. **Internet:** otherwise it joins `NetProtocol.PUBLIC_SERVER`, the address built into the app (currently the NYC1 droplet).
  3. Settings on the online screen still allow a fixed address, input delay and the network simulator.
- **Versions.** HELLO carries the protocol and `SIM_VERSION`. The server rejects a mismatch, so a phone with an old build can't desync silently.
- **Tunables.** The server sends its `SIM_KEYS` in START, and both clients play with those. Live tunables (F2/DBG), pause, step and restart are disabled online.
- **Cosmetics.** Each client sends its resolved P1 loadout, and the opponent sees it. The arena is P1's (the first player to join).
  - If both riders would look identical (same mount and rider), your screen shows the opponent in the alternate default skins. This is visual only, and each screen decides for itself.
- **Replays.** Online matches are saved like local ones (`*_online.cjr`), rebuilt from the confirmed input logs, so they verify like any other replay.
- **Effects under rollback.** They are driven by `ev_*` ticks in the state, so a corrected prediction redraws correctly. Sounds play once per simulated tick and aren't replayed by re-simulation.

**Testing:**
- **Unit test.** `DeterminismSuite` "netplay" runs two `RollbackSession`s and a `ServerMatch` through a fake network with 1–7 frames of delay, 10% loss and different input delays. Both clients and the server must finish on the same tick and hash, and every checkpoint must agree. It runs on the phone too.
  - A second run has P2 leave at frame 200. P1 and the server must agree, and P1 must win.
- **End to end.** `tools/net_test.ps1 [-NetSim "lat,jit,loss"] [-Delay n]` runs a real server and two headless bot clients over ENet on localhost, with the network simulator on both clients. Results so far:

| Simulated network (per client, each way) | Delay | Result |
|---|---|---|
| none | 2 | in sync, 0 rollbacks |
| 50 ms, ±15 ms jitter, 5% loss | 2 | in sync, ~80–200 rollbacks, max depth 6–7 |
| 120 ms, ±40 ms jitter, 15% loss (~500 ms round trip) | 1 | in sync, max depth 12, ~150 stall ticks (past the prediction window) |
| client killed mid-match (`-KillAfterSec 11`) | 2 | the leaver plays on as NONE inputs; the other client finishes on the server's exact hash and wins |
| `-Rematches 1` | 2 | rematch with the sides swapped; both matches in sync |

## Talking to each other

User direction 2026-12-23: opponents talk with ready-made phrases and emotes, like Clash Royale, without spam. Guild members get real, typed chat.

| Who | How | State |
|---|---|---|
| Opponents in a match | Six ready-made phrases | Built 2026-12-23 |
| Opponents in a match | Four animated emotes | Built 2026-12-23 |
| Guild members | Typed chat, with report and block | Built |

### Phrases in matches (built)

"Good luck!", "Good game!", "Wow!", "Nice hit!", "So close!", "Oops!". Online and against a bot. Code: `net/phrases.gd` (`Phrases`: the list and the limit), `client/ui/phrase_view.gd` (`PhraseView`: everything on screen).

- **Button:** a speech bubble beside the clock, away from both thumbs. It works in the intro, the fight and on the results screen, where it moves next to the panel. The choices close after a pick, after 4 s, or on a tap elsewhere (which still flaps).
- **Touches** reach it before the player's controls and never flap. It doesn't use Godot buttons, because those only follow the first finger.
- **Bubbles** show for 3 s in each player's top corner, clear of the riders, the banner and the results panel.
- **No spam:** one every 3 s, at most 5 until the match ends and 5 after it. The phone greys the choices out; the server enforces it too (with 2.5 s, so uneven delay never drops an honest one).
- **Mute** is in the choices, not on the bubble as first planned: a tap in that corner is easy to make by accident while flapping. It lasts through rematches. Settings > Phrases and emotes turns everything off.
- **Never touches the sim.** Only a number travels, as its own message (`SAY`), so hashes and replays are unaffected. The server drops numbers it doesn't know. Old builds and servers ignore the message, so `PROTOCOL` stays 3 (tested both ways).
- **The bot** says something now and then, under the same limit.
- Add new phrases at the end of the list; never reorder it.
- **Tests:** `tests/phrases_test.gd` (limit, a real server, touches, layout), and `net_test` checks that each client hears the other.

### Emotes (built)

| Emote | Who |
|---|---|
| Laugh | The Void Worm, its mouth opening with each HA |
| Cry | The baby dragon, tears running into a puddle |
| Rage | The great helm, red hot, steam coming off it |
| Shock | The griffin, eye popping, with a "!" |

- They sit beside the phrases in the same choices panel, so opening it covers no more height than before. Everyone has all four.
- **They share the phrases' rules:** one message every 3 s, 5 per match, and the same mute and Settings switch. Each plays for 3 s in a bubble under the player's name; player 2's is mirrored.
- Numbers start at 100 (`Phrases.EMOTE`), so both lists can grow. Older builds and servers ignore them.
- **Art:** `tools/art/make_emotes.py` animates the game's own cosmetics art, so they cost no PixelLab generations. `art/emotes/<name>.png` is a strip of 48 px frames, 90 ms each, drawn 1:1.
- **To add one:** a function in that script, its name at the end of `Phrases.EMOTES`, and the art run again. The panel widens by a column for every two.
- The bot uses shock when it hits you, and cry or rage when it's hit. It never laughs at you.
- **Not built:** sounds, and emotes to earn or buy with a set to pick from.

### Guild chat (built 2026-12-23)

Decided by the user 2026-12-23: guild members can chat freely, report messages and block each other. In matches, opponents still only have phrases and emotes.
- **Members only.** Typed messages go to your own guild. There is no chat with strangers and no private messages. The Guild tab shows the last 50, newest at the top under the box, because the phone's keyboard covers the lower half.
- **Filter** (`chatAllowed`): the same word lists as names, looked for word by word, because sentences run into each other. No links, email addresses or phone numbers. Latin letters only: the filter can't read others. "Suicide" is allowed, so someone in trouble can tell their friends. A refused message isn't sent, and the player is told why.
- **No spam:** 200 characters, 2 seconds between messages, 12 a minute, enforced by the server.
- **Report** (the "..." beside a message): the report keeps its own copy with up to 5 messages before and 3 after, so deleting the message doesn't help. The others' lines are shown without names. 3 reporters hide the message from everyone but its writer.
- **Penalties** on the review page: delete, warn, no chat for 7 days, no chat for good; the usual next step is outlined. Also `backend.py suspend "Name" 7 chat`. They stop writing only; reading and playing go on.
- **Block:** hides everything that player writes, for you only, also in later guilds. It drops their phrases in matches (the ticket says whose) and their challenges. They aren't told. Settings > Blocked players undoes it.
- **Leaders and officers** can delete messages and mute a member for a day.
- **Hide it:** Settings > Guild chat, on that phone.
- Kept 30 days, and gone with the account. A reported message is kept until we've decided.
- **Not Nakama's chat**, which stays blocked: messages are our own records, so the filter, limits and reports can't be bypassed. The phone asks every 2.5 s while the tab is open.

## Guilds (built 2026-12-23)

User decisions 2026-12-23: the leader chooses open or ask-first; 30 members; weekly goal, friendly matches and banner in the first version; the tag shows in matches.

- **One guild per player.** The Guild tab lists guilds with room first, searches by name or tag, and makes new ones. Only with an account.
- **Name** 3 to 20 letters, **tag** 2 to 4 letters or digits. One owner each, the same filter as players' names, plus short codes a tag could spell. Players who may not choose their own name can't name a guild. The leader can change both.
- **Roles:** leader (everything), officer (lets people in, mutes, removes, deletes messages; not other officers), member. If the leader leaves or deletes their account, the officer who joined first takes over, or else the member who did. The last one out closes the guild.
- **Banner:** one of 12 symbols, 5 patterns and 12 colours twice, drawn in code (`GuildBanner`), saved as four numbers. The first sword and lance were redrawn (user: they looked like an upside-down cross and something rude): check new symbols large and small before shipping them.
- **Weekly goal:** everyone's online wins since Monday 00:00 UTC (or since they joined), counted from the match history, so there's no counter to go wrong. Steps: 10, 25, 50, 100, 200, 350, 500, then every 500. It depends on wins only, so a new member never moves it away. Someone who leaves leaves their wins behind. **No reward yet:** Crowns don't exist. Before there is one, wins between members of one guild need a rule, or two friends can farm it.
- **Friendly matches:** Challenge beside a member; they get Play / Not now on the menu within a few seconds. Two minutes to answer. Both get a ticket for the same `room`, and the match server pairs only those two. Saved in the history as friendly, counted nowhere. Rematches stay friendly.
- **Tag** in the match intro and results: "[OWL] Redderick".
- **Reports:** the name in the list, or an opponent's tag after a match. 3 reporters hide both from everyone but the leader. On the review page: fine, take away, or take away and warn the leader. The guild then gets a name from our words and no tag until the leader picks new ones; the old ones are blocked for good.
- **Mail** for: accepted, not accepted, removed, new leader, and everything about a reported name.
- **"online"** in the member list means the game is open on the menu. It's kept in memory only.
- **On the server** a guild is one record with all members, always saved with its version, so people joining or leaving at the same moment can't undo each other (tested: 8 at once for 4 places).
- **Against guilds made in bulk** (user 2026-12-24: "make it so we can't have spam guilds made by one person (or a bot)"):
  - To make one you need 5 finished online matches; friendly and abandoned ones don't count. Joining needs none.
  - One new guild a week per player, even if you leave or close the last one. The phone says why, and how long is left.
  - A guild with one member for 14 days closes by itself, with a Mail, and its name is free again (the daily clean-up).
  - A guild whose members haven't finished a match for 14 days leaves the list; searching for its name still finds it. One match brings it back.
  - **Still open:** someone patient with many accounts can play the matches. A limit per network address needs the real server (on the PC every phone has the same address), and has to allow for schools and phone networks sharing one. A price in Crowns can come with the shop.
- **Finding one** (user 2026-12-24): search by name or tag, plus filters for type (Casual, Competitive, Social, New players), language, and "Join right away". The leader sets type and language. Order: room first, then played this week, then biggest. At most 30 results; no pages yet.
- **Not built:** guild ladder (with ranked), invites by link or code, replacing a leader who stays away, rewards and bought banner parts.

### Guild levels (built 2026-12-24)

- Experience only grows: 10 per online win by a member (not over their own guild, at most 1,000 a week), and from Tourneys. Level n needs 100 x n x (n-1) in all; the top is 20.
- Levels bring looks only, never anything that helps in a match: banner symbols from the game's art (Axe 2, Chakram 4, Great Helm 6, Warhorse 7, Dragon 10, Griffin 12, Void Worm 15), patterns (Slant 5, Chevron 8), a silver (5) and gold (10) pole, and at 3 the **banner emote**, which waves the guild's banner in a match.
- The server checks every unlock: `BANNER_LEVELS` in `fwso.js`; the phone's copy is `GuildBanner.LOCKS` and `GuildPages.LEVELS`.

### Grand Tourney (built 2026-12-24)

User 2026-12-24: "something that's played like clash royal, where you play multiple games like a mini tournament and get points for your guild against 4 or 5 other guilds", and "something to incentivize being in a guild".

- **Week (UTC):** an officer or the leader signs up Monday to Wednesday; play is Thursday to Sunday. Tickets stop 3 minutes before the end.
- **Groups** of up to 5 (never 1 or 2 if 6 or more signed up), sorted by the last Tourney's points, then size. Made by whoever looks first on Thursday. With 1 or 2 guilds in all, they race alone or as two. Whoever joins a guild after that plays from the next Tourney on.
- **Runs:** 2 a day each. A run is 3 matches, one with each weapon, any order; the ability is the one chosen on Home. An unfinished run can be finished the next day and counts for the day it began.
- **Points:** win 100, draw 70, loss 40, leaving 0; winning all three adds 100. Only a guild's 10 best runs a day count, so 5 active members are enough. Someone who leaves the guild leaves their points; a deleted account takes them along.
- **Opponents:** the match server pairs a rival from the same group first, after 10 s anyone from another guild, never the same guild. After 30 s a **bot** for half the points.
- **Bots** run on the match server (`ServerMatch.bot`, `BotInputSource` at Medium): the server makes the bot's inputs as its own sim gets there, so to the phone it's an ordinary opponent and the server stays the referee. They always wear the tag [BOT], which no guild can have. Bot matches are kept, but count in nobody's totals or weekly wins. If the player leaves a bot match, it ends at once.
- **No rematch** in the Tourney.
- **Result:** Monday. Experience = points / 10, plus 500 / 300 / 200 / 100 / 100 by place; the winner gets a trophy, shown in the Guild tab. Everyone who played gets a Mail. A guild that raced alone gets no place or trophy.
- **The race screen** asks again every 4 s, so banners move while you watch.
- **Trying it:** `python tools/backend.py tourney sign`, `play`, `day`, `end` move its clock; `real` goes back and forgets the pretend weeks.
- **Records:** `tourney` (a guild's entry, a week's groups), `tourney_run` (a player's runs), 60 days.
- **Known limits:** two friends in different guilds could arrange wins; watch for it before Crowns are a prize. A result that reaches the account server after Sunday midnight is lost. Bots are always Medium.
- **Not built:** the weekly chest in Crowns (Crowns don't exist yet), a frame for the winners, sound.

## The Event (built 2026-12-24)

One queue whose rules change every 2 days (UTC), so a small number of players isn't split over many queues. In order:

| Event | Rules changed (`RULES` in `shared/events.gd`) | Bots, Medium: average length, decided by |
|---|---|---|
| One Hit | 1 life | 5 s (Hard: 11 s), hits |
| Lava Rush | Ground goes after 5 s instead of 30, sudden death at 25 s; the hand is a bit easier to escape | 14 s, more than half by falling |
| Moon Joust | Gravity 16 instead of 38, weaker flaps, slower rise and fall | 22 s, hits |
| Lucky Dip | Both riders get the same random weapon and ability | like the normal game (24 s) |

- **No sim change:** an event only changes tunables, which are already part of each match's config, recording and replay. Both sides get their config from the server.
- **Calendar:** the same in `shared/events.gd` and `backend/fwso.js`; a test compares them. The account server decides: the ticket carries the event, and the regular Mail check tells the phone which is on. Without accounts the match server uses its own clock.
- **Queue:** in order of joining, with someone in the same event. After 30 s a [BOT] on the server, as in the Tourney. No rematch against a bot.
- **Counting:** matches against people count in the totals, the guild's weekly goal and guild experience, but not under a weapon, because their rules differ. Bot matches count nowhere.
- **Home:** EVENT in the mode picker names the one that's on. "All events and practice" shows what comes next, and plays any of the four against a bot, also offline. The event's name and rule show in the match intro, and its name beside the clock.
- **Bots** look further ahead when gravity is low; at normal gravity they play exactly as before.
- **Trying it:** `python tools/backend.py event moon` (or `onehit`, `lava`, `lucky`; `real` goes back to the calendar), `--event=ID` on a match server without accounts, `tools/net_test.ps1 -Event moon`. Balance: `tools/event_league.gd`.
- **Known limits:** One Hit can be over in 2 seconds, after a 5-second intro. In Moon Joust, Hard bots still hit the ceiling about twice a match.

## Dev shortcuts

```
godot --path . -- --autostart=bot|local2p|botbot [--overlay] [--short]
```

`--short` compresses the timeline: sinking at 10 s, sudden death at 25 s, hard cap at 40 s.

Other dev flags:

- `-- --account=URL --accountkey=KEY` turns accounts on, and `--matchserver=HOST[:PORT]` makes Play Online use that server for this run (`python tools/backend.py play` passes all three). With `--kit`, `--p1` or `--arena` the setup isn't synced.
- `-- --cosmetics` opens the cosmetics screen directly.
- `-- --autotest` runs the determinism suite and quits.
- `-- --server [--port=7777] [--short] [--no-beacon] [--accounts=FILE]` runs the match server (use with `--headless`).
- `-- --nointro` skips the "VS" intro.
- `-- --profile` opens the Profile screen. `--name=X` (with `--online`) plays under name X for that run only.
- `-- --online=auto|HOST[:PORT] [--bot] [--netsim=lat,jit,loss] [--delay=N] [--overlay]` joins a server straight away. With `--bot` a bot plays your side, and the client prints a `NETRESULT` line and quits when the match is settled.
- `-- --p1=slot:id,slot:id --p2=...` overrides the loadouts for that run only (never saved); `--arena=background:storm_sea,platform:timber` does the same for the arena, e.g. `--p1=mount:baby_dragon,wings:bat,death:black_hole,dash:sonic`. Used to record premium items.
- `-- --tutorial [--tutorialstep=N] [--tutorialbot]` runs the tutorial (see Tutorial).
- `-- --online=... --bot --rematches=N` asks for N rematches before quitting (`tools/net_test.ps1 -Rematches N`). `net_test.ps1 -KillAfterSec S` kills client 2 mid-match.
- `-- --kit=W,A` plays weapon W (0 lance, 1 axe, 3 chakram; 2 is the shelved sword) and ability A (0 blink, 1 shrink, 2 shield) for that run (not saved); `--kit2=W,A` sets the bot's / P2's (in bot vs bot, `--kit` is P1's). `tools/net_test.ps1 -Kit1 "1,2" -Kit2 "3,0"` (the defaults) gives the two online clients different kits.
- `godot --headless --path . -s tools/audit_hits.gd -- <file.cjr> ...` explains every blow in replays (hit, temporary shield, parry, block): axe arc or body contact, which rule decided it, both riders' positions, facing and dash, and whether the winner faced the victim. Phone replays: `adb exec-out run-as com.compjoust.prototype cat files/replays/<name>.cjr > <name>.cjr`.
- `godot --headless --path . -s tools/kit_league.gd -- [N] [key=value ...]` plays every pair of kits, Hard vs Hard, and prints win rates per weapon and ability. `python tools/league.py [N] [key=value ...]` runs 4 of them at once and adds them up (288 matches per N in about 25 s or less).
- `python tools/art/make_arsenal.py` redraws the axe, sword, chakram and the icons (`art/arsenal/`; pixel art drawn in code, no generation credits).
- `-- --fxlog` prints a line per hit and dash (tick, player, lives, position), and the match-end tick (the victory sequence starts the frame after). Use it to find frames when checking effects with `--write-movie`.

## Open tuning questions

- Every starting value above, especially the lava/hand penalty and the overtime tiebreak.
- Whether a dash can be chained with a flap mid-air. The current answer is yes: a flap cancels the dash.
- Whether rising lava makes hard-cap draws rare.
- Whether invulnerability should block dealing hits, and whether it should protect from lava and the hand.
- Idle riders on the centre ledge survive until sudden death (seen in the `idle` golden). Is that OK?
- Whether the lance should be part of the hitbox.
- Online: the input delay default (2) and the prediction window (12) need phone-to-phone playtesting over Wi-Fi and mobile data.
