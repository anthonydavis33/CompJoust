class_name GuildBanner
extends Control
## A guild's banner, drawn in code: a cloth in two colours with a pattern and a pixel symbol.
## The server stores four numbers (backend/fwso.js `banner`), so only ever add to the ends of these lists
## (at most 64 of each). Some need a guild level: LOCKS, and the server's BANNER_LEVELS.

const COLORS: Array[Color] = [Color("b3261e"), Color("e07a1f"), Color("f2c230"), Color("4c9a3f"), Color("1f7a78"), Color("2f6fd0"),
	Color("2b2f77"), Color("7a3fb0"), Color("d0569c"), Color("f0f0f5"), Color("6d7385"), Color("1a1c26")]
const PATTERNS := ["Plain", "Halves", "Stripe", "Cross", "Checks", "Slant", "Chevron"]
const LOCKS := {"symbol": {12: 2, 13: 4, 14: 6, 15: 7, 16: 10, 17: 12, 18: 15}, "pattern": {5: 5, 6: 8}}
const POLES: Array[Color] = [Color("8a5a2b"), Color("c9d3e6"), Color("ffcf40")]  ## wood; silver from level 5, gold from 10
## Drawn as cells, or taken from the game's own art.
const SYMBOLS := [
	["Swords",
		"##..............##",
		"###............###",
		".###..........###.",
		"..###........###..",
		"...###......###...",
		"....###....###....",
		".....###..###.....",
		"......#..###......",
		"........###.......",
		".#.....###......#.",
		"..#...###..#...#..",
		"..##.###..###.##..",
		"...##.#....#.##...",
		"....##......##....",
		"..##.##....##.##..",
		".###..#....#..###.",
		"###............###",
		"##..............##"],
	["Crown", "..........", "#...##...#", "##..##..##", "##.####.##", "##########", "##########", "##########", "..........", "##########", ".........."],
	["Shield", "##########", "####..####", "####..####", "#........#", "#........#", "####..####", "####..####", ".###..###.", "..######..", "....##...."],
	["Star", "....##....", "....##....", "...####...", "##########", ".########.", "..######..", "..######..", ".###..###.", ".##....##.", "#........#"],
	["Moon", "...####...", ".####.....", ".###......", "###.......", "###.......", "###.......", "###......#", ".###....##", ".########.", "...####..."],
	["Sun", "#...##...#", ".#..##..#.", "...####...", "..######..", "##########", "##########", "..######..", "...####...", ".#..##..#.", "#...##...#"],
	["Heart", ".##....##.", "####..####", "##########", "##########", "##########", ".########.", "..######..", "...####...", "....##....", ".........."],
	["Skull", "..######..", ".########.", "##########", "##..##..##", "##..##..##", "####..####", ".########.", "..#.##.#..", "..#.##.#..", ".........."],
	["Tower", "##..##..##", "##########", ".########.", "..######..", "..######..", "..######..", "..##..##..", "..##..##..", ".###..###.", ".###..###."],
	["Bat", "#........#", "##......##", "###.##.###", "##########", "##########", "##########", ".########.", ".#.####.#.", "....##....", ".........."],
	["Fire", "....#.....", "....##....", "...###..#.", ".#.####.#.", ".########.", "##########", "####.#####", "###...####", ".##...###.", "..##.###.."],
	["Lance",
		"....#.............",
		"....#.............",
		"...###............",
		"...###............",
		"..#####...........",
		"..#####...........",
		".#######..........",
		"...###............",
		"...###.###########",
		"...###.#########..",
		"...###.#######....",
		"...###.#########..",
		"...###.###########",
		"...###............",
		"...###............",
		"...###............",
		"...###............",
		"...###............"],
	["Axe", "res://art/cosmetics/axe/iron/axe.png"],
	["Chakram", "res://art/cosmetics/chakram/iron/chakram.png"],
	["Great Helm", "res://art/cosmetics/helmet/great_helm/helmet.png"],
	["Warhorse", "res://art/cosmetics/mount/warhorse/body.png"],
	["Dragon", "res://art/cosmetics/mount/baby_dragon/body.png"],
	["Griffin", "res://art/cosmetics/mount/griffin/body.png"],
	["Void Worm", "res://art/cosmetics/mount/void_worm/body.png"],
]

static var _art := {}  ## path -> [texture, the part of it that isn't empty]. Held here: a drawn texture nobody holds turns white

var banner := {"symbol": 0, "pattern": 0, "a": 0, "b": 2}


static func make(b: Dictionary, w := 40.0) -> GuildBanner:
	var g := GuildBanner.new()
	g.banner = b
	g.custom_minimum_size = Vector2(w, w * 1.3)
	g.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return g


## Whether a guild of this level may use it.
static func unlocked(part: String, i: int, level: int) -> bool:
	return int(LOCKS.get(part, {}).get(i, 1)) <= level


