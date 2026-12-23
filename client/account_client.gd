class_name AccountClient
extends Node
## The player's account on the account server (Nakama; rules in backend/fwso.js, DESIGN.md
## "Accounts"). There is no sign-up: the game makes up a random ID once, keeps it in
## user://account.cfg and signs in with it. Nothing about the person or the phone is sent.
##
## It saves the setup (P1 look, arena, weapon, ability) and brings it back on another phone
## after a recovery code. Everything works without it: with no server or no connection the
## game just uses the files on the phone and tries again later.
##
## The ID and the recovery code work like passwords: never print or show the ID.

signal setup_applied  ## the saved setup came from the server and replaced the one on this phone

const PATH := "user://account.cfg"
const TICK_SEC := 2.0
const RETRY_SEC := 30.0  ## after a failed try

var url := ""
var server_key := ""
## Asked before the setup on this phone is replaced (not in the middle of a match).
var can_apply := func() -> bool: return true
var state := "off"  ## off, offline, ready
var user_id := ""

var _device_id := ""
var _token := ""
var _synced := ""  ## hash of the setup both sides last agreed on; "" = never (the server's wins)
var _pulled := false  ## asked the server for its setup since launch
var _incoming := {}  ## a setup from the server waiting for can_apply
var _working := false
var _wait := 0.0


## The account server for this run: {} = none (accounts stay off). Dev flags only for now;
## the live address gets built in when the real server exists.
static func config() -> Dictionary:
	var d := {}
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--account="):
			d["url"] = a.substr("--account=".length())
		elif a.begins_with("--accountkey="):
			d["key"] = a.substr("--accountkey=".length())
	return d if d.has("url") and d.has("key") else {}


func _ready() -> void:
	_load()


func _process(delta: float) -> void:
	_wait -= delta
	if _wait > 0.0 or _working or url == "":
		return
	_wait = TICK_SEC
	if not await sync():
		_wait = RETRY_SEC


## One round of keeping the phone and the server the same. False = couldn't reach the server.
## A change made on this phone wins; otherwise the server's copy does.
func sync() -> bool:
	if _working:
		return true
	_working = true
	var ok := await _sync()
	_working = false
	state = "ready" if ok else "offline"
	return ok


func _sync() -> bool:
	if _token == "" and not await _sign_in():
		return false
	if _dev_setup():
		return true
	var mine := local_setup()
	if _synced != "" and _hash(mine) != _synced:  # changed on this phone
		_incoming = {}
		return await _push(mine)
	if not _pulled:
		var r := await _rpc("setup_get", {})
		if not r["ok"]:
			return false
		var s: Variant = r["data"].get("setup")
		if not (s is Dictionary):  # a new account
			return await _push(mine)
		_pulled = true
		_incoming = _clean(s)
	if not _incoming.is_empty() and can_apply.call():
		if _hash(local_setup()) == _hash(mine):  # not changed while we were asking
			if _hash(_incoming) != _hash(mine):
				_apply(_incoming)
				setup_applied.emit()
			_set_synced(_hash(_incoming))
		else:
			_pulled = false  # look again next round
		_incoming = {}
	return true


func _push(setup: Dictionary) -> bool:
	var r := await _rpc("setup_save", setup)
	if r["ok"]:
		_set_synced(_hash(setup))
		_pulled = true
	return r["ok"]


## A ticket to show the match server (net/account_gate.gd): works once, for a minute. Saves
## a changed look or weapon first, because the ticket carries what the server has. "" = offline.
func match_ticket() -> String:
	while _working:
		await get_tree().process_frame
	if not await sync():
		return ""
	var r := await _rpc("match_ticket", {})
	return str(r["data"].get("ticket", "")) if r["ok"] else ""


## {totals, recent} as recorded by the server, or {} when offline.
func stats() -> Dictionary:
	if _token == "" and not await _sign_in():
		return {}
	var r := await _rpc("stats_get", {})
	return r["data"] if r["ok"] else {}


## A new recovery code ("K7QM-4TXR-9HWP-3DNC"), or "" on failure. The previous code stops working.
func create_recovery_code() -> String:
	if _token == "" and not await _sign_in():
		return ""
	var r := await _rpc("recovery_create", {})
	return str(r["data"].get("code", "")) if r["ok"] else ""


## Switch this phone to the account behind `code`. Returns "ok", "wrong", "wait" (too many
## tries) or "offline". The account this phone had before is left behind.
func recover(code: String) -> String:
	while _working:
		await get_tree().process_frame
	_working = true
	var res := await _recover(code)
	_working = false
	_wait = 0.0
	return res


func _recover(code: String) -> String:
	if _token == "" and not await _sign_in():
		return "offline"
	var fresh := _new_id()
	var r := await _rpc("recovery_redeem", {"code": code, "new_id": fresh})
	if not r["ok"]:
		match int(r["code"]):
			404, 400: return "wrong"
			429: return "wait"
		return "offline"
	_device_id = fresh
	_token = ""
	user_id = ""
	_pulled = false
	_incoming = {}
	_synced = ""  # never agreed: the account's setup replaces this phone's
	_save()
	return "ok"


# ---------------------------------------------------------------- setup

