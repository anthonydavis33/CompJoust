class_name Cosmetics
extends RefCounted
## Cosmetic catalog + the current loadouts. Visual only: nothing here ever reaches the
## sim, replays or hashes (hitboxes come from SimTunables, the lance tip from the sim).
##
## The catalog is res://art/cosmetics/catalog.json, written by tools/art/gen_cosmetics.py.
## Rider-layer art (mount/rider/chest/helmet/lance/effects) is authored at ART_SCALE game px
## per art px (2 art px per game px); arena art is 1:1. See DESIGN.md "Cosmetics".

const CATALOG_PATH := "res://art/cosmetics/catalog.json"
const LOADOUT_PATH := "user://loadout.cfg"
## Game px per art px for rider layers: exactly 0.5 (crisp, no fractional scaling). The
## template's hitbox is 64 art px (32..96 of the 128 px canvas) = the sim's 32 px hitbox.
const HITBOX_ART_PX := 64.0
const ART_SCALE := 0.5
const CANVAS := 128  ## rider-layer canvas size in art px; its centre is the hitbox centre
## Game px per art px for effect art (trails, hits, deaths, dash ribbons). Effects were made
## for the old rider scale; this keeps their size relative to the 32 px rider unchanged.
const FX_SCALE := 32.0 / 48.0

const RIDER_SLOTS := ["mount", "wings", "rider", "chest", "helmet", "lance", "axe", "chakram", "trail", "dash", "bounce", "hit", "death", "victory", "confetti"]
const ARENA_SLOTS := ["background", "ground", "platform"]
const SLOT_LABELS := {
	"mount": "Mount", "wings": "Wings", "rider": "Rider", "chest": "Chest", "helmet": "Helmet", "lance": "Lance", "axe": "Axe", "sword": "Sword", "chakram": "Chakram",
	"trail": "Move Trail", "dash": "Dash Trail", "bounce": "Bounce FX", "hit": "Hit FX", "death": "Death FX",
	"victory": "Win Aura", "confetti": "Confetti",
	"background": "Background", "ground": "Ground", "platform": "Platforms",
}

static var catalog: Dictionary = {}  ## slot -> Array[Dictionary] (item meta incl. "id", "dir")
static var loadouts: Array[Dictionary] = [{}, {}]  ## per player: slot -> item id
static var arena: Dictionary = {}  ## slot -> item id
static var _tex: Dictionary = {}
static var _loaded := false


static func ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	catalog = {}
	if FileAccess.file_exists(CATALOG_PATH):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(CATALOG_PATH))
		if parsed is Dictionary and parsed.get("slots") is Dictionary:
			catalog = parsed["slots"]
	_load_loadouts()
	_cmdline_loadouts()


static func items(slot: String) -> Array:
	ensure_loaded()
	return catalog.get(slot, [])


static func has_rider_art() -> bool:
	return not items("mount").is_empty() and not items("rider").is_empty()


## The selected item for a player (or the arena when player < 0); falls back to the
## default (first) item; {} when the slot has no art at all.
static func item(player: int, slot: String) -> Dictionary:
	var list := items(slot)
	if list.is_empty():
		return {}
	var sel: Dictionary = arena if player < 0 else loadouts[player]
	var want: String = sel.get(slot, "")
	for it in list:
		if it["id"] == want:
			return it
	return list[_default_index(player, list)]


## P2 defaults to the second variant so the two players look different out of the box.
static func _default_index(player: int, list: Array) -> int:
	return 1 if player == 1 and list.size() > 1 else 0


## Every rider slot resolved to an item id (defaults filled in): what player p looks like.
static func resolved_loadout(player: int) -> Dictionary:
	var d := {}
	for slot in RIDER_SLOTS:
		var it := item(player, slot)
		if not it.is_empty():
			d[slot] = it["id"]
	return d


## A look from an account: unknown items and empty slots become the slot's first item, so an
## opponent sees exactly what the player sees at home.
static func with_defaults(look: Dictionary) -> Dictionary:
	var d := {}
	for slot in RIDER_SLOTS:
		var ids := items(slot).map(func(it: Dictionary) -> String: return it["id"])
		if not ids.is_empty():
			d[slot] = look[slot] if look.get(slot) in ids else ids[0]
	return d


static func select(player: int, slot: String, id: String) -> void:
	if player < 0:
		arena[slot] = id
	else:
		loadouts[player][slot] = id
	save_loadouts()


## Step the selection for a slot by +1/-1, wrapping. Returns the new item.
static func cycle(player: int, slot: String, step: int) -> Dictionary:
	var list := items(slot)
	if list.is_empty():
		return {}
	var cur: Dictionary = item(player, slot)
	var i := list.find(cur)
	var nxt: Dictionary = list[posmod(i + step, list.size())]
	select(player, slot, nxt["id"])
	return nxt


