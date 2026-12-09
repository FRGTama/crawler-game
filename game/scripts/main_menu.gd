extends Control
## Main menu (approved mockup): an arched window over a burning castle with torches and embers, the
## last-played hero turning in front of it, the title, and the modes. Picking a mode opens its card with
## Create lobby / Join lobby. Heroes are picked in the lobby (hero_select.gd), not here.

signal create_requested(mode: String, player_name: String)
signal join_requested(address: String, player_name: String)

const S := preload("res://scripts/menu_style.gd")
const CHARACTER_PREVIEW := preload("res://scripts/character_preview.gd")

const ARCH := Rect2(120, 100, 440, 540)
const FLOOR_Y := 650.0
const TORCHES := [Vector2(66, 170), Vector2(594, 170)]
## Castle silhouette from the mockup (viewBox 372 x 140), drawn along the bottom of the arch.
const CASTLE := [0, 140, 0, 100, 40, 100, 40, 70, 52, 70, 52, 58, 64, 58, 64, 70, 76, 70, 76, 100, 120, 100,
	120, 48, 132, 48, 132, 26, 144, 12, 156, 26, 156, 48, 168, 48, 168, 80, 206, 80, 206, 36, 220, 36, 220, 16,
	234, 2, 248, 16, 248, 36, 262, 36, 262, 100, 300, 100, 300, 72, 314, 72, 314, 60, 328, 60, 328, 72, 342, 72,
	342, 100, 372, 100, 372, 140]

var mode := ""
var status: Label
var name_edit: LineEdit
var address_edit: LineEdit
var _preview: SubViewportContainer
var _nav := {}             # mode -> Button
var _card: PanelContainer
var _card_title: Label
var _card_tag: Label
var _card_desc: Label
var _card_facts: VBoxContainer
var _join_box: VBoxContainer
var _hint: Label
var _t := 0.0
var _arch_poly := PackedVector2Array()
var _arch_cols := PackedColorArray()
var _castle := PackedVector2Array()


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	_build_shapes()
	_preview = CHARACTER_PREVIEW.new()
	_preview.position = Vector2(ARCH.position.x + ARCH.size.x / 2.0 - 200, FLOOR_Y - 400)
	_preview.size = Vector2(400, 400)
	_preview.custom_minimum_size = Vector2(400, 400)
	add_child(_preview)
	show_hero(Net.local_character)

	var title := S.label(self, "CRAWLER", S.cinzel(), 84)
	title.position = Vector2(700, 110)
	var sub := S.label(self, "Reclaim the fallen kingdom", S.fell(), 26, Color("c9b48c"))
	sub.position = Vector2(706, 212)

	var nav := VBoxContainer.new()
	nav.position = Vector2(690, 290)
	nav.custom_minimum_size = Vector2(380, 0)
	nav.add_theme_constant_override("separation", 2)
	add_child(nav)
	_nav["campaign"] = _nav_button(nav, "Campaign", func() -> void: choose("campaign"))
	_nav["spy"] = _nav_button(nav, "Demon King's Spy", func() -> void: choose("spy"), true)
	_nav["practice"] = _nav_button(nav, "Practice room", func() -> void: choose("practice"))
	var settings := _nav_button(nav, "Settings", func() -> void: pass)
	settings.disabled = true
	settings.tooltip_text = "Coming later"
	_nav_button(nav, "Quit", func() -> void: get_tree().quit())

	_hint = S.label(self, "Choose a mode to create or join a lobby.", S.fell(), 22, MUTED_HINT)
	_hint.position = Vector2(1140, 310)
	_hint.custom_minimum_size = Vector2(380, 0)
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

	_card = S.panel(self)
	_card.position = Vector2(1120, 250)
	_card.custom_minimum_size = Vector2(420, 0)
	_card.add_theme_stylebox_override("panel", S.box(Color(0.078, 0.055, 0.04, 0.92), Color("5a4530"), 1, 6, 24))
	_card.visible = false
	var cb := VBoxContainer.new()
	cb.add_theme_constant_override("separation", 12)
	_card.add_child(cb)
	_card_title = S.label(cb, "", S.cinzel(), 30)
	_card_tag = S.label(cb, "", S.fell(), 20, Color("d8c7a3"))
	_card_desc = S.label(cb, "", S.sans(), 17, Color("cdbd9c"))
	_card_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_card_desc.custom_minimum_size = Vector2(370, 0)
	_card_facts = VBoxContainer.new()
	_card_facts.add_theme_constant_override("separation", 4)
	cb.add_child(_card_facts)
	S.label(cb, "Your name", S.sans(true), 14, S.MUTED)
	name_edit = S.line_edit(cb, "Your name", "Player")
	name_edit.max_length = 24
	var create := S.button(cb, "Create lobby", true, 20, 52)
	create.pressed.connect(func() -> void: create_requested.emit(mode, _name()))
	var join_toggle := S.button(cb, "Join lobby", false, 18, 48)
	join_toggle.pressed.connect(func() -> void: _join_box.visible = not _join_box.visible)
	_join_box = VBoxContainer.new()
	_join_box.visible = false
	cb.add_child(_join_box)
	S.label(_join_box, "Host address (their IP; port %d)" % Net.PORT, S.sans(), 14, S.MUTED)
	var jr := HBoxContainer.new()
	jr.add_theme_constant_override("separation", 8)
	_join_box.add_child(jr)
	address_edit = S.line_edit(jr, "127.0.0.1", "127.0.0.1")
	address_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var join := S.button(jr, "Join", true, 17, 44)
	join.custom_minimum_size.x = 90
	join.pressed.connect(func() -> void: join_requested.emit(address_edit.text.strip_edges(), _name()))
	address_edit.text_submitted.connect(func(_t2: String) -> void: join.pressed.emit())

	status = S.label(self, "", S.sans(), 16, S.MUTED)
	status.position = Vector2(1120, 840)
	var foot := S.label(self, "You pick your hero in the lobby.", S.sans(), 15, S.DIM)
	foot.position = Vector2(26, 860)

