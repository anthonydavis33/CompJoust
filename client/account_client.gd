class_name AccountClient
extends Node
## The player's account on the account server (Nakama; rules in backend/fwso.js, DESIGN.md
## "Accounts"). There is no sign-up: the game makes up a random ID once, keeps it in
## user://account.cfg and signs in with it. Nothing about the person or the phone is sent.
##
## It saves the name and setup (P1 look, arena, weapon, ability) and brings them back on another
## phone after a recovery code. Everything works without it: with no server or no connection the
## game just uses the files on the phone and tries again later.
##
## The ID and the recovery code work like passwords: never print or show the ID.

signal setup_applied  ## the saved setup came from the server and replaced the one on this phone

signal name_changed  ## Profile.player_name is new
signal mail_changed  ## `mail` is new
signal guild_changed  ## `guild` is new
signal name_refused(n: String)  ## a name typed with no connection turned out to be taken or not allowed

const PATH := "user://account.cfg"
const DEV_ARGS := "user://dev_args.txt"
const REMIND_AFTER := 10  ## matches, before we remind the player to save a recovery code
const TICK_SEC := 2.0
const RETRY_SEC := 30.0  ## after a failed try
const MAIL_SEC := 4.0  ## between two looks for new Mail (not in a match). With many players: longer, or let the server tell us

var url := ""
var server_key := ""
## Asked before the setup on this phone is replaced (not in the middle of a match).
var can_apply := func() -> bool: return true
var state := "off"  ## off, offline, ready
var user_id := ""
var paused := false  ## no syncing: the player is choosing a name, or has just deleted their account
var mail: Array = []  ## newest first: {id, title, text, sent, read}. The server writes the texts
var guild := {}  ## {last: newest message by someone else, asks: how many want to join, call: a challenge or null}
var stopped := ""  ## why we can't play online, in the server's words; "" = we can (as of the last ticket)
var over := false  ## the last match_ticket was for a challenge that has ended
var locked := ""  ## why we can't choose a name, after choose_name said "locked"
var played := 0  ## finished online matches, as of launch

var _name := ""
var _want_name := ""  ## typed here with no connection; the server hasn't seen it yet
var _code := ""  ## the recovery code last made or used on this phone, to show it again
var _code_hash := ""  ## the server's hash of the code that works now; "" = none
var _reminded := false
var _device_id := ""
var _token := ""
var _synced := ""  ## hash of the setup both sides last agreed on; "" = never (the server's wins)
var _pulled := false  ## asked the server for its setup since launch
var _incoming := {}  ## a setup from the server waiting for can_apply
var _mail_at := -1  ## when we last asked, in ms; -1 = ask now
var _chat_seen := ""  ## the newest guild message shown on this phone
var _read_here := {}  ## opened on this phone, in case the server hasn't heard yet
var _working := false
var _wait := 0.0


## The account server for this run: {} = none (accounts stay off). Dev flags only for now;
## the live address gets built in when the real server exists.
static func config() -> Dictionary:
	var d := {}
	for a in dev_args():
		if a.begins_with("--account="):
			d["url"] = a.substr("--account=".length())
		elif a.begins_with("--accountkey="):
			d["key"] = a.substr("--accountkey=".length())
	return d if d.has("url") and d.has("key") else {}


## Command line flags, plus on a phone (which has no command line) those in user://dev_args.txt,
## one per line. `python tools/backend.py phone` writes it. Debug builds only.
static func dev_args() -> PackedStringArray:
	var out := OS.get_cmdline_user_args()
	if OS.is_debug_build() and FileAccess.file_exists(DEV_ARGS):
		for line in FileAccess.get_file_as_string(DEV_ARGS).split("\n", false):
			out.append(line.strip_edges())
	return out


func _ready() -> void:
	_load()
	Profile.use_account_name(_name)


