class_name ServerFinder
extends Node
## Finds a match server without the player typing an address (see NetProtocol):
## listens for a LAN beacon, else falls back to the built-in PUBLIC_SERVER.

signal found(host: String, port: int, where: String)  ## where = "lan" or "internet"
signal failed(why: String)

var _udp: PacketPeerUDP = null
var _until := 0


func start() -> void:
	stop()
	_udp = PacketPeerUDP.new()
	_udp.set_broadcast_enabled(true)
	if _udp.bind(NetProtocol.DISCOVERY_PORT) != OK:
		_udp = null  # something else here is already listening (e.g. a second copy on this PC)
		_fallback()
		return
	_until = Time.get_ticks_msec() + NetProtocol.LAN_WAIT_MS


func stop() -> void:
	if _udp != null:
		_udp.close()
	_udp = null


func searching() -> bool:
	return _udp != null


func _process(_delta: float) -> void:
	if _udp == null:
		return
	while _udp.get_available_packet_count() > 0:
		var port := NetProtocol.parse_beacon(_udp.get_packet())
		var host := _udp.get_packet_ip()
		if port > 0 and host != "":
			stop()
			found.emit(host, port, "lan")
			return
	if Time.get_ticks_msec() >= _until:
		stop()
		_fallback()


func _fallback() -> void:
	if NetProtocol.PUBLIC_SERVER == "":
		failed.emit("No server found. Start one on a computer on this Wi-Fi, or add an internet server (see README).")
		return
	var s := NetProtocol.PUBLIC_SERVER
	if s.count(":") == 1:
		found.emit(s.get_slice(":", 0), int(s.get_slice(":", 1)), "internet")
	else:
		found.emit(s, NetProtocol.DEFAULT_PORT, "internet")