const MUTED_HINT := Color("b8a684")


func _name() -> String:
	var n := name_edit.text.strip_edges()
	return n if n != "" else "Player"


func _nav_button(parent: Node, text: String, action: Callable, is_new := false) -> Button:
	var b := Button.new()
	b.text = "    " + text
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.custom_minimum_size = Vector2(0, 52)
	b.add_theme_font_override("font", S.cinzel(false))
	b.add_theme_font_size_override("font_size", 28)
	for k in ["normal", "hover", "pressed", "focus", "disabled"]:
		b.add_theme_stylebox_override(k, StyleBoxEmpty.new())
	b.add_theme_color_override("font_color", S.TEXT)
	b.add_theme_color_override("font_hover_color", S.GOLD_LIGHT)
	b.add_theme_color_override("font_focus_color", S.GOLD_LIGHT)
	b.add_theme_color_override("font_pressed_color", S.GOLD)
	b.add_theme_color_override("font_disabled_color", Color("6f6250"))
	b.pressed.connect(action)
	b.draw.connect(func() -> void:
		if b.has_meta("selected") and b.get_meta("selected"):
			var c := Vector2(10, b.size.y / 2.0)
			b.draw_colored_polygon(PackedVector2Array([c + Vector2(0, -7), c + Vector2(7, 0), c + Vector2(0, 7), c + Vector2(-7, 0)]), S.GOLD))
	if is_new:
		var tag := S.label(b, "NEW", S.sans(true), 13, Color("fff4ea"))
		tag.add_theme_stylebox_override("normal", S.box(Color("b8322a"), Color("b8322a"), 0, 3, 6))
		tag.position = Vector2(330, 15)
	parent.add_child(b)
	return b


## Select a mode: highlights it and shows its card (create / join).
func choose(m: String) -> void:
	mode = m
	var info: Dictionary = S.MODES[m]
	for k in _nav:
		_nav[k].set_meta("selected", k == m)
		_nav[k].add_theme_color_override("font_color", S.GOLD_LIGHT if k == m else S.TEXT)
		_nav[k].queue_redraw()
	_hint.visible = false
	_card.visible = true
	_card_title.text = info.name
	_card_title.add_theme_color_override("font_color", info.accent)
	_card_tag.text = info.tag
	_card_desc.text = info.desc
	for c in _card_facts.get_children():
		c.queue_free()
	for f: String in info.facts:
		S.fact(_card_facts, f, S.GOLD, 16)