func _process(delta: float) -> void:
	_wait -= delta
	if _wait > 0.0 or _working or paused or url == "":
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
	var before := _hash(local_setup())
	var fresh := false
	if not _pulled:
		var r := await _rpc("setup_get", {})
		if not r["ok"]:
			return false
		_pulled = true
		played = int(r["data"].get("played", 0))
		_code_hash = str(r["data"].get("code", ""))
		_server_name(str(r["data"].get("name", "")))
		var s: Variant = r["data"].get("setup")
		fresh = not (s is Dictionary)
		_incoming = {} if fresh else _clean(s)
	if _want_name != "" and not await _claim_name():
		return false
	if can_apply.call() and (_mail_at < 0 or Time.get_ticks_msec() - _mail_at > MAIL_SEC * 1000):
		await _get_mail()  # (a failure here must not hold up the setup)
	if _dev_setup():
		return true
	var mine := local_setup()
	if fresh or (_synced != "" and _hash(mine) != _synced):  # a new account, or changed on this phone
		_incoming = {}
		if not await _push(mine):
			_pulled = not fresh  # a new account: ask again, or its first setup would never be sent
			return false
		return true
	if not _incoming.is_empty() and can_apply.call():
		if _hash(mine) == before:  # not changed while we were asking
			if _hash(_incoming) != before:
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
	return r["ok"]


## A ticket to show the match server (net/account_gate.gd): works once, for a minute. Saves
## a changed look or weapon first, because the ticket carries what the server has. "" = offline, or
## suspended (`stopped` says why), or the friendly match behind `room` is off (`over`).
## `event`: for the Event.
## `weapon`: for a Grand Tourney match with that weapon; `over` if that isn't possible now.
func match_ticket(room := "", weapon := -1, event := false) -> String:
	stopped = ""
	while _working:
		await get_tree().process_frame
	if not await sync():
		return ""
	var r := await _rpc("match_ticket", {"room": room} if room != "" else {"tourney": weapon} if weapon >= 0 else {"event": true} if event else {})
	over = (room != "" or weapon >= 0) and r["code"] == 404
	if r["data"].get("suspended", false):
		stopped = str(r["data"].get("text", ""))
	return str(r["data"].get("ticket", "")) if r["ok"] else ""


# ---------------------------------------------------------------- mail

func unread() -> int:
	return mail.filter(func(m: Dictionary) -> bool: return not m["read"]).size()


## Look for new Mail now. False = no connection.
func refresh_mail() -> bool:
	while _working:
		await get_tree().process_frame
	_working = true
	var ok := (_token != "" or await _sign_in()) and await _get_mail()
	_working = false
	return ok


func _get_mail() -> bool:
	var who := user_id
	var r := await _rpc("mail_get", {})
	if not r["ok"] or who != user_id or not r["data"].get("mail") is Array:
		return false
	_mail_at = Time.get_ticks_msec()
	var had := mail.map(func(m: Dictionary) -> String: return m["id"])
	var now: Array = []
	for m: Dictionary in r["data"]["mail"]:
		if _read_here.has(m["id"]) and not m["read"]:
			m["read"] = true
			_rpc("mail_read", {"id": m["id"]})  # it didn't get through last time
		if not m["id"] in had and not m["read"]:
			_pulled = false  # it may be about something that changed, such as our name
		now.append(m)
	if now != mail:
		mail = now
		mail_changed.emit()
	var e: Variant = r["data"].get("event")
	if e is Dictionary and Events.valid(e.get("id")):
		Events.told = [e["id"], Time.get_ticks_msec() + int(e["left"]) * 1000]
	var g: Variant = r["data"].get("guild")
	if g is Dictionary and g != guild:
		guild = g
		guild_changed.emit()
	return true


## Look for Mail at the next chance: the player just came back to the menu or to the app.
func look_for_mail() -> void:
	_mail_at = -1
	_wait = 0.0


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_RESUMED:
		look_for_mail()


func read_mail(m: Dictionary) -> void:
	if m["read"]:
		return
	m["read"] = true
	_read_here[m["id"]] = true
	mail_changed.emit()
	await _rpc("mail_read", {"id": m["id"]})


## Gone for good, on every phone. False = the server didn't confirm, and the message is still here.
func delete_mail(m: Dictionary) -> bool:
	while _working:  # or a look for Mail that's under way would bring it back
		await get_tree().process_frame
	_working = true
	var ok := _token != "" or await _sign_in()
	if ok:
		ok = (await _rpc("mail_delete", {"id": m["id"]}))["ok"]
	_working = false
	if ok:
		mail = mail.filter(func(x: Dictionary) -> bool: return x["id"] != m["id"])
		mail_changed.emit()
	return ok


