class_name UiStyle
extends RefCounted
## The menus' look: one app-wide Theme (dark navy panels, gold highlights, outlined text)
## and a few helpers for the home screen's special buttons. Code-built, like the rest of the UI.

const NAVY := Color(0.07, 0.08, 0.16)
const PANEL := Color(0.10, 0.11, 0.21, 0.92)
const EDGE := Color(0.32, 0.36, 0.58)
const GOLD := Color(1.0, 0.78, 0.25)
const GOLD_DARK := Color(0.62, 0.38, 0.06)
const TEXT := Color(0.94, 0.95, 1.0)
const MUTED := Color(0.62, 0.66, 0.80)


static func box(bg: Color, border: Color, bw := 2, radius := 5) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = border
	s.set_border_width_all(bw)
	s.set_corner_radius_all(radius)
	s.content_margin_left = 8
	s.content_margin_right = 8
	s.content_margin_top = 3
	s.content_margin_bottom = 3
	return s


static var _theme: Theme


## The shared app theme (built once).
static func theme() -> Theme:
	if _theme == null:
		_theme = make_theme()
	return _theme


static func make_theme() -> Theme:
	var th := Theme.new()
	th.default_font_size = 13
	th.set_stylebox("normal", "Button", box(PANEL, EDGE))
	th.set_stylebox("hover", "Button", box(Color(0.15, 0.17, 0.30), EDGE.lightened(0.25)))
	th.set_stylebox("pressed", "Button", box(Color(0.20, 0.16, 0.08), GOLD))
	th.set_stylebox("disabled", "Button", box(Color(0.08, 0.08, 0.12, 0.8), Color(0.22, 0.22, 0.30)))
	th.set_stylebox("focus", "Button", StyleBoxEmpty.new())
	th.set_color("font_color", "Button", TEXT)
	th.set_color("font_hover_color", "Button", Color(1, 1, 1))
	th.set_color("font_pressed_color", "Button", GOLD)
	th.set_color("font_disabled_color", "Button", Color(0.45, 0.46, 0.55))
	th.set_constant("outline_size", "Button", 3)
	th.set_color("font_outline_color", "Button", Color(0, 0, 0, 0.85))
	th.set_constant("outline_size", "Label", 3)
	th.set_color("font_outline_color", "Label", Color(0, 0, 0, 0.8))
	th.set_color("font_color", "Label", TEXT)
	th.set_stylebox("normal", "LineEdit", box(NAVY, EDGE))
	th.set_stylebox("focus", "LineEdit", box(NAVY, GOLD))
	th.set_stylebox("normal", "OptionButton", box(PANEL, EDGE))
	th.set_stylebox("hover", "OptionButton", box(Color(0.15, 0.17, 0.30), EDGE.lightened(0.25)))
	th.set_stylebox("pressed", "OptionButton", box(Color(0.20, 0.16, 0.08), GOLD))
	th.set_stylebox("panel", "PanelContainer", box(PANEL, EDGE))
	return th


## A selectable chip (mode, difficulty): gold edge and text when selected.
static func chip(b: Button, selected: bool) -> void:
	var on := box(Color(0.22, 0.17, 0.06, 0.95), GOLD, 2)
	b.add_theme_stylebox_override("normal", on if selected else box(PANEL, EDGE))
	b.add_theme_stylebox_override("hover", on if selected else box(Color(0.15, 0.17, 0.30), EDGE.lightened(0.25)))
	b.add_theme_color_override("font_color", GOLD if selected else TEXT)
	b.add_theme_color_override("font_hover_color", GOLD if selected else Color(1, 1, 1))


## The big call-to-action button (PLAY).
static func hero_button(b: Button) -> void:
	var n := box(Color(0.95, 0.62, 0.12), Color(1.0, 0.90, 0.55), 3, 7)
	n.shadow_color = Color(0, 0, 0, 0.5)
	n.shadow_size = 4
	n.shadow_offset = Vector2(0, 3)
	var h := n.duplicate() as StyleBoxFlat
	h.bg_color = Color(1.0, 0.72, 0.22)
	var p := n.duplicate() as StyleBoxFlat
	p.bg_color = GOLD_DARK
	p.shadow_size = 1
	b.add_theme_stylebox_override("normal", n)
	b.add_theme_stylebox_override("hover", h)
	b.add_theme_stylebox_override("pressed", p)
	b.add_theme_stylebox_override("disabled", box(Color(0.3, 0.28, 0.25), Color(0.4, 0.38, 0.35), 3, 7))
	b.add_theme_font_size_override("font_size", 26)
	b.add_theme_color_override("font_color", Color(1, 1, 1))
	b.add_theme_color_override("font_hover_color", Color(1, 1, 1))
	b.add_theme_color_override("font_pressed_color", Color(1, 0.95, 0.8))
	b.add_theme_constant_override("outline_size", 6)
	b.add_theme_color_override("font_outline_color", Color(0.35, 0.16, 0.0))


## A tab in the bottom bar.
static func tab(b: Button, selected: bool) -> void:
	var base := box(Color(0.06, 0.07, 0.13, 0.96), Color(0.18, 0.20, 0.34), 1, 0)
	var sel := box(Color(0.14, 0.13, 0.22, 0.98), GOLD, 0, 0)
	sel.border_width_top = 3
	b.add_theme_stylebox_override("normal", sel if selected else base)
	b.add_theme_stylebox_override("hover", sel if selected else box(Color(0.10, 0.11, 0.20, 0.98), Color(0.25, 0.27, 0.42), 1, 0))
	b.add_theme_stylebox_override("pressed", sel)
	b.add_theme_color_override("font_color", GOLD if selected else MUTED)
	b.add_theme_font_size_override("font_size", 13)
