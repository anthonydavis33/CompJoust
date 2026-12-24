class_name AccountGate
extends Node
## The match server's side of accounts (DESIGN.md "Accounts"): checks players' tickets and
## reports results to the account server. Only exists with --accounts=FILE; without it the
## match server works as it always has (typed names, nothing recorded).
##
## FILE is JSON {url, http_key, ticket_key, outbox}, made by the setup script. The keys are private:
## never log them or put them in the repo.
##
## Results go through a folder (the outbox): written there first, deleted once the account
## server has them. So a result survives either server being down. Sending one twice is
## harmless: the account server counts a match id once.

const RETRY_MAX_SEC := 60.0
const CLEANUP_SEC := 86400.0
const MAX_RECORDING := 40000  ## characters; the account server takes 64 KB per message

var _url := ""
var _http_key := ""
var _ticket_key := PackedByteArray()
var _outbox := ""
var _used := {}  ## ticket id -> when it runs out
var _stopped := {}  ## accounts suspended during a match here: no rematch. A new ticket clears it
var _reply := {}  ## what the account server answered last
var _born := int(Time.get_unix_time_from_system())
var _busy := false
var _wait := 0.0
var _delay := 1.0
var _cleanup_wait := 5.0
var _log: Callable


func setup(path: String, logger: Callable) -> bool:
	_log = logger
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (d is Dictionary):
		return false
	_url = str(d.get("url", ""))
	_http_key = str(d.get("http_key", ""))
	_ticket_key = str(d.get("ticket_key", "")).to_utf8_buffer()
	_outbox = str(d.get("outbox", "user://outbox"))
	if _url == "" or _http_key.length() < 32 or _ticket_key.size() < 32:
		return false
	return DirAccess.make_dir_recursive_absolute(_outbox.path_join("refused")) == OK


# ---------------------------------------------------------------- tickets

## The player behind a ticket as {account, name, loadout, arena, kit, tag, room, mutes,
## tourney ({guild, group} or {}), event (Events id or ""), banner, cheer}, or {} if it isn't valid.
func check(ticket: String) -> Dictionary:
	var now := int(Time.get_unix_time_from_system())
	for id in _used.keys():
		if _used[id] < now:
			_used.erase(id)
	if ticket.length() > 8192 or ticket.count(".") != 1:
		return {}
	var body := ticket.get_slice(".", 0)
	var want := Crypto.new().hmac_digest(HashingContext.HASH_SHA256, _ticket_key, body.to_utf8_buffer())
	var got := ticket.get_slice(".", 1)
	if not Crypto.new().constant_time_compare(want.hex_encode().to_utf8_buffer(), got.to_utf8_buffer()):
		return {}
	# Signed by our own account server, so the contents can be trusted from here on.
	var b64 := body.replace("-", "+").replace("_", "/")
	while b64.length() % 4 != 0:
		b64 += "="
	var t: Variant = JSON.parse_string(Marshalls.base64_to_utf8(b64))
	if not (t is Dictionary):
		return {}
	# Made before this server started: it may have been used already, and we wouldn't know.
	if int(t["until"]) < now or int(t["made"]) < _born or _used.has(t["id"]):
		return {}
	_used[t["id"]] = int(t["until"])
	_stopped.erase(str(t["account"]))  # suspended players get no ticket
	return {"account": str(t["account"]), "name": str(t["name"]), "loadout": Cosmetics.with_defaults(t["look"]),
		"arena": t["arena"], "kit": SimStep.kit(int(t["weapon"]), int(t["ability"])),
		"tag": str(t["tag"]), "room": str(t["room"]), "mutes": t["mutes"],
		"tourney": t["tourney"] if t.get("tourney") is Dictionary else {}, "event": t["event"] if Events.valid(t.get("event")) else "", "banner": t.get("banner"), "cheer": bool(t.get("cheer", false))}


func stopped(account: String) -> bool:
	return _stopped.has(account)


# ---------------------------------------------------------------- results

