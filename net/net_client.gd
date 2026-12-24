class_name NetClient
extends Node
## Connection to the match server. Owns the ENet host, the network simulator and the
## message decoding; the Game drives the RollbackSession and asks this node to send.
## Lives above the menu/game screens (added to the app root) so it survives screen changes.

signal status_changed(text: String)
signal match_started(info: Dictionary)
signal result_received(res: Dictionary)
signal desync_reported(d: Dictionary)
signal opponent_left(info: Dictionary)  ## {in_match, tick}: see NetProtocol.OPPONENT_LEFT
signal rematch_offered
signal said(id: int)  ## the opponent sent a phrase or an emote (Phrases)
signal waiting  ## queued on the server, looking for an opponent
signal connection_lost(reason: String)

const CONNECT_TIMEOUT_MS := 6000

var sim_out := NetSim.new()  ## applied to packets we send
var sim_in := NetSim.new()  ## applied to packets we receive
var session: RollbackSession = null
var opp_tick := 0  ## opponent's latest reported tick (time sync)
var connected := false
var phrases := Phrases.new()  ## our own limit; like `muted`, it lasts through rematches
var muted := false  ## the player muted this opponent; lasts through rematches
var match_id := 0  ## from START; tags our input packets (see NetProtocol)

var _conn: ENetConnection = null
var _peer: ENetPacketPeer = null
var _hello := {}
var _you_acked := 0  ## how many of our inputs the server holds
var _connect_ms := 0
var _hashes_sent := 0


func join(address: String, port: int, hello: Dictionary) -> void:
	leave()
	muted = false
	phrases = Phrases.new()
	_hello = hello
	_conn = ENetConnection.new()
	var err := _conn.create_host(1, NetProtocol.CHANNELS)
	if err != OK:
		connection_lost.emit("could not create a network host (error %d)" % err)
		return
	_peer = _conn.connect_to_host(address, port, NetProtocol.CHANNELS)
	if _peer == null:
		connection_lost.emit("could not resolve %s" % address)
		_conn = null
		return
	_connect_ms = Time.get_ticks_msec()
	status_changed.emit("Connecting to %s:%d ..." % [address, port])


func leave() -> void:
	if _peer != null:
		_peer.peer_disconnect_now()
	if _conn != null:
		_conn.flush()
		_conn.destroy()
	_conn = null
	_peer = null
	session = null
	connected = false
	_you_acked = 0
	_hashes_sent = 0
	opp_tick = 0


func set_conditions(latency_ms: int, jitter_ms: int, loss_pct: float) -> void:
	for s in [sim_out, sim_in]:
		s.latency_ms = latency_ms
		s.jitter_ms = jitter_ms
		s.loss_pct = loss_pct


## Round trip in ms, including the simulated delay.
func rtt_ms() -> int:
	if _peer == null:
		return 0
	return int(_peer.get_statistic(ENetPacketPeer.PEER_ROUND_TRIP_TIME)) + sim_out.latency_ms + sim_in.latency_ms


func _process(_delta: float) -> void:
	if _conn == null:
		return
	var now := Time.get_ticks_msec()
	if not connected and now - _connect_ms > CONNECT_TIMEOUT_MS:
		var why := "no answer from the server (is it running, and is UDP %d open?)" % _peer.get_remote_port() if _peer else "timeout"
		leave()
		connection_lost.emit(why)
		return
	while _conn != null:
		var ev := _conn.service(0)
		var type: int = ev[0]
		if type == ENetConnection.EVENT_NONE:
			break
		if type == ENetConnection.EVENT_ERROR:
			leave()
			connection_lost.emit("network error")
			return
		match type:
			ENetConnection.EVENT_CONNECT:
				connected = true
				status_changed.emit("Connected. Joining ...")
				_send_now(NetProtocol.control(NetProtocol.HELLO, _hello), NetProtocol.CH_CONTROL, true)
			ENetConnection.EVENT_DISCONNECT:
				var was := connected
				_peer = null  # ENet has already dropped it; disconnecting again errors
				leave()
				connection_lost.emit("disconnected by the server" if was else "could not connect")
				return
			ENetConnection.EVENT_RECEIVE:
				var pkt := _peer.get_packet()
				var ch: int = ev[3]
				if sim_in.enabled():
					sim_in.push(pkt, ch, ch == NetProtocol.CH_CONTROL, now)
				else:
					_handle(pkt, ch)
	if _conn == null:
		return
	for q in sim_in.pop_ready(now):
		_handle(q[0], q[1])
	for q in sim_out.pop_ready(now):
		_send_now(q[0], q[1], q[2])


