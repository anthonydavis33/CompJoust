class_name NetSim
extends RefCounted
## Network condition simulator: holds packets back to add latency and jitter, and drops
## some unreliable ones. Applied by NetClient on BOTH directions, so the added round trip
## is about 2 x latency_ms on top of the real network.
##
## Reliable (control) packets are never dropped and keep their order, because ENet's
## reliability sits underneath this layer and can't resend what we throw away.

var latency_ms := 0
var jitter_ms := 0
var loss_pct := 0.0

var _queue: Array = []  ## [release_ms, payload, channel, reliable]
var _last_reliable_ms := 0
var _rng := RandomNumberGenerator.new()


func enabled() -> bool:
	return latency_ms > 0 or jitter_ms > 0 or loss_pct > 0.0


func describe() -> String:
	if not enabled():
		return "off"
	return "+%d ms ±%d, %.0f%% loss (each way)" % [latency_ms, jitter_ms, loss_pct]


## Queue a packet. Returns false if it was dropped.
func push(payload: PackedByteArray, channel: int, reliable: bool, now_ms: int) -> bool:
	if not reliable and loss_pct > 0.0 and _rng.randf() * 100.0 < loss_pct:
		return false
	var t := now_ms + latency_ms + (_rng.randi_range(-jitter_ms, jitter_ms) if jitter_ms > 0 else 0)
	t = maxi(t, now_ms)
	if reliable:
		t = maxi(t, _last_reliable_ms)
		_last_reliable_ms = t
	_queue.append([t, payload, channel, reliable])
	return true


## Packets whose time has come, in release order: [[payload, channel, reliable], ...]
func pop_ready(now_ms: int) -> Array:
	if _queue.is_empty():
		return []
	_queue.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var out: Array = []
	while not _queue.is_empty() and _queue[0][0] <= now_ms:
		var q: Array = _queue.pop_front()
		out.append([q[1], q[2], q[3]])
	return out