static func tex(it: Dictionary, file: String) -> Texture2D:
	if it.is_empty() or not it.has("dir"):  # procedural items have no files
		return null
	var path: String = it["dir"] + file
	if not _tex.has(path):
		_tex[path] = load(path) if ResourceLoader.exists(path) else null
	return _tex[path]


static func _load_loadouts() -> void:
	var cf := ConfigFile.new()
	if cf.load(LOADOUT_PATH) != OK:
		return
	for p in 2:
		for slot in RIDER_SLOTS:
			var v: String = cf.get_value("p%d" % (p + 1), slot, "")
			if v != "":
				loadouts[p][slot] = v
	for slot in ARENA_SLOTS:
		var v: String = cf.get_value("arena", slot, "")
		if v != "":
			arena[slot] = v


## A random pick for every rider slot (premium included): what a bot wears. Visual only.
static func random_loadout() -> Dictionary:
	ensure_loaded()
	var d := {}
	for slot in RIDER_SLOTS:
		var list := items(slot)
		if not list.is_empty():
			d[slot] = list[randi() % list.size()]["id"]
	return d


## A random background, ground and platform: the arena of a bot match. Visual only.
static func random_arena() -> Dictionary:
	ensure_loaded()
	var d := {}
	for slot in ARENA_SLOTS:
		var list := items(slot)
		if not list.is_empty():
			d[slot] = list[randi() % list.size()]["id"]
	return d


## True when a dev flag (--arena=) fixed the arena for this run.
static func cmdline_arena() -> bool:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--arena="):
			return true
	return false


## True when a dev flag (--p1= / --p2=) fixed player p's loadout for this run.
static func cmdline_fixed(p: int) -> bool:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--p%d=" % (p + 1)):
			return true
	return false


## Dev: `-- --p1=mount:baby_dragon,wings:bat --p2=...` overrides loadouts for this run only
## (never saved), so recordings can show any combination.
static func _cmdline_loadouts() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--arena="):
			for pair in arg.substr(8).split(","):
				if pair.contains(":"):
					arena[pair.get_slice(":", 0)] = pair.get_slice(":", 1)
		for p in 2:
			var key := "--p%d=" % (p + 1)
			if arg.begins_with(key):
				for pair in arg.substr(key.length()).split(","):
					if pair.contains(":"):
						loadouts[p][pair.get_slice(":", 0)] = pair.get_slice(":", 1)


static func save_loadouts() -> void:
	var cf := ConfigFile.new()
	for p in 2:
		for slot in loadouts[p]:
			cf.set_value("p%d" % (p + 1), slot, loadouts[p][slot])
	for slot in arena:
		cf.set_value("arena", slot, arena[slot])
	cf.save(LOADOUT_PATH)


# ---------------------------------------------------------------- effects

## Frame index for an effect `age_ticks` after it started, or -1 once it has finished.
static func fx_frame(it: Dictionary, age_ticks: int) -> int:
	var ms := age_ticks * 1000.0 / 60.0
	var frames: Array = it.get("frames", [])
	for i in frames.size():
		ms -= float(frames[i]["ms"])
		if ms < 0.0:
			return i
	return -1


static func fx_length_ticks(it: Dictionary) -> int:
	var total := 0.0
	for f in it.get("frames", []):
		total += float(f["ms"])
	return int(ceil(total * 60.0 / 1000.0))


## Draw one effect frame on `ci` with its pivot at `at` (game px). Returns false when done.
static func draw_fx(ci: CanvasItem, it: Dictionary, age_ticks: int, at: Vector2, flip := false,
		alpha := 1.0) -> bool:
	if it.is_empty() or age_ticks < 0:
		return false
	var fi := fx_frame(it, age_ticks)
	if fi < 0:
		return false
	var sheet := tex(it, "sheet.png")
	if sheet == null:
		return false
	var r: Array = it["frames"][fi]["rect"]
	var src := Rect2(r[0], r[1], r[2], r[3])
	var piv: Array = it.get("pivot", [r[2] / 2, r[3] / 2])
	var px: float = piv[0]
	if flip:
		px = r[2] - px
	var dst := Rect2(at - Vector2(px, piv[1]) * FX_SCALE, Vector2(r[2], r[3]) * FX_SCALE)
	if flip:
		dst.position.x += dst.size.x
		dst.size.x = -dst.size.x
	ci.draw_texture_rect_region(sheet, dst, src, Color(1, 1, 1, alpha))
	return true
