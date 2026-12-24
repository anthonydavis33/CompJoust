class_name GuildBanner
extends Control
## A guild's banner, drawn in code: a cloth in two colours with a pattern and a pixel symbol.
## The server stores four numbers (backend/fwso.js `banner`), so only ever add to the ends of these lists
## (at most 16 of each).

const COLORS: Array[Color] = [Color("b3261e"), Color("e07a1f"), Color("f2c230"), Color("4c9a3f"), Color("1f7a78"), Color("2f6fd0"),
	Color("2b2f77"), Color("7a3fb0"), Color("d0569c"), Color("f0f0f5"), Color("6d7385"), Color("1a1c26")]
const PATTERNS := ["Plain", "Halves", "Stripe", "Cross", "Checks"]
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
]

var banner := {"symbol": 0, "pattern": 0, "a": 0, "b": 2}


static func make(b: Dictionary, w := 40.0) -> GuildBanner:
	var g := GuildBanner.new()
	g.banner = b
	g.custom_minimum_size = Vector2(w, w * 1.3)
	g.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return g


func _draw() -> void:
	var s := custom_minimum_size
	var a := COLORS[clampi(int(banner.get("a", 0)), 0, COLORS.size() - 1)]
	var b := COLORS[clampi(int(banner.get("b", 0)), 0, COLORS.size() - 1)]
	var tail := s.y * 0.84  # the cloth ends in two points
	draw_rect(Rect2(0, 0, s.x, tail), a)
	match int(banner.get("pattern", 0)):
		1: draw_rect(Rect2(s.x / 2, 0, s.x / 2, tail), b)
		2: draw_rect(Rect2(0, s.y * 0.26, s.x, s.y * 0.34), b)
		3:
			draw_rect(Rect2(s.x * 0.36, 0, s.x * 0.28, tail), b)
			draw_rect(Rect2(0, s.y * 0.29, s.x, s.y * 0.24), b)
		4:
			for i in 8:
				if (i % 2 + i / 2) % 2 == 1:
					draw_rect(Rect2(s.x / 2 * (i % 2), tail / 4 * (i / 2), s.x / 2, tail / 4), b)
	var split := int(banner.get("pattern", 0)) in [1, 4]
	draw_colored_polygon(PackedVector2Array([Vector2(0, tail), Vector2(s.x / 2, tail), Vector2(0, s.y)]), a)
	draw_colored_polygon(PackedVector2Array([Vector2(s.x / 2, tail), Vector2(s.x, tail), Vector2(s.x, s.y)]), b if split else a)
	# White or black, whichever stands out, with an outline in the other, so any two colours work.
	var under := a.lerp(b, 0.5) if int(banner.get("pattern", 0)) > 0 else a
	var ink := Color.WHITE if under.get_luminance() < 0.55 else Color("14151f")
	var edge := Color("14151f") if ink == Color.WHITE else Color.WHITE
	var rows: Array = SYMBOLS[clampi(int(banner.get("symbol", 0)), 0, SYMBOLS.size() - 1)]
	var cells := rows.size() - 1  # symbols are square; the newer ones have finer pixels
	var px := s.x * 0.74 / cells if cells > 10 else s.x * 0.07
	var at := Vector2(s.x / 2 - cells * px / 2, s.y * 0.42 - cells * px / 2)
	var rim := s.x * 0.042
	for pass_no in 2:
		for y in cells:
			for x in cells:
				if rows[y + 1][x] == "#":
					var r := Rect2(at + Vector2(x, y) * px, Vector2(px, px))
					draw_rect(r.grow(rim) if pass_no == 0 else r.grow(0.1), edge if pass_no == 0 else ink)
	draw_rect(Rect2(-1, -2, s.x + 2, 3), Color("8a5a2b"))  # the pole
