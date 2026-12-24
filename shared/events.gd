class_name Events
extends RefCounted
## The Event: one queue whose rules change every DAYS days (UTC). An event only changes tunables
## (the match config, stored in replays and sent by the server), so the sim needs no code for it.
## The account server keeps the same calendar (EVENTS in backend/fwso.js); tools/backend_test.py compares them.

const DAYS := 2
const ORDER := ["onehit", "lava", "moon", "lucky"]
## id -> [title, short rule (one line on Home and in the intro), a longer line for the Event page]
const TEXT := {
	"onehit": ["ONE HIT", "One hit and it's over", "One life each. No second chances."],
	"lava": ["LAVA RUSH", "The ground sinks almost at once", "The ground goes after 5 seconds, and the lava rises early."],
	"moon": ["MOON JOUST", "Low gravity", "You float up easily and come down slowly."],
	"lucky": ["LUCKY DIP", "Random weapon and ability", "You both get the same random weapon and ability."],
}
const RULES := {
	"onehit": {"lives": 1},
	"lava": {"normal_ticks": 300, "sink_ticks": 150, "sudden_death_tick": 1500, "lava_rise_interval": 8, "hard_cap_tick": 3600, "item_first": 300,
		"grab_flap_pct": 70, "grab_escape": 6144},
	"moon": {"gravity": 16, "flap_impulse_y": 280, "max_rise": 720, "max_fall": 640, "air_drag_div": 192},
	"lucky": {},
}


static func valid(id: Variant) -> bool:
	return id is String and id in ORDER


## The event on at this time (unix seconds).
static func at(unix: int) -> String:
	return ORDER[posmod(unix / (86400 * DAYS), ORDER.size())]


## What the account server last said is on: [id, Time.get_ticks_msec() when it changes]. It wins over this phone's clock.
static var told: Array = []


## [the event on now, seconds until it changes]
static func now() -> Array:
	if not told.is_empty() and told[1] > Time.get_ticks_msec():
		return [told[0], (told[1] - Time.get_ticks_msec()) / 1000]
	var unix := int(Time.get_unix_time_from_system())
	return [at(unix), left(unix)]


static func title(id: String) -> String:
	return TEXT[id][0]


static func next(id: String) -> String:
	return ORDER[(ORDER.find(id) + 1) % ORDER.size()]


## Seconds until the event changes.
static func left(unix: int) -> int:
	return 86400 * DAYS - posmod(unix, 86400 * DAYS)


## Puts an event's rules into a match config. `kit_seed` picks Lucky Dip's weapon and ability (the same for both).
static func apply(t: SimTunables, id: String, kit_seed: int) -> void:
	t.apply_dict(RULES.get(id, {}))
	if id == "lucky":
		var k := posmod(kit_seed, SimStep.WEAPONS_OFFERED.size() * 3)
		t.kit_p1 = SimStep.kit(SimStep.WEAPONS_OFFERED[k % 3], k / 3)
		t.kit_p2 = t.kit_p1
