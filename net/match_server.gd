class_name MatchServer
extends Node
## Headless relay + authority. Pairs clients in join order, relays inputs between them,
## runs every match's sim on real inputs only (ServerMatch) and reports the result.
## A player who drops mid-match plays on as NONE inputs (ServerMatch.leave); the opponent is
## told (OPPONENT_LEFT) and the match ends normally. After a match the two stay paired until
## one leaves: if both send REMATCH, a new match starts with the sides swapped.
##
##   godot --headless --path . -- --server [--port=7777] [--short] [--no-beacon] [--accounts=FILE]
##
## With --accounts, players need a ticket from the account server and results are recorded
## there (AccountGate). Without it anyone can join under a typed name, and nothing is kept.
##
## Players with a ticket for the same room (a friendly match) are paired with each other and nobody else.
## Grand Tourney players are paired with each other, never within one guild: first with a rival from their
## own group, after RIVAL_MS with anyone, and after _bot_ms (--botwait=SEC) with a bot, tagged [BOT], that runs here.
## Event players are paired in join order with someone in the same event, and after _bot_ms with a bot too.
## The event comes with the ticket; without accounts it is the calendar's (shared/events.gd), or --event=ID.
##
## Logs one line per event to stdout (and so to journald when run as a service). Players are
## logged as connection numbers (#12) or account ids: never addresses or names.

const TIMEOUT_MS := 3000  ## no packets from a player in a match for this long = they left
const MAX_PEERS := 64
const RIVAL_MS := 10000
const BOT_NAMES := ["Straw Knight", "Hay Baron", "Sir Stuffed", "Dame Dummy", "Old Quintain"]

var port := NetProtocol.DEFAULT_PORT
var tunables: SimTunables
var _host: ENetConnection
var _waiting: ENetPacketPeer = null
var _rooms := {}  ## room -> the peer waiting there
var _tourney: Array[ENetPacketPeer] = []  ## waiting for a Tourney match, longest first
var _tourney_ms := 0
var _events: Array[ENetPacketPeer] = []  ## waiting for an Event match, longest first
var _event := ""  ## --event=ID
var _bot_ms := 30000
var _info := {}  ## peer -> {hello, match, player, last_ms}
var _next_id := 1
var _next_conn := 1
var _gate: AccountGate = null  ## only with --accounts
var _beacon: PacketPeerUDP = null  ## LAN discovery broadcast (off with --no-beacon)
var _beacon_ms := 0


func start(p_port: int, t: SimTunables) -> bool:
	port = p_port
	tunables = t
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--botwait="):
			_bot_ms = int(a.get_slice("=", 1)) * 1000
		if a.begins_with("--event=") and Events.valid(a.get_slice("=", 1)):
			_event = a.get_slice("=", 1)
		if a.begins_with("--accounts="):
			_gate = AccountGate.new()
			add_child(_gate)
			if not _gate.setup(a.substr("--accounts=".length()), _log):
				_log("cannot use the accounts file")  # never fall back to letting everyone in
				return false
	_host = ENetConnection.new()
	var err := _host.create_host_bound("*", port, MAX_PEERS, NetProtocol.CHANNELS)
	if err != OK:
		_log("cannot bind UDP port %d (error %d)" % [port, err])
		return false
	if not OS.get_cmdline_user_args().has("--no-beacon"):
		_beacon = PacketPeerUDP.new()
		_beacon.set_broadcast_enabled(true)
		_beacon.set_dest_address("255.255.255.255", NetProtocol.DISCOVERY_PORT)
	_log("CompJoust server listening on UDP %d (protocol %d, sim v%d, tunables %08x)" % [
		port, NetProtocol.PROTOCOL, SimConst.SIM_VERSION, t.checksum()])
	return true