func show_hero(index: int) -> void:
	if _preview:
		_preview.show_character(index)


func _process(delta: float) -> void:
	if is_visible_in_tree():
		_t += delta
		queue_redraw()


# ---------------------------------------------------------------- backdrop

func _build_shapes() -> void:
	var r := ARCH.size.x / 2.0
	var pts := PackedVector2Array()
	pts.append(Vector2(ARCH.position.x, ARCH.end.y))
	for i in 33:
		var a := PI + PI * i / 32.0
		pts.append(Vector2(ARCH.position.x + r + cos(a) * r, ARCH.position.y + r + sin(a) * r))
	pts.append(Vector2(ARCH.end.x, ARCH.end.y))
	_arch_poly = pts
	var top := Color("3a0f0c")
	var mid := Color("9a3524")
	var low := Color("dd8146")
	for p in pts:
		var f := (p.y - ARCH.position.y) / ARCH.size.y
		_arch_cols.append(top.lerp(mid, f / 0.62) if f < 0.62 else mid.lerp(low, (f - 0.62) / 0.38))
	var w := ARCH.size.x - 28.0
	var sc := w / 372.0
	for i in range(0, CASTLE.size(), 2):
		_castle.append(Vector2(ARCH.position.x + 14 + CASTLE[i] * sc, ARCH.end.y - 140 * sc + CASTLE[i + 1] * sc))


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), S.BG)
	# Warm glow behind the hero.
	for i in 8:
		var rr := 700.0 - i * 80.0
		draw_circle(Vector2(340, 560), rr, Color(0.23, 0.145, 0.08, 0.09))
	draw_polygon(_arch_poly, _arch_cols)
	draw_colored_polygon(_castle, Color("1a0e0b"))
	draw_polyline(_arch_poly, Color("2e2219"), 14.0)
	draw_rect(Rect2(0, FLOOR_Y, size.x, size.y - FLOOR_Y), Color("17100c"))
	# Floor glow under the hero.
	for i in 5:
		draw_set_transform(Vector2(340, FLOOR_Y + 4), 0.0, Vector2(1.0, 0.22))
		draw_circle(Vector2.ZERO, 130.0 - i * 22.0, Color(0.89, 0.59, 0.31, 0.1))
	draw_set_transform(Vector2.ZERO)
	for tp: Vector2 in TORCHES:
		_draw_torch(tp)
	# Embers drifting up from the floor.
	for i in 10:
		var dur := 6.0 + i % 4
		var k := fmod(_t / dur + i * 0.137, 1.0)
		var p := Vector2(100 + i * 47 + 30 * k, FLOOR_Y - 20 - (i % 3) * 40 - 520 * k)
		var a := clampf(k / 0.15, 0.0, 1.0) * (1.0 - k)
		draw_circle(p, 2.2, Color(1.0, 0.71, 0.38, a))


func _draw_torch(p: Vector2) -> void:
	var g := 0.55 + 0.45 * (0.5 + 0.5 * sin(_t * 2.6 + p.x))
	for i in 6:
		draw_circle(p + Vector2(18, 20), 80.0 - i * 12.0, Color(1.0, 0.67, 0.31, 0.05 * g))
	var s := 1.0 + 0.12 * sin(_t * 7.0 + p.x) + 0.05 * sin(_t * 13.0)
	var base := p + Vector2(18, 46)
	var outer := PackedVector2Array()
	var inner := PackedVector2Array()
	for i in 17:
		var a := TAU * i / 16.0
		var sh := Vector2(sin(a) * 11.0, -(1.0 - cos(a)) * 22.0 * s)
		outer.append(base + sh * Vector2(1.0, 1.0) + Vector2(0, 0))
		inner.append(base + sh * Vector2(0.55, 0.65))
	draw_colored_polygon(outer, Color("f0a040"))
	draw_colored_polygon(inner, Color("ffe08a"))
	draw_rect(Rect2(p.x + 14, p.y + 44, 8, 44), Color("4a3321"))