## What this phone has saved. Read from the files, because a bot match changes the arena in memory.
static func local_setup() -> Dictionary:
	var look := {}
	var arena := {}
	var cf := ConfigFile.new()
	if cf.load(Cosmetics.LOADOUT_PATH) == OK:
		for slot in Cosmetics.RIDER_SLOTS:
			if str(cf.get_value("p1", slot, "")) != "":
				look[slot] = str(cf.get_value("p1", slot))
		for slot in Cosmetics.ARENA_SLOTS:
			if str(cf.get_value("arena", slot, "")) != "":
				arena[slot] = str(cf.get_value("arena", slot))
	var kit := ConfigFile.new()
	kit.load(Kit.PATH)
	return {"look": look, "arena": arena, "weapon": int(kit.get_value("kit", "weapon", SimStep.WEAPON_LANCE)),
		"ability": int(kit.get_value("kit", "ability", SimStep.ABILITY_BLINK))}


## The server's copy in the same form (JSON numbers arrive as floats).
static func _clean(s: Dictionary) -> Dictionary:
	var out := {"look": {}, "arena": {}, "weapon": int(s.get("weapon", 0)), "ability": int(s.get("ability", 0))}
	for part in ["look", "arena"]:
		var slots: Array = Cosmetics.RIDER_SLOTS if part == "look" else Cosmetics.ARENA_SLOTS
		var d: Variant = s.get(part)
		if d is Dictionary:
			for slot in slots:
				if d.get(slot) is String:
					out[part][slot] = d[slot]
	return out


static func _apply(s: Dictionary) -> void:
	Cosmetics.ensure_loaded()
	Cosmetics.loadouts[0] = s["look"].duplicate()
	Cosmetics.arena = s["arena"].duplicate()
	Cosmetics.save_loadouts()
	Kit.save(s["weapon"], s["ability"])


static func _hash(s: Dictionary) -> String:
	return JSON.stringify(s, "", true).sha256_text()


## A run with --kit / --p1 / --arena shows things the player never chose: keep them off the account.
static func _dev_setup() -> bool:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--kit=") or a.begins_with("--p1=") or a.begins_with("--arena="):
			return true
	return false


# ---------------------------------------------------------------- sign-in and requests

func _sign_in() -> bool:
	var auth := "Basic " + Marshalls.utf8_to_base64(server_key + ":")
	var r := await _post("/v2/account/authenticate/device?create=true", auth, JSON.stringify({"id": _device_id}))
	if not r["ok"] or str(r["data"].get("token", "")) == "":
		return false
	_token = str(r["data"]["token"])
	user_id = _user_of(_token)
	return true


func _rpc(id: String, args: Dictionary) -> Dictionary:
	var path := "/v2/rpc/%s?unwrap" % id
	var r := await _post(path, "Bearer " + _token, JSON.stringify(args))
	if r["code"] == 401:  # the session ran out: sign in again, once
		if not await _sign_in():
			return {"ok": false, "code": 0, "data": {}}
		r = await _post(path, "Bearer " + _token, JSON.stringify(args))
	return r


## {ok, code (0 = no answer), data}
func _post(path: String, auth: String, body: String) -> Dictionary:
	var fail := {"ok": false, "code": 0, "data": {}}
	var http := HTTPRequest.new()
	http.timeout = 10.0
	http.max_redirects = 0
	add_child(http)
	if http.request(url + path, ["Authorization: " + auth, "Content-Type: application/json"], HTTPClient.METHOD_POST, body) != OK:
		http.queue_free()
		return fail
	var res: Array = await http.request_completed
	http.queue_free()
	if res[0] != HTTPRequest.RESULT_SUCCESS:
		return fail
	var json := JSON.new()
	var data := {}
	if json.parse((res[3] as PackedByteArray).get_string_from_utf8()) == OK and json.data is Dictionary:
		data = json.data
	return {"ok": res[1] == 200, "code": res[1], "data": data}


## The account ID inside a session token (for display and tests; the server checks the real thing).
static func _user_of(token: String) -> String:
	var p := token.get_slice(".", 1).replace("-", "+").replace("_", "/")
	while p.length() % 4 != 0:
		p += "="
	var d: Variant = JSON.parse_string(Marshalls.base64_to_utf8(p))
	return str(d.get("uid", "")) if d is Dictionary else ""


# ---------------------------------------------------------------- the file on this phone

static func _new_id() -> String:
	return Crypto.new().generate_random_bytes(32).hex_encode()


func _load() -> void:
	var cf := ConfigFile.new()
	for p in [PATH, PATH + ".new"]:  # .new: the app died between the two steps of _save
		if cf.load(p) == OK and str(cf.get_value("account", "id", "")).length() == 64:
			_device_id = str(cf.get_value("account", "id"))
			_synced = str(cf.get_value("account", "synced", ""))
			return
	_device_id = _new_id()
	_save()


## Losing this file loses the account, so write a new one next to it and then swap them.
func _save() -> void:
	var cf := ConfigFile.new()
	cf.set_value("account", "id", _device_id)
	cf.set_value("account", "synced", _synced)
	if cf.save(PATH + ".new") == OK:
		DirAccess.rename_absolute(PATH + ".new", PATH)


func _set_synced(h: String) -> void:
	if h != _synced:
		_synced = h
		_save()
