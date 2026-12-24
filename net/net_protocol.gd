class_name NetProtocol
extends RefCounted
## Wire format shared by the client and the headless server (ENet over UDP).
##
## Channel 0 (reliable, ordered): control messages = [type u8] + var_to_bytes(Dictionary).
## Channel 1 (unreliable): input packets, compact binary, sent every tick with redundancy
## (every input the other side hasn't acknowledged yet), so a lost packet costs nothing.
##
## Every input packet carries [u8 tag] = match_id & 255 after the type: packets still in
## flight from the previous match (after a rematch) are dropped instead of corrupting the
## acknowledgements of the new one.
##
##   C->S INPUT  [type][tag][u32 local_tick][u32 remote_have][u32 start][u8 n][n bytes]
##               remote_have = opponent inputs I hold contiguously (ticks 0..remote_have-1)
##               start/n     = my inputs for ticks start..start+n-1
##   S->C REMOTE [type][tag][u32 you_acked][u32 opp_tick][u32 start][u8 n][n bytes]
##               you_acked   = your inputs the server holds contiguously
##               opp_tick    = opponent's latest reported sim tick (for time sync)
##               start/n     = opponent inputs for ticks start..start+n-1

const PROTOCOL := 3  ## 2: leavers play on as NONE inputs, rematch. 3: 7-bit inputs, kits (sim v8)
const DEFAULT_PORT := 7777
const CHANNELS := 2
const CH_CONTROL := 0
const CH_INPUT := 1
const MAX_INPUTS_PER_PACKET := 64

## Finding a server without typing an address (see ServerFinder):
## 1. LAN: every server broadcasts a small beacon to UDP DISCOVERY_PORT twice a second;
##    a client listens for one for LAN_WAIT_MS and joins the server that sent it.
## 2. Internet: otherwise it joins PUBLIC_SERVER ("host" or "host:port"), the address
##    built into the app (README "Online play" step 3).
const DISCOVERY_PORT := 7778
const BEACON_MS := 500
const LAN_WAIT_MS := 1200
const PUBLIC_SERVER := "69.55.49.216"  ## DigitalOcean NYC1 droplet (tools/server/setup_vps.sh)
const _BEACON_TAG := "CJSRV"

# Control (reliable)
const HELLO := 1  ## C->S {protocol, sim_version, name, loadout, arena, kit}, or with an account {protocol, sim_version, ticket}
const WAITING := 2  ## S->C {} - queued, waiting for an opponent
const START := 3  ## S->C {player, seed, tunables, opponent_loadout, opponent_name, opponent_tag, tag, arena, match_id}
const HASH := 6  ## C->S {tick, hash} - confirmed-state checkpoint
const RESULT := 7  ## S->C {result, tick, hash, reason} - authoritative
const DESYNC := 8  ## S->C {tick, player, expected, got}
const OPPONENT_LEFT := 9  ## S->C {in_match, tick} - mid-match: their inputs are NONE from tick on; after: no rematch
const REJECT := 10  ## S->C {reason}
const REMATCH := 11  ## C->S {} - after a match: play the same opponent again
const REMATCH_OFFER := 12  ## S->C {} - the opponent asked for a rematch
const SAY := 13  ## both ways {id}: a ready-made phrase (Phrases). Older builds ignore it.
# Inputs (unreliable)
const INPUT := 4
const REMOTE := 5


static func control(type: int, data: Dictionary = {}) -> PackedByteArray:
	var out := PackedByteArray([type])
	out.append_array(var_to_bytes(data))
	return out


## [type, Dictionary] for a control packet, or [type, null] if it doesn't decode.
static func parse_control(pkt: PackedByteArray) -> Array:
	if pkt.is_empty():
		return [0, null]
	var data: Variant = bytes_to_var(pkt.slice(1)) if pkt.size() > 1 else {}
	return [pkt[0], data if data is Dictionary else null]


static func input_packet(type: int, match_id: int, a: int, b: int, start: int, inputs: PackedByteArray) -> PackedByteArray:
	var n := mini(inputs.size(), MAX_INPUTS_PER_PACKET)
	var out := PackedByteArray()
	out.resize(15 + n)
	out[0] = type
	out[1] = match_id & 0xFF
	out.encode_u32(2, a)
	out.encode_u32(6, b)
	out.encode_u32(10, start)
	out[14] = n
	for i in n:
		out[15 + i] = inputs[i] & SimInput.MASK
	return out


## {type, tag, a, b, start, inputs} or {} if malformed.
static func parse_input_packet(pkt: PackedByteArray) -> Dictionary:
	if pkt.size() < 15:
		return {}
	var n: int = pkt[14]
	if pkt.size() < 15 + n:
		return {}
	return {"type": pkt[0], "tag": pkt[1], "a": pkt.decode_u32(2), "b": pkt.decode_u32(6),
		"start": pkt.decode_u32(10), "inputs": pkt.slice(15, 15 + n)}


## LAN beacon: "CJSRV <protocol> <sim_version> <port>".
static func beacon(port: int) -> PackedByteArray:
	return ("%s %d %d %d" % [_BEACON_TAG, PROTOCOL, SimConst.SIM_VERSION, port]).to_utf8_buffer()


## The game port a beacon announces, or -1 if it isn't one of ours or is another version.
static func parse_beacon(pkt: PackedByteArray) -> int:
	var parts := pkt.get_string_from_utf8().split(" ")
	if parts.size() != 4 or parts[0] != _BEACON_TAG:
		return -1
	if int(parts[1]) != PROTOCOL or int(parts[2]) != SimConst.SIM_VERSION:
		return -1
	return int(parts[3])
