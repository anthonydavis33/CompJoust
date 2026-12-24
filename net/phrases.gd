class_name Phrases
extends RefCounted
## The ready-made phrases and animated emotes players can send each other in a match, and the
## limit that stops spam (one for both). Only a number travels (NetProtocol.SAY). The phone uses the limit to grey
## out its buttons; the server keeps its own, so a changed game can't get around it.
##
## Never reorder or remove any while older builds are out: add new ones at the end of their list.

const LIST := ["Good luck!", "Good game!", "Wow!", "Nice hit!", "So close!", "Oops!"]
const LUCK := 0
const GAME := 1
const WOW := 2
const HIT := 3
const CLOSE := 4
const OOPS := 5

## Emote numbers start here, so both lists can grow. Art: art/emotes/<name>.png (tools/art/make_emotes.py).
const EMOTE := 100
const EMOTES := ["laugh", "cry", "rage", "shock", "banner"]
const LAUGH := 100
const CRY := 101
const RAGE := 102
const SHOCK := 103
const BANNER := 104  ## waves your guild's banner: drawn in code, only for guilds that unlocked it (START's `cheer`)

const GAP_MS := 3000  ## between two phrases from one player
## The server allows a little less, so uneven network delay never drops an honest one.
const SERVER_GAP_MS := 2500
const MOST := 5  ## per player up to the end of a match, and again after it

var gap_ms := GAP_MS
var _said := 0
var _last_ms := -1  ## -1 = nothing said yet


func _init(p_gap_ms := GAP_MS) -> void:
	gap_ms = p_gap_ms


## The match started or ended: the count starts over (the wait between two doesn't).
func new_round() -> void:
	_said = 0


## 1 = just said something .. 0 = ready.
func wait_left(now_ms: int) -> float:
	if _last_ms < 0:
		return 0.0
	return clampf(1.0 - (now_ms - _last_ms) / float(gap_ms), 0.0, 1.0)


func used_up() -> bool:
	return _said >= MOST


## True if a phrase may go out now; counts it.
func take(now_ms: int) -> bool:
	if used_up() or wait_left(now_ms) > 0.0:
		return false
	_said += 1
	_last_ms = now_ms
	return true


static func valid(id: Variant) -> bool:
	return id is int and ((id >= 0 and id < LIST.size()) or is_emote(id))


static func is_emote(id: int) -> bool:
	return id >= EMOTE and id < EMOTE + EMOTES.size()