## After a match: ask the server for a rematch with the same opponent.
func request_rematch() -> void:
	if connected:
		_send(NetProtocol.control(NetProtocol.REMATCH), NetProtocol.CH_CONTROL, true)


func say(id: int) -> void:
	if connected:
		_send(NetProtocol.control(NetProtocol.SAY, {"id": id}), NetProtocol.CH_CONTROL, true)


## Send our unacknowledged inputs (redundantly) plus any new hash checkpoints.
func send_inputs() -> void:
	if session == null or not connected:
		return
	var start := _you_acked
	var mine := session.local_inputs.slice(start, mini(session.local_inputs.size(), start + NetProtocol.MAX_INPUTS_PER_PACKET))
	_send(NetProtocol.input_packet(NetProtocol.INPUT, match_id, session.state.tick, session.remote_inputs.size(), start, mine),
		NetProtocol.CH_INPUT, false)
	while _hashes_sent < session.confirmed_hashes.size():
		var h: Array = session.confirmed_hashes[_hashes_sent]
		_send(NetProtocol.control(NetProtocol.HASH, {"tick": h[0], "hash": h[1]}), NetProtocol.CH_CONTROL, true)
		_hashes_sent += 1


func _handle(pkt: PackedByteArray, ch: int) -> void:
	if ch == NetProtocol.CH_INPUT:
		var d := NetProtocol.parse_input_packet(pkt)
		if d.is_empty() or d["type"] != NetProtocol.REMOTE or session == null or d["tag"] != match_id & 0xFF:
			return
		_you_acked = maxi(_you_acked, d["a"])
		opp_tick = maxi(opp_tick, d["b"])
		session.receive_remote(d["start"], d["inputs"])
		return
	var c := NetProtocol.parse_control(pkt)
	if c[1] == null:
		return
	var data: Dictionary = c[1]
	match c[0]:
		NetProtocol.WAITING:
			waiting.emit()
			status_changed.emit("Searching for an opponent ...")
		NetProtocol.START:
			match_id = int(data.get("match_id", 0))
			_you_acked = 0
			_hashes_sent = 0
			opp_tick = 0
			match_started.emit(data)
		NetProtocol.RESULT:
			result_received.emit(data)
		NetProtocol.DESYNC:
			desync_reported.emit(data)
		NetProtocol.OPPONENT_LEFT:
			opponent_left.emit(data)
		NetProtocol.REMATCH_OFFER:
			rematch_offered.emit()
		NetProtocol.SAY:
			if Phrases.valid(data.get("id")):
				said.emit(data["id"])
		NetProtocol.REJECT:
			var why: String = data.get("reason", "rejected")
			leave()
			connection_lost.emit(why)


func _send(pkt: PackedByteArray, ch: int, reliable: bool) -> void:
	if sim_out.enabled():
		sim_out.push(pkt, ch, reliable, Time.get_ticks_msec())
	else:
		_send_now(pkt, ch, reliable)


func _send_now(pkt: PackedByteArray, ch: int, reliable: bool) -> void:
	if _peer != null:
		_peer.send(ch, pkt, ENetPacketPeer.FLAG_RELIABLE if reliable else 0)
