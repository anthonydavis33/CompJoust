class_name SimTunables
extends Resource
## Every gameplay tunable, as integers. Units: subpixels (256 = 1 px) and ticks
## (60 = 1 s) unless the name says otherwise.
##
## SIM_KEYS are part of the match config: they are stored in every replay and must
## match on both peers and the server. CLIENT_KEYS only affect local input handling.
## Edit live in the debug menu (F2 / DBG button). Starting values: see DESIGN.md.

# --- Rider body ---
@export var rider_w: int = 8192  ## 32 px hitbox width (same for every rider and skin)
@export var rider_h: int = 8192  ## 32 px hitbox height
@export var lance_tip_offset_y: int = -2176  ## lance tip height relative to rider centre (-8.5 px: waist height of the seated rider)

# --- Flight ---
@export var gravity: int = 38  ## 0.15 px/tick^2
@export var flap_impulse_y: int = 512  ## added upward per flap (2.0 px/tick)
@export var flap_push_x: int = 128  ## added in facing dir per flap (0.5 px/tick)
@export var reverse_brake_x: int = 192  ## speed removed by a flap against current motion
@export var max_speed_x: int = 1024  ## 4.0 px/tick
@export var max_rise: int = 1536  ## 6.0 px/tick
@export var max_fall: int = 1280  ## 5.0 px/tick
@export var air_drag_div: int = 128  ## lose vx/div per tick in air (0 = off)
@export var ground_friction_div: int = 16  ## lose vx/div per tick on ground (0 = off)
@export var ceiling_restitution_pct: int = 80  ## % of upward speed reflected down
## 1 = touching the ceiling dazes the rider until they land on a platform or the ground:
## their inputs are ignored (they fall) and they lose every clash with an undazed rider,
## whatever the heights. Makes the ceiling a risk instead of free height; falling through a
## gap once the lava has risen is fatal. 0 = off.
@export var ceiling_daze: int = 1

# --- Dash ---
@export var dash_speed: int = 1536  ## 6.0 px/tick
@export var dash_ticks: int = 10  ## 10 x 6 px = 60 px
@export var dash_cooldown: int = 90  ## counted from dash start
@export var flap_cancels_dash: int = 1  ## 1 = a flap during a dash ends it (dash cancel)

# --- Directional dash (sim v8) ---
## 1 = swiping up or down dashes at 45 degrees (up/down-forward on a pure vertical swipe).
## The dash covers the same distance; each axis gets dash_speed * 181 / 256.
@export var dash_vertical: int = 1

# --- Weapons (sim v8). The lance uses the Dash values above. ---
## Axe: a short lunge whose swing sweeps a half-circle in front of you (tilted with the dash).
## Anyone in it is hit whatever the heights. One hit per swing; long cooldown.
@export var axe_dash_ticks: int = 5  ## 30 px lunge
@export var axe_cooldown: int = 180
@export var axe_swing_ticks: int = 14  ## the swing's length; its arc is live after the wind-up
@export var axe_windup: int = 7  ## ticks the axe is raised before the arc goes live (a tell)
@export var axe_reach: int = 7680  ## 30 px from your centre to the nearest point of their hitbox
@export var axe_arc_cos: int = 128  ## the swing's wedge: cos(half-angle) x 256; 128 = +-60 degrees
## Sword: a shorter dash that recharges fast. Its first sword_parry_ticks parry: a hit that
## would land on you from the front is turned back, and the attacker is staggered.
@export var sword_dash_ticks: int = 7  ## 42 px
@export var sword_cooldown: int = 110
@export var sword_parry_ticks: int = 10
## Chakram (sim v13): thrown in the swipe's direction after a wind-up, then it comes back.
## The rider doesn't dash. One hit per throw, on either leg; an attack knocks it away.
@export var chakram_windup: int = 8  ## ticks it's raised before it leaves (a tell; a hit cancels it)
@export var chakram_out_ticks: int = 16  ## then this long outward: 96 px at chakram_speed
@export var chakram_speed: int = 1536  ## 6 px / tick
@export var chakram_return_speed: int = 1408  ## 5.5 px / tick, homing on its thrower
@export var chakram_size: int = 3584  ## 14 px box
@export var chakram_cooldown: int = 90  ## from the throw; it must also be back in hand
@export var chakram_max_ticks: int = 180  ## then it is back in hand whatever happened
@export var parry_stun: int = 50  ## stagger: no dash or ability, loses every clash
@export var parry_knockback_x: int = 1024

