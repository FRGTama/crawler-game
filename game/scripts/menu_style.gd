extends RefCounted
## Shared look for the main menu, hero-select lobby and loading screen (main_menu.gd, hero_select.gd).
## Colours and copy follow the approved mockup (claude.ai artifact "Spy mode: menu, lobby and loading").

const BG := Color("120d0a")
const TEXT := Color("efe2c4")
const MUTED := Color("b8a684")
const DIM := Color("a8987c")
const GOLD := Color("e2b866")
const GOLD_LIGHT := Color("e9c27a")
const PANEL := Color(0.063, 0.043, 0.031, 0.88)
const PANEL_BORDER := Color("4d3b2a")
const READY := Color("a6d494")
const READY_BORDER := Color("7fae6e")
const SPY := Color("e0705f")
const DARK_TEXT := Color("1a120c")

## Hero-select copy and colours, same order as player.gd CLASSES.
const HEROES := [
	{"role": "Guardian", "color": Color("5b7fa6"), "color2": Color("9fbbe0"), "ability": "Block and parry",
		"line": "Sword and shield. The only hero who blocks; raise the guard just before a hit to parry and stun."},
	{"role": "Bruiser", "color": Color("a6523d"), "color2": Color("e8937a"), "ability": "Whirlwind · 35 mana",
		"line": "Slow, heavy axe. Three-hit combo of sweep, chop and spin."},
	{"role": "Caster", "color": Color("6b4f9e"), "color2": Color("b9a2ea"), "ability": "Charged missile · 30 mana",
		"line": "Magic missiles. Hold to charge one that explodes on impact; let go too early and it fizzles."},
	{"role": "Skirmisher", "color": Color("3f7a5a"), "color2": Color("86c9a2"), "ability": "Dash · 25 mana",
		"line": "Fast knife slashes. Dashes through enemies, cutting each one, untouchable on the way."},
	{"role": "Marksman", "color": Color("a68a3d"), "color2": Color("e2c779"), "ability": "Volley · 20 mana",
		"line": "Crossbow bolts from range. Fires three in quick succession, then pauses to reload."},
]

## Game modes offered on the main menu.
const MODES := {
	"campaign": {"name": "Campaign", "accent": Color("e2b866"), "tag": "Retake the fallen kingdom together.",
		"desc": "Cross the kingdom map, clear sites and face the final boss.",
		"facts": ["1 to 5 players", "Kingdom map with 3 regions", "Host picks the next site", "Downed heroes can be revived"]},
	"spy": {"name": "Demon King's Spy", "accent": Color("e0705f"), "tag": "One of you serves the Demon King.",
		"desc": "Cross three regions in three levels while a hidden spy works to end the run. Two larger dungeons lead to a short final assault. (Spy tools come later.)",
		"facts": ["3 to 5 players", "One level per region, 3 total", "Heroes: closer camera and limited sight", "Imposter: normal view, no personal fog"]},
	"practice": {"name": "Practice room", "accent": Color("b9a2ea"), "tag": "Endless skeleton waves.",
		"desc": "A test arena for trying heroes, builds and timing. Friends can join.",
		"facts": ["1 to 5 players", "Waves grow every round", "Esc returns to the lobby"]},
}

static var _fonts := {}


static func cinzel(bold := true) -> Font:
	var key := "cinzel%s" % bold
	if not _fonts.has(key):
		var f := FontVariation.new()
		f.base_font = load("res://assets/fonts/Cinzel.ttf")
		f.variation_opentype = {TextServerManager.get_primary_interface().name_to_tag("wght"): 700 if bold else 500}
		_fonts[key] = f
	return _fonts[key]


static func fell() -> Font:
	if not _fonts.has("fell"):
		_fonts["fell"] = load("res://assets/fonts/IMFellEnglish-Italic.ttf")
	return _fonts["fell"]


static func sans(bold := false) -> Font:
	var key := "sans%s" % bold
	if not _fonts.has(key):
		_fonts[key] = load("res://assets/fonts/AlegreyaSans-%s.ttf" % ("Bold" if bold else "Regular"))
	return _fonts[key]


static func label(parent: Node, text: String, font: Font, size: int, color := TEXT) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", font)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	if parent:
		parent.add_child(l)
	return l


static func box(bg: Color, border: Color, width := 1, radius := 6, pad := 16) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = border
	s.set_border_width_all(width)
	s.set_corner_radius_all(radius)
	s.content_margin_left = pad
	s.content_margin_right = pad
	s.content_margin_top = pad
	s.content_margin_bottom = pad
	return s


static func panel(parent: Node) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", box(PANEL, PANEL_BORDER))
	if parent:
		parent.add_child(p)
	return p


## A filled (gold) or outlined button in the mockup's style.
static func button(parent: Node, text: String, filled: bool, size := 20, height := 50) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, height)
	b.add_theme_font_override("font", cinzel(filled))
	b.add_theme_font_size_override("font_size", size)
	var bg := GOLD if filled else Color(0, 0, 0, 0)
	var fg := DARK_TEXT if filled else TEXT
	var border := GOLD if filled else Color("8a6f4a")
	b.add_theme_stylebox_override("normal", box(bg, border, 1, 4, 10))
	b.add_theme_stylebox_override("hover", box(bg.lightened(0.12) if filled else Color(1, 1, 1, 0.06), GOLD_LIGHT, 1, 4, 10))
	b.add_theme_stylebox_override("pressed", box(bg.darkened(0.1) if filled else Color(1, 1, 1, 0.1), GOLD, 1, 4, 10))
	b.add_theme_stylebox_override("disabled", box(Color("2a1f17"), Color("4d3b2a"), 1, 4, 10))
	b.add_theme_stylebox_override("focus", box(Color(0, 0, 0, 0), GOLD_LIGHT, 2, 4, 10))
	for k in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		b.add_theme_color_override(k, fg)
	b.add_theme_color_override("font_disabled_color", DIM)
	if parent:
		parent.add_child(b)
	return b


static func line_edit(parent: Node, placeholder: String, value: String) -> LineEdit:
	var e := LineEdit.new()
	e.placeholder_text = placeholder
	e.text = value
	e.custom_minimum_size = Vector2(0, 44)
	e.add_theme_font_override("font", sans(true))
	e.add_theme_font_size_override("font_size", 18)
	e.add_theme_color_override("font_color", TEXT)
	e.add_theme_stylebox_override("normal", box(Color("0e0a08"), Color("8a6f4a"), 1, 4, 10))
	e.add_theme_stylebox_override("focus", box(Color("0e0a08"), GOLD_LIGHT, 2, 4, 10))
	if parent:
		parent.add_child(e)
	return e


## Rotated-square bullet used for lists (draws itself).
static func diamond(parent: Node, color: Color, size := 8.0) -> Control:
	var d := Control.new()
	d.custom_minimum_size = Vector2(size + 4, size + 4)
	d.draw.connect(func() -> void:
		var c := d.size / 2.0
		var r := size / 1.41
		d.draw_colored_polygon(PackedVector2Array([c + Vector2(0, -r), c + Vector2(r, 0), c + Vector2(0, r), c + Vector2(-r, 0)]), color))
	if parent:
		parent.add_child(d)
	return d


## A row with a diamond and text (mode facts, role goals).
static func fact(parent: Node, text: String, color := GOLD, size := 16) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	diamond(row, color, 7.0).size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var l := label(row, text, sans(), size, Color("e6d7b6"))
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(row)
	return row
