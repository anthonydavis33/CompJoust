class_name Kit
extends RefCounted
## The local player's kit: weapon (lance, axe, chakram) and ability (blink, shrink, shield).
## Unlike cosmetics, a kit changes the rules, so it is part of each match's config
## (SimTunables.kit_p1 / kit_p2, stored in replays and sent by the server). Saved in
## user://kit.cfg. Dev flags: --kit=W,A for you, --kit2=W,A for P2 / the bot.

const PATH := "user://kit.cfg"
## [title, description: at most 2 lines of about 24 letters on Home] per weapon / ability (index = SimStep.WEAPON_* / ABILITY_*).
const WEAPONS := [
	["LANCE", "Long dash. Lance vs lance: the higher one wins."],
	["AXE", "Hits ONLY while you swing (swipe). Slow to recharge."],
	["SWORD", "Hits ONLY while you swing (swipe). Short dash; parries axe swings from the front."],  # not offered
	["CHAKRAM", "Swipe to THROW it. Unarmed until it's back."],
]
const ABILITIES := [
	["BLINK", "Teleport a dash-length ahead."],
	["SHRINK", "Smaller hitbox for 4 s."],
	["SHIELD", "Blocks one hit for 1.5 s. Long cooldown."],
]

static var weapon := SimStep.WEAPON_LANCE
static var ability := SimStep.ABILITY_BLINK
static var _loaded := false


static func ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	var cf := ConfigFile.new()
	if cf.load(PATH) == OK:
		weapon = SimStep.kit_weapon(SimStep.offered_kit(clampi(int(cf.get_value("kit", "weapon", weapon)), 0, 3)))  # a saved sword is now the chakram
		ability = clampi(int(cf.get_value("kit", "ability", ability)), 0, 2)
	var v := _flag("--kit=")
	if v >= 0:
		weapon = SimStep.kit_weapon(v)
		ability = SimStep.kit_ability(v)


## Your kit as the sim's int.
static func mine() -> int:
	ensure_loaded()
	return SimStep.kit(weapon, ability)


static func save(w: int, a: int) -> void:
	ensure_loaded()
	weapon = clampi(w, 0, 3)
	ability = clampi(a, 0, 2)
	var cf := ConfigFile.new()
	cf.set_value("kit", "weapon", weapon)
	cf.set_value("kit", "ability", ability)
	cf.save(PATH)


## A random kit for a bot (or --kit2=W,A).
static func for_bot() -> int:
	var v := _flag("--kit2=")
	if v >= 0:
		return v
	return random_kit()


static func random_kit() -> int:
	return SimStep.kit(SimStep.WEAPONS_OFFERED[randi() % SimStep.WEAPONS_OFFERED.size()], randi() % 3)


## --kit=W,A (weapon, ability indices) -> kit int, or -1.
static func _flag(prefix: String) -> int:
	for a in OS.get_cmdline_user_args():
		if a.begins_with(prefix):
			var p := a.substr(prefix.length()).split(",")
			return SimStep.kit(int(p[0]), int(p[1]) if p.size() > 1 else 0)
	return -1