func _process(_delta: float) -> void:
	if _host == null:
		return
	while true:
		var ev := _host.service(0)
		var type: int = ev[0]
		if type == ENetConnection.EVENT_NONE or type == ENetConnection.EVENT_ERROR:
			break
		var peer: ENetPacketPeer = ev[1]
		match type:
			ENetConnection.EVENT_CONNECT:
				_info[peer] = {"hello": {}, "match": null, "player": -1, "last_ms": Time.get_ticks_msec(),
					"addr": "#%d" % _next_conn, "phrases": Phrases.new(Phrases.SERVER_GAP_MS)}
				_next_conn += 1
				_log("connect %s" % _addr(peer))
			ENetConnection.EVENT_DISCONNECT:
				_on_disconnect(peer)
			ENetConnection.EVENT_RECEIVE:
				var pkt := peer.get_packet()
				if _info.has(peer):
					_info[peer]["last_ms"] = Time.get_ticks_msec()
					_on_packet(peer, pkt, ev[3])
	_check_timeouts()
	var now := Time.get_ticks_msec()
	if not _tourney.is_empty() and now - _tourney_ms >= 250:
		_tourney_ms = now
		_pair_tourney(now)
	if not _events.is_empty() and now - int(_info[_events[0]]["since"]) >= _bot_ms:
		_start_match(_events.pop_front(), null)
	if _beacon != null and now - _beacon_ms >= NetProtocol.BEACON_MS:
		_beacon_ms = now
		_beacon.put_packet(NetProtocol.beacon(port))  # best effort: no LAN, no harm


func _on_packet(peer: ENetPacketPeer, pkt: PackedByteArray, channel: int) -> void:
	if channel == NetProtocol.CH_INPUT:
		_on_input(peer, pkt)
		return
	var c := NetProtocol.parse_control(pkt)
	if c[1] == null:
		return
	match c[0]:
		NetProtocol.HELLO:
			_on_hello(peer, c[1])
		NetProtocol.REMATCH:
			_on_rematch(peer)
		NetProtocol.SAY:
			_on_say(peer, c[1].get("id"))
		NetProtocol.HASH:
			var inf: Dictionary = _info[peer]
			var m: ServerMatch = inf["match"]
			if m != null:
				_report_desyncs(m, m.receive_hash(inf["player"], int(c[1].get("tick", 0)), int(c[1].get("hash", 0))))


func _on_hello(peer: ENetPacketPeer, hello: Dictionary) -> void:
	if int(hello.get("protocol", -1)) != NetProtocol.PROTOCOL or int(hello.get("sim_version", -1)) != SimConst.SIM_VERSION:
		_send(peer, NetProtocol.control(NetProtocol.REJECT, {"reason":
			"version mismatch: server protocol %d / sim v%d" % [NetProtocol.PROTOCOL, SimConst.SIM_VERSION]}))
		peer.peer_disconnect_later()
		return
	if not _info[peer]["hello"].is_empty():
		return  # already joined
	if _gate != null:
		hello = _gate.check(str(hello.get("ticket", "")))
		if hello.is_empty():
			_reject(peer, "sign-in failed: try again, or update the game")
			return
		_info[peer]["addr"] += " " + hello["account"]
		if not _only_connection(peer, hello["account"]):
			return
	elif hello.has("event"):
		hello["event"] = "" if not hello["event"] is bool or not hello["event"] else _event if _event != "" else Events.at(int(Time.get_unix_time_from_system()))
	_info[peer]["hello"] = hello
	if not hello.get("tourney", {}).is_empty() and _gate != null:
		_info[peer]["since"] = Time.get_ticks_msec()
		_tourney.append(peer)
		_send(peer, NetProtocol.control(NetProtocol.WAITING))
		_log("%s waiting for a Tourney match" % _addr(peer))
		return
	var room := str(hello.get("room", "")) if _gate != null else ""
	if room != "":
		var first: ENetPacketPeer = _rooms.get(room)
		if first == null or not _info.has(first):
			_rooms[room] = peer
			_send(peer, NetProtocol.control(NetProtocol.WAITING))
			_log("%s waiting for a friendly match" % _addr(peer))
			return
		_rooms.erase(room)
		_start_match(first, peer)
		return
	if str(hello.get("event", "")) != "":
		for other: ENetPacketPeer in _events:
			if _info[other]["hello"]["event"] == hello["event"]:
				_events.erase(other)
				_start_match(other, peer)
				return
		_info[peer]["since"] = Time.get_ticks_msec()
		_events.append(peer)
		_send(peer, NetProtocol.control(NetProtocol.WAITING))
		_log("%s waiting for the event (%s)" % [_addr(peer), hello["event"]])
		return
	if _waiting == null or not _info.has(_waiting):
		_waiting = peer
		_send(peer, NetProtocol.control(NetProtocol.WAITING))
		_log("%s waiting for an opponent" % _addr(peer))
		return
	var a := _waiting
	_waiting = null
	_start_match(a, peer)