# --- Abilities (sim v8): one per kit, on the ability button ---
@export var abilities_on: int = 1
@export var blink_dist: int = 15360  ## 60 px, the lance dash's distance, the way you face
@export var blink_cd: int = 300
@export var shrink_ticks: int = 240
@export var shrink_pct: int = 60  ## hitbox (and lance height offset) at 60 %
@export var shrink_cd: int = 600  ## counted from activation
@export var shield_ticks: int = 90  ## blocks the first hit in this window, from any side
@export var shield_cd: int = 720

# --- Pickups (sim v8): appear on the field, work the moment you touch them ---
@export var items_on: int = 1
@export var item_first: int = 480  ## first pickup at 8 s
@export var item_gap: int = 420  ## next one 7 s after the last was taken or faded
@export var item_life: int = 600  ## fades after 10 s
@export var item_size: int = 5120  ## 20 px pickup box
@export var speed_ticks: int = 360  ## speed boost: 6 s
@export var speed_pct: int = 150  ## top speed and flap push
@export var ward_ticks: int = 900  ## temporary shield: absorbs one hit, fades after 15 s

# --- The players' kits (sim v8): weapon + 4 * ability, set per match ---
@export var kit_p1: int = 0
@export var kit_p2: int = 0

# --- Joust ---
@export var equal_height_threshold: int = 1024  ## 4 px between lance tips = bounce, no damage
## 1 = winning a clash on height needs the higher rider to face the other (weapon pointed at
## them); facing away it's a bounce. Within facing_slack of straight above, either way counts.
@export var height_needs_facing: int = 1
## 1 = the axe and sword only win a clash while swinging (dashing, or the swing / parry
## still running); otherwise a win on height or from behind is a bounce. The lance always
## hits. (sim v10, user 2026-12-12)
@export var swing_to_hit: int = 1
## 1 = a lance dashing at an axe / sword counts as a swing: swing meets dash is a clang (sim v11)
@export var lance_dash_clashes: int = 1
## 1 = when two attacks meet, an up or down one beats a level one; up vs down clangs (sim v12)
@export var vertical_beats_level: int = 1
@export var facing_slack: int = 1536  ## 6 px
@export var back_hits: int = 1  ## 1 = riding lance-level into an opponent's back always hits, whatever the heights
@export var hit_invuln: int = 60
@export var hit_dash_lock: int = 45  ## after being hit, no dash for this many ticks (uses the dash cooldown)
@export var hit_knockback_x: int = 768
@export var hit_knockback_y: int = 512
@export var hit_winner_recoil_x: int = 256
@export var bounce_base_x: int = 384  ## base horizontal separation speed on a tie
@export var bounce_offset_y: int = 384  ## max vertical split from contact offset on a tie
@export var lives: int = 3  ## armor, helmet, round