func _forget_mail() -> void:
	mail = []
	_mail_at = -1
	_read_here = {}
	guild = {}
	mail_changed.emit()
	guild_changed.emit()


# ---------------------------------------------------------------- guilds

## Any call about guilds, chat or friendly matches (backend/fwso.js). {ok, code (0 = no answer), data}
func ask(id: String, args: Dictionary) -> Dictionary:
	if _token == "" and not await _sign_in():
		return {"ok": false, "code": 0, "data": {}}
	return await _rpc(id, args)


## Something to see in the Guild tab: a new message, or someone who wants to join.
func guild_news() -> bool:
	return int(guild.get("asks", 0)) > 0 or (str(guild.get("last", "")) > _chat_seen and not chat_hidden())


## A choice for this phone, in Settings.
static func chat_hidden() -> bool:
	var cf := ConfigFile.new()
	cf.load("user://menu.cfg")
	return bool(cf.get_value("guild", "hide_chat", false))


static func set_chat_hidden(on: bool) -> void:
	var cf := ConfigFile.new()
	cf.load("user://menu.cfg")
	cf.set_value("guild", "hide_chat", on)
	cf.save("user://menu.cfg")


func chat_seen(id: String) -> void:
	if id > _chat_seen:
		_chat_seen = id
		_save()
		guild_changed.emit()


# ---------------------------------------------------------------- reports

## Report the opponent's name, as shown on this phone, from the match the server calls `record`.
## Returns "ok", "wait" (too many) or "later" (no connection).
func report_name(record: String, n: String) -> String:
	return await report("report_name", {"match": record, "name": n})


## The same for a guild or a chat message: `id` is the server's call.
func report(id: String, args: Dictionary) -> String:
	for i in 6:
		if _token != "" or await _sign_in():
			var r := await _rpc(id, args)
			if r["ok"]:
				return "ok"
			if r["code"] == 429:
				return "wait"
			if r["code"] != 404 or not args.has("match"):
				return "later"
		await get_tree().create_timer(1.0).timeout  # just played: the server may not have the match yet
	return "later"


# ---------------------------------------------------------------- name

func needs_name() -> bool:
	return _name == ""


## Ask the server for a name. Returns "ok", "taken", "no" (not allowed), "wait" (too many tries),
## "locked" (we took that right away; `locked` says how long) or
## "later": no connection, so it's used on this phone now and asked for once there is one.
func choose_name(n: String) -> String:
	while _working:
		await get_tree().process_frame
	if n == _name and _want_name == "":
		paused = false
		return "ok"
	_working = true
	var r := {"ok": false, "code": 0}
	if _token != "" or await _sign_in():
		r = await _rpc("name_set", {"name": n})
	_working = false
	match int(r["code"]):
		400: return "no"
		409: return "taken"
		429: return "wait"
	if r["ok"] and r["data"].get("locked", false):
		locked = str(r["data"].get("text", ""))
		return "locked"
	paused = false
	_wait = 0.0
	_want_name = "" if r["ok"] else n
	_set_name(str(r["data"].get("name", n)) if r["ok"] else n)
	return "ok" if r["ok"] else "later"


func _set_name(n: String) -> void:
	_name = n
	_save()
	if Profile.player_name != n:
		Profile.use_account_name(n)
		name_changed.emit()


## What the server calls us. A name chosen here and not sent yet wins. If the server has none
## (this account was deleted from another phone, say), ask for the one we had.
func _server_name(n: String) -> void:
	if _want_name != "":
		return
	if n != "":
		_set_name(n)
	elif _name != "":
		_want_name = _name


## Send a name that was typed with no connection.
func _claim_name() -> bool:
	var asked := _want_name
	var r := await _rpc("name_set", {"name": asked})
	if r["ok"] and not r["data"].get("locked", false):
		_want_name = ""
		_set_name(str(r["data"].get("name", asked)))
		return true
	if not r["ok"] and not r["code"] in [400, 409]:
		return false
	var s := await _rpc("setup_get", {})  # back to the name the account has, if any
	if not s["ok"]:
		return false
	_want_name = ""
	_set_name(str(s["data"].get("name", "")))
	name_refused.emit(asked)
	return true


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
	if not r["ok"]:
		return ""
	_code = str(r["data"].get("code", ""))
	_code_hash = _hash_code(_code)
	_save()
	return _code


