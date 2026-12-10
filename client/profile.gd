class_name Profile
extends RefCounted
## The local player's profile: display name (shown on the VS intro, the win banner and to
## online opponents). Cosmetics live in Cosmetics (loadout P1 = you). Saved in user://profile.cfg.
## Later this moves to an account on the backend (Nakama); keep it small.

const PATH := "user://profile.cfg"
const MAX_LEN := 14

static var player_name := ""
static var _loaded := false


static func ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	var cf := ConfigFile.new()
	if cf.load(PATH) == OK:
		player_name = sanitize(str(cf.get_value("profile", "name", "")))


static func has_name() -> bool:
	ensure_loaded()
	return player_name != ""


## (Not "set_name": Profile is a script Resource, and Profile.set_name() calls Resource.set_name.)
static func save_player_name(n: String) -> void:
	ensure_loaded()
	player_name = sanitize(n)
	var cf := ConfigFile.new()
	cf.set_value("profile", "name", player_name)
	cf.save(PATH)


## Letters (any language), digits, space, - _ . ; collapsed spaces; at most MAX_LEN.
## The server runs the same filter on names it relays. (No profanity filter yet:
## needed before public release - see DESIGN.md.)
static func sanitize(n: String) -> String:
	var out := ""
	for i in n.length():
		var c := n[i]
		var code := n.unicode_at(i)
		var ok := c == " " or c == "-" or c == "_" or c == "." \
			or (code >= 48 and code <= 57) or c.to_upper() != c.to_lower()
		if ok and not (c == " " and (out == "" or out.ends_with(" "))):
			out += c
		if out.length() >= MAX_LEN:
			break
	return out.strip_edges()