# --- Match timeline ---
@export var normal_ticks: int = 1800  ## 30 s (60 s before 2026-12-12: matches were over in ~15 s)
@export var sink_ticks: int = 180  ## 3 s
@export var sink_depth: int = 6144  ## ground sinks 24 px (ends below the lava surface)
@export var hand_zone: int = 10240  ## 40 px above lava
@export var hand_delay: int = 30  ## 0.5 s in zone before the grab
## The grab (Joust-style): the hand holds the rider and pulls them down. While held, flaps
## are grab_flap_pct % strength, the pull adds grab_pull to gravity, horizontal speed bleeds
## off, dashes are ignored and every clash is lost. The hand catches the rider (their fall
## stops); climbing grab_escape above that point breaks free (then no new grab for
## grab_regrab_ticks). Dragged into the hazard: the match is lost.
@export var grab_flap_pct: int = 50
@export var grab_pull: int = 4
@export var grab_escape: int = 10240  ## 40 px above where the hand caught you
@export var grab_regrab_ticks: int = 60
@export var grab_hold_vx_div: int = 4  ## lose vx/div per tick while held
@export var respawn_invuln: int = 90  ## 1.5 s after lava/hand respawn
@export var invuln_protects_env: int = 0  ## 1 = invulnerable riders are safe from lava/hand
@export var sudden_death_tick: int = 5400  ## 90 s
@export var lava_rise_interval: int = 6  ## ticks per lava step
@export var lava_rise_step: int = 256  ## 1 px
@export var lava_min_y: int = 15360  ## lava never rises above y = 60 px
@export var hard_cap_tick: int = 7200  ## 120 s

# --- Client-only (not hashed, not in replays) ---
@export var swipe_min_px: int = 40  ## logical px of horizontal travel for a dash swipe
@export var swipe_max_ms: int = 120  ## window after touch-down to complete the swipe

const SIM_KEYS := [
	"rider_w", "rider_h", "lance_tip_offset_y",
	"gravity", "flap_impulse_y", "flap_push_x", "reverse_brake_x", "max_speed_x",
	"max_rise", "max_fall", "air_drag_div", "ground_friction_div", "ceiling_restitution_pct",
	"ceiling_daze",
	"dash_speed", "dash_ticks", "dash_cooldown", "flap_cancels_dash",
	"equal_height_threshold", "back_hits", "hit_invuln", "hit_dash_lock", "hit_knockback_x", "hit_knockback_y",
	"hit_winner_recoil_x", "bounce_base_x", "bounce_offset_y", "lives",
	"normal_ticks", "sink_ticks", "sink_depth", "hand_zone", "hand_delay", "grab_flap_pct", "grab_pull", "grab_escape", "grab_regrab_ticks", "grab_hold_vx_div", "respawn_invuln",
	"invuln_protects_env", "sudden_death_tick", "lava_rise_interval", "lava_rise_step",
	"lava_min_y", "hard_cap_tick",
	"dash_vertical", "axe_dash_ticks", "axe_cooldown", "axe_swing_ticks", "axe_windup", "axe_reach", "axe_arc_cos", "height_needs_facing", "facing_slack", "swing_to_hit", "lance_dash_clashes", "vertical_beats_level",
	"sword_dash_ticks", "sword_cooldown", "sword_parry_ticks", "chakram_windup", "chakram_out_ticks", "chakram_speed", "chakram_return_speed", "chakram_size", "chakram_cooldown", "chakram_max_ticks", "parry_stun", "parry_knockback_x",
	"abilities_on", "blink_dist", "blink_cd", "shrink_ticks", "shrink_pct", "shrink_cd", "shield_ticks", "shield_cd",
	"items_on", "item_first", "item_gap", "item_life", "item_size", "speed_ticks", "speed_pct", "ward_ticks",
	"kit_p1", "kit_p2",
]
const CLIENT_KEYS := ["swipe_min_px", "swipe_max_ms"]