## Rivals from the same group first, then anyone from another guild, then a bot.
func _pair_tourney(now: int) -> void:
	for rivals_only: bool in [true, false]:
		for a: ENetPacketPeer in _tourney.duplicate():
			for b: ENetPacketPeer in _tourney.duplicate():
				if a == b or not (a in _tourney and b in _tourney):
					continue
				var sa: Dictionary = _info[a]["hello"]["tourney"]
				var sb: Dictionary = _info[b]["hello"]["tourney"]
				var waited := now - mini(_info[a]["since"], _info[b]["since"])
				if sa["guild"] == sb["guild"] or (sa["group"] != sb["group"] and (rivals_only or waited < RIVAL_MS)):
					continue
				_tourney.erase(a)
				_tourney.erase(b)
				_start_match(a, b)
	for a: ENetPacketPeer in _tourney.duplicate():
		if now - int(_info[a]["since"]) >= _bot_ms:
			_tourney.erase(a)
			_start_match(a, null)


func _reject(peer: ENetPacketPeer, why: String) -> void:
	_send(peer, NetProtocol.control(NetProtocol.REJECT, {"reason": why}))
	peer.peer_disconnect_later()


## An account plays once at a time, so nobody can be matched against themselves for free wins.
## A second phone takes over, unless the first is in the middle of a match.
func _only_connection(peer: ENetPacketPeer, account: String) -> bool:
	for other in _info.keys():
		if other == peer or _info[other]["hello"].get("account") != account:
			continue
		if _info[other]["match"] != null:
			_reject(peer, "this account is already in a match")
			return false
		_reject(other, "this account joined from somewhere else")
		_on_disconnect(other)
	return true


## `b` null: against a bot.
func _start_match(a: ENetPacketPeer, b: ENetPacketPeer) -> void:
	var seed := randi() & 0x7FFFFFFF
	var peers := [a, b]
	var bot := {"name": BOT_NAMES.pick_random(), "tag": "BOT", "loadout": Cosmetics.random_loadout(), "kit": Kit.random_kit()}
	var hellos: Array = [_info[a]["hello"], _info[b]["hello"] if b != null else bot]
	# Each player's kit (weapon + ability) is part of this match's config.
	var mt := tunables.copy()
	mt.kit_p1 = SimStep.offered_kit(int(hellos[0].get("kit", 0)))
	mt.kit_p2 = SimStep.offered_kit(int(hellos[1].get("kit", 0)))
	var event := str(hellos[0].get("event", ""))
	Events.apply(mt, event, seed)
	var m := ServerMatch.new(mt, seed, _next_id)
	m.event = event
	m.accounts = [str(hellos[0].get("account", "")), str(hellos[1].get("account", ""))]
	if _gate != null:
		m.friendly = str(hellos[0].get("room", "")) != ""
		m.tourney = not hellos[0].get("tourney", {}).is_empty()
		m.record = Crypto.new().generate_random_bytes(16).hex_encode()
	if b == null:
		m.bot = BotInputSource.new(randi(), BotInputSource.MEDIUM)
	_next_id += 1
	var most := Profile.MAX_LEN if _gate == null else Profile.MAX_SHOWN
	var names: Array = [Profile.sanitize(str(hellos[0].get("name", "")), most), Profile.sanitize(str(hellos[1].get("name", "")), most)]
	var tags: Array = hellos.map(func(h: Dictionary) -> String: return Profile.sanitize(str(h.get("tag", "")), 4) if _gate != null or h == bot else "")
	var now := Time.get_ticks_msec()
	for p in (2 if b != null else 1):
		_info[peers[p]]["match"] = m
		_info[peers[p]]["player"] = p
		_info[peers[p]]["phrases"].new_round()
		_info[peers[p]]["last_ms"] = now  # a waiting player sends nothing; start the silence clock here
		_send(peers[p], NetProtocol.control(NetProtocol.START, {
			"player": p, "seed": seed, "tunables": mt.to_sim_dict(), "match_id": m.match_id,
			"opponent_loadout": hellos[1 - p].get("loadout", {}), "arena": hellos[0].get("arena", {}),
			"opponent_name": names[1 - p], "opponent_tag": tags[1 - p], "tag": tags[p],
			"tourney": m.tourney, "event": event, "bot": b == null, "cheer": hellos[p].get("cheer", false), "banner": hellos[p].get("banner"),
			"opponent_banner": hellos[1 - p].get("banner"),
		}))
	_log("match %d start: %s (P1) vs %s (P2), seed %d" % [m.match_id, _addr(a), _addr(b) if b != null else "a bot", seed] + (", event " + event if event != "" else ""))


