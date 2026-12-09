class_name RiderSkin
extends Resource
## Visual-only skin: one texture per visual state, plus separate armor and helmet
## layers. Hitboxes never come from here (see SimTunables.rider_w / rider_h).
## Textures should be centred on the rider's hitbox centre and face right; the view
## flips them for left-facing riders. Missing textures fall back to placeholders.
##
## Visual states: "ground", "flap", "rise", "fall", "dash", "hit", "dead".
## Readability rule: every skin keeps the default silhouette and a lance line at
## least as visible as the default (white core, dark outline).

@export var states: Dictionary = {}  ## String -> Texture2D
@export var armor: Texture2D
@export var helmet: Texture2D


func has_state(state_name: String) -> bool:
	return states.get(state_name) is Texture2D