func report(m: ServerMatch, accounts: Array) -> void:
	var over := m.is_over()
	var kits := [m.tunables.kit_p1, m.tunables.kit_p2]
	var outcome := "abandoned"
	if over:
		outcome = {MatchState.RESULT_P1: "p1", MatchState.RESULT_P2: "p2"}.get(m.state.result, "draw")
	var d := {
		"id": m.record, "players": accounts, "outcome": outcome,
		"weapons": kits.map(func(k: int) -> int: return SimStep.kit_weapon(k)),
		"abilities": kits.map(func(k: int) -> int: return SimStep.kit_ability(k)),
		"ticks": m.state.tick, "left": m.left_at.duplicate(), "ended": int(Time.get_unix_time_from_system()),
		"sim": SimConst.SIM_VERSION, "hash": m.state.checksum(), "desyncs": m.desyncs.size(), "friendly": m.friendly, "tourney": m.tourney, "event": m.event, "bot": m.bot != null,
	}
	var rec := {"seed": m.match_seed, "tunables": m.tunables.to_sim_dict(), "inputs": [_pack(m, 0), _pack(m, 1)]}
	if JSON.stringify(rec).length() <= MAX_RECORDING:
		d["recording"] = rec
	# Write, then rename: the sender never sees half a file.
	var path := _outbox.path_join("%d-%s.json" % [d["ended"], d["id"]])
	var f := FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if f == null:
		_log.call("cannot save match %d in the outbox (error %d)" % [m.match_id, FileAccess.get_open_error()])
		return
	f.store_string(JSON.stringify(d))
	f.close()
	DirAccess.rename_absolute(path + ".tmp", path)
	_log.call("match %d saved as %s" % [m.match_id, d["id"]])
	_wait = 0.0


## One player's inputs up to the last simulated tick: deflated, base64.
static func _pack(m: ServerMatch, p: int) -> String:
	return Marshalls.raw_to_base64(m.logs[p].slice(0, m.state.tick).compress(FileAccess.COMPRESSION_DEFLATE))


func _process(delta: float) -> void:
	_wait -= delta
	_cleanup_wait -= delta
	if _busy or _wait > 0.0 or _url == "":
		return
	_busy = true
	await _send_next()
	_busy = false


## Send the oldest result. A refused one is set aside, so it can't block the rest.
func _send_next() -> void:
	_wait = 1.0
	if _cleanup_wait <= 0.0:
		_cleanup_wait = CLEANUP_SEC if await _rpc("cleanup", "{}") == 200 else RETRY_MAX_SEC
	var files := Array(DirAccess.get_files_at(_outbox)).filter(func(n: String) -> bool: return n.ends_with(".json"))
	if files.is_empty():
		return
	files.sort()
	var path := _outbox.path_join(files[0])
	var code := await _rpc("match_result", FileAccess.get_file_as_string(path))
	if code == 200:
		for a in _reply.get("stop", []):
			_stopped[a] = true
		DirAccess.remove_absolute(path)
		_delay = 1.0
		_wait = 0.0
	elif code == 400:
		DirAccess.rename_absolute(path, _outbox.path_join("refused").path_join(files[0]))
		_log.call("the account server refused result %s; set aside" % files[0])
	else:
		if _delay == 1.0:
			_log.call("account server not reachable (%d); %d result(s) waiting" % [code, files.size()])
		_wait = _delay
		_delay = minf(_delay * 2.0, RETRY_MAX_SEC)


## The HTTP status, or 0 for no answer.
func _rpc(id: String, body: String) -> int:
	var http := HTTPRequest.new()
	http.timeout = 10.0
	http.max_redirects = 0
	add_child(http)
	var code := 0
	if http.request("%s/v2/rpc/%s?unwrap" % [_url, id], ["Content-Type: application/json",
			"Authorization: Basic " + Marshalls.utf8_to_base64(_http_key + ":")], HTTPClient.METHOD_POST, body) == OK:
		var res: Array = await http.request_completed
		code = res[1] if res[0] == HTTPRequest.RESULT_SUCCESS else 0
		var d: Variant = JSON.parse_string((res[3] as PackedByteArray).get_string_from_utf8()) if code == 200 else null
		_reply = d if d is Dictionary else {}
	http.queue_free()
	return code