## The state of the recovery code: "none" (never made), "known" (saved_code() works), "other"
## (a newer one was made on another phone) or "offline".
func code_state() -> String:
	if _token == "" and not await _sign_in():
		return "offline"
	var r := await _rpc("setup_get", {})
	if not r["ok"]:
		return "offline"
	_code_hash = str(r["data"].get("code", ""))
	if _code_hash == "":
		return "none"
	return "known" if _hash_code(_code) == _code_hash else "other"


func saved_code() -> String:
	return _code


static func _hash_code(code: String) -> String:
	return code.replace("-", "").sha256_text()


## True once: the player has something to lose and no recovery code yet.
func should_remind() -> bool:
	if _reminded or state != "ready" or played < REMIND_AFTER or _code_hash != "":
		return false
	_reminded = true
	_save()
	return true


## Delete the account on the server and everything about it on this phone. False = the server didn't
## confirm, and nothing changed here. Nothing is sent afterwards until a new name is chosen.
func delete_account() -> bool:
	while _working:
		await get_tree().process_frame
	_working = true
	var ok := _token != "" or await _sign_in()
	if ok:
		var r := await _rpc("account_delete", {})
		ok = r["ok"]
	_working = false
	if not ok:
		return false
	paused = true
	DirAccess.remove_absolute(Profile.PATH)  # a name typed before there were accounts
	_become(_new_id(), "", "")
	_apply({"look": {}, "arena": {}, "weapon": SimStep.WEAPON_LANCE, "ability": SimStep.ABILITY_BLINK})
	return true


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
	# (The name comes with the answer, so we have it even if the app closes right now.)
	_become(fresh, str(r["data"].get("name", "")), _tidy_code(code))
	return "ok"


## From now on this phone is the account behind `id`.
func _become(id: String, player_name: String, code: String) -> void:
	_device_id = id
	_token = ""
	user_id = ""
	state = "offline"
	played = 0
	_pulled = false
	_incoming = {}
	_synced = ""  # never agreed: the account's setup replaces this phone's
	_want_name = ""
	_code = code
	_code_hash = ""
	_reminded = false
	_forget_mail()
	_set_name(player_name)  # saves


static func _tidy_code(code: String) -> String:
	var out := ""
	for c in code.to_upper():
		if (c >= "A" and c <= "Z") or (c >= "0" and c <= "9"):
			out += ("-" if out.length() % 5 == 4 else "") + c
	return out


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
	var was := user_id
	user_id = _user_of(_token)
	if was != "" and was != user_id:  # the account was deleted from another phone: this is a new one
		_pulled = false
		_code = ""
		_reminded = false
		_forget_mail()
	return true


func _rpc(id: String, args: Dictionary) -> Dictionary:
	var path := "/v2/rpc/%s?unwrap" % id
	var r := await _post(path, "Bearer " + _token, JSON.stringify(args))
	# The session ran out (after an hour): sign in again, once. No answer (0) can mean the same: the
	# server may hang up on a refused call before its answer arrives. Every call is safe to repeat.
	# 403: the account was deleted within a second of signing in, which the server's own check misses.
	if r["code"] in [0, 401, 403]:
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
			_name = str(cf.get_value("account", "name", ""))
			_want_name = str(cf.get_value("account", "want_name", ""))
			_code = str(cf.get_value("account", "code", ""))
			_chat_seen = str(cf.get_value("account", "chat_seen", ""))
			_reminded = bool(cf.get_value("account", "reminded", false))
			return
	_device_id = _new_id()
	_save()


## Losing this file loses the account, so write a new one next to it and then swap them.
func _save() -> void:
	var cf := ConfigFile.new()
	cf.set_value("account", "id", _device_id)
	cf.set_value("account", "synced", _synced)
	cf.set_value("account", "name", _name)
	cf.set_value("account", "want_name", _want_name)
	cf.set_value("account", "code", _code)
	cf.set_value("account", "reminded", _reminded)
	cf.set_value("account", "chat_seen", _chat_seen)
	if cf.save(PATH + ".new") == OK:
		DirAccess.rename_absolute(PATH + ".new", PATH)


func _set_synced(h: String) -> void:
	if h != _synced:
		_synced = h
		_save()
