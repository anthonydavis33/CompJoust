class_name RiderState
extends RefCounted
## One rider. Plain integers only; order in write_to/read_from is the snapshot format.

const FIELD_COUNT := 24

var x := 0  ## centre, subpixels
var y := 0  ## centre, subpixels
var vx := 0
var vy := 0
var facing := 1  ## -1 left, +1 right
var lives := 3  ## 3 = armor intact, 2 = helmet only, 1 = bare, 0 = round lost
var invuln := 0  ## ticks remaining
var dash_ticks := 0  ## ticks of dash remaining
var dash_dir := 0
var dash_cd := 0  ## ticks until a dash is allowed
var grounded := 0  ## 1 if standing on ground or a ledge after this tick
var hand_timer := 0  ## ticks inside the hand's reach (it grabs at hand_delay); < 0: just escaped, it can't grab again yet
var grabbed := 0  ## 1 = held by the hand: pulled down, weak flaps, loses every clash
var grab_side := 0  ## which side the hand reached in from (-1 left, +1 right): visual only
var grab_y := 0  ## rider y where the hand caught them: climbing grab_escape above it breaks free
# Event ticks: the tick on which the event last happened (-1 = never).
# Rendering and audio read these to trigger effects; they never feed back into rules.
var ev_flap := -1
var ev_dash := -1
var ev_ceiling := -1
var ev_hit := -1
var ev_lava := -1
var ev_grab := -1
var ev_respawn := -1
var death_x := 0  ## x where the last lava touch / hand grab happened (for effects)
var dazed := 0  ## 1 = dazed off the ceiling until landing: no control, loses every clash with an undazed rider


func write_to(a: PackedInt64Array) -> void:
	a.append(x)
	a.append(y)
	a.append(vx)
	a.append(vy)
	a.append(facing)
	a.append(lives)
	a.append(invuln)
	a.append(dash_ticks)
	a.append(dash_dir)
	a.append(dash_cd)
	a.append(grounded)
	a.append(hand_timer)
	a.append(ev_flap)
	a.append(ev_dash)
	a.append(ev_ceiling)
	a.append(ev_hit)
	a.append(ev_lava)
	a.append(ev_grab)
	a.append(ev_respawn)
	a.append(death_x)
	a.append(dazed)
	a.append(grabbed)
	a.append(grab_side)
	a.append(grab_y)


## Returns the offset just past this rider's fields.
func read_from(a: PackedInt64Array, o: int) -> int:
	x = a[o]
	y = a[o + 1]
	vx = a[o + 2]
	vy = a[o + 3]
	facing = a[o + 4]
	lives = a[o + 5]
	invuln = a[o + 6]
	dash_ticks = a[o + 7]
	dash_dir = a[o + 8]
	dash_cd = a[o + 9]
	grounded = a[o + 10]
	hand_timer = a[o + 11]
	ev_flap = a[o + 12]
	ev_dash = a[o + 13]
	ev_ceiling = a[o + 14]
	ev_hit = a[o + 15]
	ev_lava = a[o + 16]
	ev_grab = a[o + 17]
	ev_respawn = a[o + 18]
	death_x = a[o + 19]
	dazed = a[o + 20]
	grabbed = a[o + 21]
	grab_side = a[o + 22]
	grab_y = a[o + 23]
	return o + FIELD_COUNT


func copy_from(o: RiderState) -> void:
	x = o.x
	y = o.y
	vx = o.vx
	vy = o.vy
	facing = o.facing
	lives = o.lives
	invuln = o.invuln
	dash_ticks = o.dash_ticks
	dash_dir = o.dash_dir
	dash_cd = o.dash_cd
	grounded = o.grounded
	hand_timer = o.hand_timer
	ev_flap = o.ev_flap
	ev_dash = o.ev_dash
	ev_ceiling = o.ev_ceiling
	ev_hit = o.ev_hit
	ev_lava = o.ev_lava
	ev_grab = o.ev_grab
	ev_respawn = o.ev_respawn
	death_x = o.death_x
	dazed = o.dazed
	grabbed = o.grabbed
	grab_side = o.grab_side
	grab_y = o.grab_y
