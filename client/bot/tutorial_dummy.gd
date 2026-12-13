class_name TutorialDummy
extends InputSource
## The tutorial's opponent: never attacks. It hovers at a low-to-middle height (so it's easy
## to get above) and drifts across the arena, turning round every few seconds, with
## unhurried flaps. Integer-only, deterministic, like the real bots.

const SUB := SimConst.SUB
const HOVER_Y := 240 * SUB  ## centre height it holds (ground is at 328)
const TAP_GAP := 11  ## ticks between flaps at most
const TURN_TICKS := 200  ## changes direction this often

var _next_tap := 0


func poll(s: MatchState, _t: SimTunables, idx: int) -> int:
	var me := s.riders[idx]
	if me.lives <= 0:
		return SimInput.NONE
	var dir := 1 if (s.tick / TURN_TICKS) % 2 == 0 else -1
	if (me.y > HOVER_Y or me.vy > 2 * SUB) and s.tick >= _next_tap:
		_next_tap = s.tick + TAP_GAP
		return SimInput.flap(dir)
	return SimInput.NONE
