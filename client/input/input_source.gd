class_name InputSource
extends RefCounted
## Produces one SimInput bitfield per tick for one player. Humans, bots, replays
## and (later) the network all implement this.


func handle_event(_e: InputEvent) -> void:
	pass


func poll(_s: MatchState, _t: SimTunables, _idx: int) -> int:
	return SimInput.NONE


func clear() -> void:
	pass
