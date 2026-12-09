class_name ReplayInputSource
extends InputSource

var replay: Replay


func _init(p_replay: Replay) -> void:
	replay = p_replay


func poll(s: MatchState, _t: SimTunables, idx: int) -> int:
	return replay.input_at(s.tick, idx)