func _draw() -> void:
	paint(self, banner, Vector2.ZERO, custom_minimum_size.x)


## Draws banner `d` on `ci`, `w` wide, its top left at `o`.
static func paint(ci: CanvasItem, d: Dictionary, o: Vector2, w: float, alpha := 1.0) -> void:
	var s := Vector2(w, w * 1.3)
	var a := COLORS[clampi(int(d.get("a", 0)), 0, COLORS.size() - 1)]
	a.a = alpha
	var b := COLORS[clampi(int(d.get("b", 0)), 0, COLORS.size() - 1)]
	b.a = alpha
	var tail := s.y * 0.84  # the cloth ends in two points
	ci.draw_rect(Rect2(o.x + 0, o.y + 0, s.x, tail), a)
	match int(d.get("pattern", 0)):
		1: ci.draw_rect(Rect2(o.x + s.x / 2, o.y + 0, s.x / 2, tail), b)
		2: ci.draw_rect(Rect2(o.x + 0, o.y + s.y * 0.26, s.x, s.y * 0.34), b)
		3:
			ci.draw_rect(Rect2(o.x + s.x * 0.36, o.y + 0, s.x * 0.28, tail), b)
			ci.draw_rect(Rect2(o.x + 0, o.y + s.y * 0.29, s.x, s.y * 0.24), b)
		4:
			for i in 8:
				if (i % 2 + i / 2) % 2 == 1:
					ci.draw_rect(Rect2(o.x + s.x / 2 * (i % 2), o.y + tail / 4 * (i / 2), s.x / 2, tail / 4), b)
		5: ci.draw_colored_polygon(PackedVector2Array([o + Vector2(s.x, 0), o + Vector2(s.x, tail), o + Vector2(0, tail)]), b)
		6:
			for i in 2:
				var y: float = tail * (0.12 + 0.44 * i)
				ci.draw_colored_polygon(PackedVector2Array([o + Vector2(0, y), o + Vector2(s.x / 2, y + tail * 0.2), o + Vector2(s.x, y),
					o + Vector2(s.x, y + tail * 0.2), o + Vector2(s.x / 2, y + tail * 0.4), o + Vector2(0, y + tail * 0.2)]), b)
	var split := int(d.get("pattern", 0)) in [1, 4]
	ci.draw_colored_polygon(PackedVector2Array([o + Vector2(0, tail), o + Vector2(s.x / 2, tail), o + Vector2(0, s.y)]), b if int(d.get("pattern", 0)) == 5 else a)
	ci.draw_colored_polygon(PackedVector2Array([o + Vector2(s.x / 2, tail), o + Vector2(s.x, tail), o + Vector2(s.x, s.y)]), b if split or int(d.get("pattern", 0)) == 5 else a)
	# White or black, whichever stands out, with an outline in the other, so any two colours work.
	var under := a.lerp(b, 0.5) if int(d.get("pattern", 0)) > 0 else a
	var ink := Color.WHITE if under.get_luminance() < 0.55 else Color("14151f")
	var edge := Color("14151f") if ink == Color.WHITE else Color.WHITE
	ink.a = alpha
	edge.a = alpha
	var pole := POLES[clampi(int(d.get("trim", 0)), 0, POLES.size() - 1)]
	pole.a = alpha
	ci.draw_rect(Rect2(o.x - 1, o.y - 2, s.x + 2, 3), pole)
	var rows: Array = SYMBOLS[clampi(int(d.get("symbol", 0)), 0, SYMBOLS.size() - 1)]
	if rows.size() == 2:
		_paint_art(ci, rows[1], o + Vector2(s.x / 2, s.y * 0.42), s.x * 0.84, alpha)
		return
	var cells := rows.size() - 1  # symbols are square; the newer ones have finer pixels
	var px := s.x * 0.74 / cells if cells > 10 else s.x * 0.07
	var at := o + Vector2(s.x / 2 - cells * px / 2, s.y * 0.42 - cells * px / 2)
	var rim := s.x * 0.042
	for pass_no in 2:
		for y in cells:
			for x in cells:
				if rows[y + 1][x] == "#":
					var r := Rect2(at + Vector2(x, y) * px, Vector2(px, px))
					ci.draw_rect(r.grow(rim) if pass_no == 0 else r.grow(0.1), edge if pass_no == 0 else ink)


## A picture from the game, as large as fits in a square of `size` around `mid`.
static func _paint_art(ci: CanvasItem, path: String, mid: Vector2, size: float, alpha: float) -> void:
	if not _art.has(path):
		var tex: Texture2D = load(path)
		_art[path] = [tex, Rect2(tex.get_image().get_used_rect())]
	var part: Rect2 = _art[path][1]
	var fit := part.size * minf(size / part.size.x, size / part.size.y)
	ci.draw_texture_rect_region(_art[path][0], Rect2(mid - fit / 2, fit), part, Color(1, 1, 1, alpha))
