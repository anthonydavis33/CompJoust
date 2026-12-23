class_name RiderState
extends RefCounted
## One rider. Plain integers only; order in write_to/read_from is the snapshot format.
## Event ticks (ev_*): the tick on which the event last happened (-1 = never). Rendering
## and audio read these to trigger effects; they never feed back into rules.

const FIELD_COUNT := 51

var x := 0  ## centre, subpixels
var y := 0  ## centre, subpixels
var vx := 0
var vy := 0
var facing := 1  ## -1 left, +1 right
var lives := 3  ## 3 = armor intact, 2 = helmet only, 1 = bare, 0 = round lost
var invuln := 0  ## ticks remaining
var dash_ticks := 0  ## ticks of dash remaining
var dash_dir := 0  ## -1 / +1
var dash_cd := 0  ## ticks until a dash is allowed
var grounded := 0  ## 1 if standing on ground or a ledge after this tick
var hand_timer := 0  ## ticks inside the hand's reach (it grabs at hand_delay); < 0: just escaped, it can't grab again yet
var ev_flap := -1
var ev_dash := -1
var ev_ceiling := -1
var ev_hit := -1
var ev_lava := -1
var ev_grab := -1
var ev_respawn := -1
var death_x := 0  ## x where the last lava touch / hand grab happened (for effects)
var dazed := 0  ## 1 = dazed off the ceiling until landing: no control, loses every clash with an undazed rider
var grabbed := 0  ## 1 = held by the hand: pulled down, weak flaps, loses every clash
var grab_side := 0  ## which side the hand reached in from (-1 left, +1 right): visual only
var grab_y := 0  ## rider y where the hand caught them: climbing grab_escape above it breaks free
var weapon := 0  ## SimStep.WEAPON_*: lance, axe or sword (from the match's kit)
var ability := 0  ## SimStep.ABILITY_*: blink, shrink or shield (from the match's kit)
var dash_vy := 0  ## -1 up, +1 down, 0 level: the current/last dash's tilt (45 degrees)
var atk := 0  ## ticks left of the weapon's special window: the axe's swing arc, the sword's parry
var stun := 0  ## ticks of stagger after being parried: no dash or ability, loses every clash
var ab_cd := 0  ## ticks until the ability can be used again
var ab_ticks := 0  ## ticks left of an active shrink or shield
var speed := 0  ## ticks left of the speed-boost pickup
var ward := 0  ## ticks left of the temporary-shield pickup (absorbs one hit)
var ev_ability := -1
var ev_parry := -1  ## this rider parried
var ev_block := -1  ## this rider's shield blocked a hit
var ev_pickup := -1
var pickup_kind := 0  ## last pickup: SimStep.ITEM_*
var ev_ward := -1  ## this rider's temporary shield absorbed a hit
var blink_x := 0  ## where the last blink started (for effects)
var blink_y := 0
var ev_noswing := -1  ## this rider (axe / sword) would have won a clash but wasn't swinging: a bounce (sim v10)
var disc := 0  ## chakram: SimStep.DISC_*: in hand, winding up, flying out, coming back
var disc_t := 0  ## ticks into this throw (from the swipe)
var disc_x := 0  ## the flying chakram's centre
var disc_y := 0
var disc_dir := 0  ## the throw's side: -1 / +1
var disc_vy := 0  ## the throw's tilt: -1 up, +1 down, 0 level
var disc_spent := 0  ## 1 = it has hit or been knocked away: harmless until caught
var ev_catch := -1
var ev_knock := -1  ## this rider's chakram was knocked away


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
	a.append(weapon)
	a.append(ability)
	a.append(dash_vy)
	a.append(atk)
	a.append(stun)
	a.append(ab_cd)
	a.append(ab_ticks)
	a.append(speed)
	a.append(ward)
	a.append(ev_ability)
	a.append(ev_parry)
	a.append(ev_block)
	a.append(ev_pickup)
	a.append(pickup_kind)
	a.append(ev_ward)
	a.append(blink_x)
	a.append(blink_y)
	a.append(ev_noswing)
	a.append(disc)
	a.append(disc_t)
	a.append(disc_x)
	a.append(disc_y)
	a.append(disc_dir)
	a.append(disc_vy)
	a.append(disc_spent)
	a.append(ev_catch)
	a.append(ev_knock)


## Returns the offset just past this rider's fields.
func read_from(a: PackedInt64Array, o: int) -> int:
	x = a[o + 0]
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
	weapon = a[o + 24]
	ability = a[o + 25]
	dash_vy = a[o + 26]
	atk = a[o + 27]
	stun = a[o + 28]
	ab_cd = a[o + 29]
	ab_ticks = a[o + 30]
	speed = a[o + 31]
	ward = a[o + 32]
	ev_ability = a[o + 33]
	ev_parry = a[o + 34]
	ev_block = a[o + 35]
	ev_pickup = a[o + 36]
	pickup_kind = a[o + 37]
	ev_ward = a[o + 38]
	blink_x = a[o + 39]
	blink_y = a[o + 40]
	ev_noswing = a[o + 41]
	disc = a[o + 42]
	disc_t = a[o + 43]
	disc_x = a[o + 44]
	disc_y = a[o + 45]
	disc_dir = a[o + 46]
	disc_vy = a[o + 47]
	disc_spent = a[o + 48]
	ev_catch = a[o + 49]
	ev_knock = a[o + 50]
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
	weapon = o.weapon
	ability = o.ability
	dash_vy = o.dash_vy
	atk = o.atk
	stun = o.stun
	ab_cd = o.ab_cd
	ab_ticks = o.ab_ticks
	speed = o.speed
	ward = o.ward
	ev_ability = o.ev_ability
	ev_parry = o.ev_parry
	ev_block = o.ev_block
	ev_pickup = o.ev_pickup
	pickup_kind = o.pickup_kind
	ev_ward = o.ev_ward
	blink_x = o.blink_x
	blink_y = o.blink_y
	ev_noswing = o.ev_noswing
	disc = o.disc
	disc_t = o.disc_t
	disc_x = o.disc_x
	disc_y = o.disc_y
	disc_dir = o.disc_dir
	disc_vy = o.disc_vy
	disc_spent = o.disc_spent
	ev_catch = o.ev_catch
	ev_knock = o.ev_knock