## Debug-menu ranges: key -> [min, max].
const RANGES := {
	"rider_w": [512, 16384], "rider_h": [512, 16384], "lance_tip_offset_y": [-4096, 4096],
	"gravity": [0, 256], "flap_impulse_y": [0, 2048], "flap_push_x": [0, 1024],
	"reverse_brake_x": [0, 1024], "max_speed_x": [64, 4096], "max_rise": [64, 4096],
	"max_fall": [64, 4096], "air_drag_div": [0, 4096], "ground_friction_div": [0, 256],
	"ceiling_restitution_pct": [0, 150], "ceiling_daze": [0, 1], "dash_speed": [0, 4096], "dash_ticks": [0, 60],
	"dash_cooldown": [0, 600], "flap_cancels_dash": [0, 1], "equal_height_threshold": [0, 8192], "back_hits": [0, 1],
	"hit_invuln": [0, 300], "hit_dash_lock": [0, 600], "hit_knockback_x": [0, 4096], "hit_knockback_y": [0, 4096],
	"hit_winner_recoil_x": [0, 4096], "bounce_base_x": [0, 4096], "bounce_offset_y": [0, 4096],
	"lives": [1, 9], "normal_ticks": [60, 36000], "sink_ticks": [1, 1200],
	"sink_depth": [0, 32768], "hand_zone": [0, 40960], "hand_delay": [1, 600], "grab_flap_pct": [0, 100], "grab_pull": [0, 256],
	"grab_escape": [0, 40960], "grab_regrab_ticks": [0, 600], "grab_hold_vx_div": [1, 64],
	"respawn_invuln": [0, 600], "invuln_protects_env": [0, 1], "sudden_death_tick": [60, 36000],
	"lava_rise_interval": [1, 600], "lava_rise_step": [0, 4096], "lava_min_y": [0, 92160],
	"hard_cap_tick": [60, 54000],
	"dash_vertical": [0, 1], "axe_dash_ticks": [0, 30], "axe_cooldown": [0, 600], "axe_swing_ticks": [0, 60], "axe_windup": [0, 30], "axe_arc_cos": [0, 256], "height_needs_facing": [0, 1], "swing_to_hit": [0, 1], "lance_dash_clashes": [0, 1], "vertical_beats_level": [0, 1], "facing_slack": [0, 8192],
	"axe_reach": [0, 20480], "sword_dash_ticks": [0, 30], "sword_cooldown": [0, 600], "sword_parry_ticks": [0, 60], "chakram_windup": [0, 60], "chakram_out_ticks": [1, 60], "chakram_speed": [256, 4096], "chakram_return_speed": [256, 4096], "chakram_size": [256, 10240], "chakram_cooldown": [0, 600], "chakram_max_ticks": [30, 600],
	"parry_stun": [0, 300], "parry_knockback_x": [0, 4096], "abilities_on": [0, 1], "blink_dist": [0, 40960],
	"blink_cd": [0, 1800], "shrink_ticks": [0, 1200], "shrink_pct": [30, 100], "shrink_cd": [0, 1800],
	"shield_ticks": [0, 600], "shield_cd": [0, 1800], "items_on": [0, 1], "item_first": [0, 3600],
	"item_gap": [0, 3600], "item_life": [1, 3600], "item_size": [512, 20480], "speed_ticks": [0, 1800],
	"speed_pct": [100, 300], "ward_ticks": [0, 3600], "kit_p1": [0, 10], "kit_p2": [0, 10], "swipe_min_px": [4, 320], "swipe_max_ms": [16, 1000],
}


func to_array() -> PackedInt64Array:
	var a := PackedInt64Array()
	for k: String in SIM_KEYS:
		a.append(int(get(k)))
	return a


func checksum() -> int:
	return SimHash.hash_array(to_array())


func to_sim_dict() -> Dictionary:
	var d := {}
	for k: String in SIM_KEYS:
		d[k] = int(get(k))
	return d


## Keys not in SIM_KEYS/CLIENT_KEYS are ignored; missing keys keep their current value.
func apply_dict(d: Dictionary) -> void:
	for k in d:
		var key := str(k)
		if key in SIM_KEYS or key in CLIENT_KEYS:
			set(key, int(d[k]))


func copy() -> SimTunables:
	var t := SimTunables.new()
	for k: String in SIM_KEYS + CLIENT_KEYS:
		t.set(k, get(k))
	return t


func reset_defaults() -> void:
	var fresh := SimTunables.new()
	for k: String in SIM_KEYS + CLIENT_KEYS:
		set(k, fresh.get(k))