func _on_input(peer: ENetPacketPeer, pkt: PackedByteArray) -> void:
	var d := NetProtocol.parse_input_packet(pkt)
	var inf: Dictionary = _info[peer]
	var m: ServerMatch = inf["match"]
	if d.is_empty() or d["type"] != NetProtocol.INPUT or m == null or m.is_over() or d["tag"] != m.match_id & 0xFF:
		return
	var p: int = inf["player"]
	m.reported_tick[p] = d["a"]
	m.opp_acked[p] = maxi(m.opp_acked[p], d["b"])
	if m.bot != null:
		m.reported_tick[1] = d["a"]  # the bot is never ahead or behind
		m.opp_acked[1] = m.logs[0].size()
	m.receive_inputs(p, d["start"], d["inputs"])
	_relay(m)


## Step the authoritative sim, send each side what it hasn't acknowledged, end if decided.
func _relay(m: ServerMatch) -> void:
	_report_desyncs(m, m.advance())
	for q in 2:
		var qp := _peer_of(m, q)
		if qp == null:
			continue
		var out := m.outgoing_for(q)
		_send(qp, NetProtocol.input_packet(NetProtocol.REMOTE, m.match_id, m.logs[q].size(), m.reported_tick[1 - q],
			out[0], out[1]), NetProtocol.CH_INPUT, 0)
	if m.state.result != MatchState.RESULT_NONE:
		_finish(m)


func _report_desyncs(m: ServerMatch, found: Array) -> void:
	for d in found:
		_log("match %d DESYNC: P%d tick %d server %08x client %08x" % [m.match_id, d["player"] + 1, d["tick"], d["expected"], d["got"]])
		for q in 2:
			var qp := _peer_of(m, q)
			if qp != null:
				_send(qp, NetProtocol.control(NetProtocol.DESYNC, d))


func _finish(m: ServerMatch) -> void:
	var res := m.result_dict()
	var peers := [_peer_of(m, 0), _peer_of(m, 1)]
	for q in 2:
		var qp: ENetPacketPeer = peers[q]
		if qp != null:
			_send(qp, NetProtocol.control(NetProtocol.RESULT, res))
			_info[qp]["match"] = null
			_info[qp]["partner"] = peers[1 - q]  # for a rematch; null if they left
			_info[qp]["rematch"] = false
			_info[qp]["phrases"].new_round()
	var left := ""
	for q in 2:
		if m.gone[q]:
			left += " (P%d left at tick %d)" % [q + 1, m.left_at[q]]
	_log("match %d end: %s at tick %d hash %08x%s, desyncs %d" % [m.match_id, Replay.result_text(res["result"]),
		res["tick"], res["hash"], left, m.desyncs.size()])
	if _gate != null:
		_gate.report(m, m.accounts)


## A ready-made phrase for the opponent, during a match or on the results screen after it.
## Unknown phrases and spam are dropped without a word.
func _on_say(peer: ENetPacketPeer, id: Variant) -> void:
	var inf: Dictionary = _info[peer]
	var m: ServerMatch = inf["match"]
	var other: ENetPacketPeer = _peer_of(m, 1 - int(inf["player"])) if m != null else inf.get("partner")
	if other == null or not _info.has(other) or not Phrases.valid(id):
		return
	if id == Phrases.BANNER and not inf["hello"].get("cheer", false):
		return  # their guild hasn't unlocked it
	if str(inf["hello"].get("account", "")).replace("-", "").left(12) in _info[other]["hello"].get("mutes", []) and _gate != null:
		return  # blocked by the other player; neither is told
	if (inf["phrases"] as Phrases).take(Time.get_ticks_msec()):
		_send(other, NetProtocol.control(NetProtocol.SAY, {"id": id}))


