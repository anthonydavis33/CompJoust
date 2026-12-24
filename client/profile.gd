class_name Profile
extends RefCounted
## The local player's profile: display name (shown on the VS intro, the win banner and to
## online opponents). Cosmetics live in Cosmetics (loadout P1 = you). A typed name is saved in
## user://profile.cfg; with an account (AccountClient) the account server keeps it, after checking it.

const PATH := "user://profile.cfg"
const MAX_LEN := 14  ## typed names
const MIN_LEN := 3  ## with an account (backend/fwso.js)
const MAX_SHOWN := 22  ## names we give when we remove one ("Fearless Phoenix 4821")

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


## The account's name for this run. The account keeps it, so it isn't saved here.
static func use_account_name(n: String) -> void:
	_loaded = true
	player_name = n


## (Not "set_name": Profile is a script Resource, and Profile.set_name() calls Resource.set_name.)
static func save_player_name(n: String) -> void:
	ensure_loaded()
	player_name = sanitize(n)
	var cf := ConfigFile.new()
	cf.set_value("profile", "name", player_name)
	cf.save(PATH)


## A name typed on this phone before it had an account, as a first suggestion.
static func old_name() -> String:
	var cf := ConfigFile.new()
	return account_form(str(cf.get_value("profile", "name", ""))) if cf.load(PATH) == OK else ""


## What the account server takes: plain letters and digits, with single spaces - _ . between them.
## (It also checks the words, which only the server can.)
static func account_form(n: String) -> String:
	var out := ""
	for c in n.strip_edges().left(MAX_LEN):
		var plain := (c >= "a" and c <= "z") or (c >= "A" and c <= "Z") or (c >= "0" and c <= "9")
		if plain or (c in " -_." and out != "" and not out[-1] in " -_."):
			out += c
	return out.rstrip(" -_.")


## Letters (any language), digits, space, - _ . ; collapsed spaces; at most `most`.
## The server runs the same filter on names it relays. (No profanity filter yet:
## needed before public release - see DESIGN.md.)
static func sanitize(n: String, most := MAX_LEN) -> String:
	var out := ""
	for i in n.length():
		var c := n[i]
		var code := n.unicode_at(i)
		var ok := c == " " or c == "-" or c == "_" or c == "." \
			or (code >= 48 and code <= 57) or c.to_upper() != c.to_lower()
		if ok and not (c == " " and (out == "" or out.ends_with(" "))):
			out += c
		if out.length() >= most:
			break
	return out.strip_edges()