## After a match: play the same opponent again once both ask; the first ask is offered to the other.
func _on_rematch(peer: ENetPacketPeer) -> void:
	var inf: Dictionary = _info[peer]
	if inf["match"] != null:
		return
	var other: ENetPacketPeer = inf.get("partner")
	if other == null or not _info.has(other) or _info[other]["match"] != null or not inf["hello"].get("tourney", {}).is_empty():
		_send(peer, NetProtocol.control(NetProtocol.OPPONENT_LEFT, {"in_match": false}))
		return
	if _gate != null and (_gate.stopped(inf["hello"]["account"]) or _gate.stopped(_info[other]["hello"]["account"])):
		for q in [peer, other]:  # suspended a moment ago; finding a new match tells them why
			_info[q]["partner"] = null
			_send(q, NetProtocol.control(NetProtocol.OPPONENT_LEFT, {"in_match": false}))
		return
	inf["rematch"] = true
	if not _info[other].get("rematch", false):
		_send(other, NetProtocol.control(NetProtocol.REMATCH_OFFER))
		_log("%s asks %s for a rematch" % [_addr(peer), _addr(other)])
		return
	for q in [peer, other]:
		_info[q]["partner"] = null
		_info[q]["rematch"] = false
	# Swap sides, so the other player's arena is used this time (the arena is P1's).
	if int(inf["player"]) == 1:
		_start_match(peer, other)
	else:
		_start_match(other, peer)


func _on_disconnect(peer: ENetPacketPeer) -> void:
	if not _info.has(peer):
		return
	var inf: Dictionary = _info[peer]
	_log("disconnect %s" % inf["addr"])
	if _waiting == peer:
		_waiting = null
	_tourney.erase(peer)
	_events.erase(peer)
	var room := str(inf["hello"].get("room", ""))
	if _rooms.get(room) == peer:
		_rooms.erase(room)
	var m: ServerMatch = inf["match"]
	_info.erase(peer)
	if m != null and not m.is_over():
		var p: int = inf["player"]
		m.leave(p)
		if m.abandoned():
			_log("match %d abandoned: nobody left" % m.match_id)
			if _gate != null:
				_gate.report(m, m.accounts)
			return
		_log("match %d: P%d left at tick %d, playing on with no inputs" % [m.match_id, p + 1, m.left_at[p]])
		var other := _peer_of(m, 1 - p)
		if other != null:
			_send(other, NetProtocol.control(NetProtocol.OPPONENT_LEFT, {"in_match": true, "tick": m.left_at[p]}))
		_relay(m)
		return
	var partner: ENetPacketPeer = inf.get("partner")
	if partner != null and _info.has(partner) and _info[partner].get("partner") == peer:
		_info[partner]["partner"] = null
		_info[partner]["rematch"] = false
		_send(partner, NetProtocol.control(NetProtocol.OPPONENT_LEFT, {"in_match": false}))


func _check_timeouts() -> void:
	var now := Time.get_ticks_msec()
	for peer in _info.keys():
		var inf: Dictionary = _info[peer]
		if inf["match"] != null and now - int(inf["last_ms"]) > TIMEOUT_MS:
			_log("timeout %s" % _addr(peer))
			peer.peer_disconnect()
			_on_disconnect(peer)


func _peer_of(m: ServerMatch, p: int) -> ENetPacketPeer:
	for peer in _info:
		if _info[peer]["match"] == m and _info[peer]["player"] == p:
			return peer
	return null


func _send(peer: ENetPacketPeer, pkt: PackedByteArray, ch := NetProtocol.CH_CONTROL,
		flags := ENetPacketPeer.FLAG_RELIABLE) -> void:
	if peer.get_state() == ENetPacketPeer.STATE_CONNECTED:  # it may have left this very moment
		peer.send(ch, pkt, flags)


func _addr(peer: ENetPacketPeer) -> String:
	if _info.has(peer):
		return _info[peer]["addr"]
	return "#?"


func _log(line: String) -> void:
	print("[%s] %s" % [Time.get_datetime_string_from_system(), line])
