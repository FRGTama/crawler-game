extends Control
signal lobby_ready_requested
signal lobby_close_requested
## Campaign map screen, drawn in code to match the brainstorm reference artboard
## (prototypes/world-map-canvas/Generator.dc.html: parchment kingdom, hatched regions, river,
## mountains, compass, shield / skull / crown site icons, Cinzel + IM Fell English lettering).
## The map is drawn in the artboard's own 1040 x 900 units, scaled to fit.
## Everyone sees the same map and the party's route; only the host picks the next site (Travel).
## main.gd feeds it (show_run) and listens to travel_requested / abandon_requested.
## The panel shows the run's turn (main.run_turn, set in `turn` before show_run): every site entered costs one.

signal travel_requested(node_id: int)
signal abandon_requested

const WORLD_MAP := preload("res://scripts/world_map.gd")
const LEVEL_GEN := preload("res://scripts/level_gen.gd")
const ART := Vector2(1040, 900)   # artboard size (map units)
const PANEL_W := 400.0
const LOBBY_MAP_MARGIN := 12.0
const LOBBY_FOOTER_HEIGHT := 54.0

# Palette (from the artboard)
const INK := Color("#2b2118")
const INK_SOFT := Color("#4a3a2c")
const PARCHMENT := Color("#cfc5a5")
const LAND := Color("#e9dcbc")
const LAND_DARK := Color("#d8c9a3")
const BLOOD := Color("#8e1f1f")
const CHAPTER := Color("#6e1b1b")
const GOLD := Color("#c9962e")
const GOLD_LIGHT := Color("#f3d27a")
const PANEL_BG := Color("#221a14")
const PANEL_BORDER := Color("#6b4e12")
const PANEL_TEXT := Color("#efe4cc")
const PANEL_HEAD := Color("#d9a646")
const PANEL_MUTED := Color("#b9a987")
const BOX_BG := Color("#2e241c")

# Artboard shapes (SVG path data, absolute coordinates)
const COAST := "M70 890 C40 720 95 580 80 440 C60 300 150 190 270 130 C390 70 560 45 700 70 C840 95 960 170 990 300 C1015 420 960 520 985 620 C1005 720 950 830 925 890 Z"
const CROWN_LANDS := "M150 340 C260 330 360 360 450 380 C600 360 800 320 990 320 C1000 250 960 170 860 120 C760 70 560 45 420 85 C300 120 200 200 150 340 Z"
const VALE_LANDS := "M450 380 C600 360 800 320 990 320 C1000 420 960 520 985 620 C1000 700 960 800 930 880 L470 880 C455 720 470 560 450 380 Z"
const BORDER_NORTH := "M150 340 C260 330 360 360 450 380 C600 360 800 320 990 320"
const BORDER_EAST := "M450 380 C470 560 455 720 470 880"
const RIVER := "M705 75 C690 160 640 230 630 330 C620 430 560 470 575 560 C590 660 540 760 560 888"
const MOUNTAINS := [[200, 380, 48], [240, 400, 40], [300, 250, 48], [350, 270, 40], [860, 240, 48], [900, 260, 40], [90, 560, 40]]
const TREES := [[230, 780], [246, 790], [380, 660], [396, 672], [660, 700], [676, 712], [900, 700], [530, 430]]
const WAVES := [[40, 300], [60, 620], [980, 200], [985, 520], [210, 70], [880, 60]]
const REGION_LABELS := [[96, 826, "The Ashen March", "Chapter I"], [640, 770, "The Drowned Vale", "Chapter II"],
	[800, 128, "The Hollow Crown", "Chapter III"]]
const ICON_RADIUS := {0: 20.0, 6: 21.0, 7: 36.0, 8: 20.0}  # by Site type; others 19

var map: Dictionary = {}
var run_seed := 0
var game_mode := "campaign"
var visited: Array = []
var current := 0
var is_host := false
var players := 1
var turn := 0                     # main.run_turn: sites entered this run

var _hover := -1
var _selected := -1
var _t := 0.0
var _cinzel: FontVariation
var _fell: Font
var _sans: Font
var _sans_bold: Font
# Pre-built geometry
var _coast: PackedVector2Array
var _crown: PackedVector2Array
var _vale: PackedVector2Array
var _hatch_crown: Array = []
var _hatch_vale: Array = []
var _border_north: PackedVector2Array
var _border_east: PackedVector2Array
var _river: PackedVector2Array
# Panel
var _status: Label
var _panel: PanelContainer
var _turn: Label
var _turn_note: Label
var _summary: VBoxContainer
var _info: Label
var _travel: Button
var _abandon: Button
var _legend: GridContainer
var _lobby_ready: Button
var _lobby_close: Button
var _lobby_actions: HBoxContainer
var _lobby_mode := ""
var _lobby_top_inset := 0.0


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	_cinzel = FontVariation.new()
	_cinzel.base_font = load("res://assets/fonts/Cinzel.ttf")
	_cinzel.variation_opentype = {TextServerManager.get_primary_interface().name_to_tag("wght"): 700}
	_fell = load("res://assets/fonts/IMFellEnglish-Italic.ttf")
	_sans = load("res://assets/fonts/AlegreyaSans-Regular.ttf")
	_sans_bold = load("res://assets/fonts/AlegreyaSans-Bold.ttf")
	_coast = _path(COAST)[0]
	_crown = _path(CROWN_LANDS)[0]
	_vale = _path(VALE_LANDS)[0]
	_hatch_crown = _hatch(_crown)
	_hatch_vale = _hatch(_vale)
	_border_north = _path(BORDER_NORTH)[0]
	_border_east = _path(BORDER_EAST)[0]
	_river = _path(RIVER)[0]
	_build_panel()
	_lobby_actions = HBoxContainer.new()
	_lobby_actions.theme = _panel.theme
	_lobby_actions.add_theme_constant_override("separation", 10)
	add_child(_lobby_actions)
	_lobby_actions.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_lobby_actions.offset_left = -175.0
	_lobby_actions.offset_right = 175.0
	_lobby_actions.offset_top = -46.0
	_lobby_actions.offset_bottom = -10.0
	_lobby_actions.hide()
	_lobby_ready = Button.new()
	_lobby_ready.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_lobby_ready.theme = _panel.theme
	_lobby_ready.pressed.connect(func() -> void: lobby_ready_requested.emit())
	_lobby_actions.add_child(_lobby_ready)
	_lobby_close = Button.new()
	_lobby_close.text = "Close"
	_lobby_close.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_lobby_close.pressed.connect(func() -> void: lobby_close_requested.emit())
	_lobby_actions.add_child(_lobby_close)
	get_viewport().size_changed.connect(_fit_lobby_popup)


func _build_panel() -> void:
	var panel := PanelContainer.new()
	_panel = panel
	panel.set_anchors_and_offsets_preset(Control.PRESET_RIGHT_WIDE)
	panel.offset_left = -PANEL_W
	var sb := StyleBoxFlat.new()
	sb.bg_color = PANEL_BG
	sb.border_color = PANEL_BORDER
	sb.border_width_left = 4
	sb.content_margin_left = 28
	sb.content_margin_right = 28
	sb.content_margin_top = 26
	sb.content_margin_bottom = 22
	panel.add_theme_stylebox_override("panel", sb)
	panel.theme = _panel_theme()
	add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	panel.add_child(box)
	var head := VBoxContainer.new()
	head.add_theme_constant_override("separation", 4)
	box.add_child(head)
	head.add_child(_text("Choose the road", _cinzel, 24, Color("#f3e6c4")))
	_status = _text("", _sans, 15, PANEL_MUTED)
	head.add_child(_status)
	var turn_box := PanelContainer.new()
	var tb := StyleBoxFlat.new()
	tb.bg_color = BOX_BG
	tb.border_color = PANEL_BORDER
	tb.border_width_left = 3
	tb.set_corner_radius_all(6)
	tb.content_margin_left = 12
	tb.content_margin_right = 12
	tb.content_margin_top = 8
	tb.content_margin_bottom = 8
	turn_box.add_theme_stylebox_override("panel", tb)
	box.add_child(turn_box)
	var turn_v := VBoxContainer.new()
	turn_v.add_theme_constant_override("separation", 2)
	turn_box.add_child(turn_v)
	_turn = _text("Turn 0", _cinzel, 18, GOLD_LIGHT)
	turn_v.add_child(_turn)
	_turn_note = _text("Each site you enter costs a turn, and the dungeon grows stronger every turn. Running away from a level still spends it.",
		_sans, 14, PANEL_MUTED)
	turn_v.add_child(_turn_note)
	box.add_child(_text("This run", _cinzel, 13, PANEL_HEAD))
	_summary = VBoxContainer.new()
	_summary.add_theme_constant_override("separation", 6)
	box.add_child(_summary)
	var info_box := PanelContainer.new()
	var ib := StyleBoxFlat.new()
	ib.bg_color = BOX_BG
	ib.set_corner_radius_all(8)
	ib.set_content_margin_all(12)
	info_box.add_theme_stylebox_override("panel", ib)
	info_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(info_box)
	_info = _text("", _sans, 15, Color("#e3d7bd"))
	_info.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	info_box.add_child(_info)
	_travel = Button.new()
	_travel.custom_minimum_size = Vector2(0, 42)
	_travel.pressed.connect(func() -> void:
		if _selected >= 0 and _selected in _reachable():
			travel_requested.emit(_selected))
	box.add_child(_travel)
	_abandon = Button.new()
	_abandon.text = "Abandon run (back to the tavern)"
	_abandon.custom_minimum_size = Vector2(0, 36)
	_abandon.pressed.connect(func() -> void: abandon_requested.emit())
	box.add_child(_abandon)
	var sep := HSeparator.new()
	sep.add_theme_color_override("separator", Color("#4a3a2c"))
	box.add_child(sep)
	var legend := GridContainer.new()
	_legend = legend
	legend.columns = 2
	legend.add_theme_constant_override("h_separation", 10)
	legend.add_theme_constant_override("v_separation", 4)
	for row in ["Banner · party start", "Shield · level", "Red skull · mini boss", "Dashed ? · mystery",
			"Rune · event", "Campfire · camp", "Coin · merchant", "Chest · cache", "Crown · final boss", "Gold ring · go here"]:
		var l := _text(row, _sans, 13, Color("#d8ccb0"))
		l.autowrap_mode = TextServer.AUTOWRAP_OFF
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		legend.add_child(l)
	box.add_child(legend)


func _panel_theme() -> Theme:
	var th := Theme.new()
	th.default_font = _sans_bold
	th.default_font_size = 15
	for state in ["normal", "hover", "pressed", "disabled", "focus"]:
		var b := StyleBoxFlat.new()
		b.bg_color = BOX_BG if state != "hover" else Color("#3a2e24")
		if state == "pressed":
			b.bg_color = Color("#4a3a2c")
		if state == "disabled":
			b.bg_color = Color("#1c1611")
		b.border_color = PANEL_BORDER if state != "focus" else GOLD_LIGHT
		b.set_border_width_all(1 if state != "focus" else 2)
		b.set_corner_radius_all(8)
		b.content_margin_left = 12
		b.content_margin_right = 12
		if state == "focus":
			b.draw_center = false
		th.set_stylebox(state, "Button", b)
	th.set_color("font_color", "Button", PANEL_TEXT)
	th.set_color("font_hover_color", "Button", GOLD_LIGHT)
	th.set_color("font_pressed_color", "Button", GOLD_LIGHT)
	th.set_color("font_disabled_color", "Button", Color("#6d6450"))
	return th


func _text(s: String, font: Font, font_size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = s
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_override("font", font)
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	return l


func show_run(seed_value: int, visited_ids: Array, current_id: int, host: bool, party: int, mode := "campaign") -> void:
	_lobby_mode = ""
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_panel.show()
	_lobby_actions.hide()
	_show_map(seed_value, visited_ids, current_id, host, party, mode)


func show_lobby(seed_value: int, mode: String, top_inset: float) -> void:
	_lobby_mode = mode
	_lobby_top_inset = top_inset
	_panel.hide()
	_lobby_actions.show()
	_fit_lobby_popup()
	_show_map(seed_value, [0], 0, false, 1, mode)


func _fit_lobby_popup() -> void:
	if _lobby_mode.is_empty():
		return
	var padding := Vector2(2.0 * LOBBY_MAP_MARGIN, 2.0 * LOBBY_MAP_MARGIN + LOBBY_FOOTER_HEIGHT)
	var viewport_size := get_viewport_rect().size
	var available := viewport_size * 0.82
	available.y = minf(available.y, viewport_size.y - 2.0 * _lobby_top_inset)
	available -= padding
	var art_scale := clampf(minf(available.x / ART.x, available.y / ART.y), 0.0, 0.68)
	var popup_size := ART * art_scale + padding
	set_anchors_preset(Control.PRESET_CENTER)
	offset_left = -popup_size.x / 2.0
	offset_right = popup_size.x / 2.0
	offset_top = -popup_size.y / 2.0
	offset_bottom = popup_size.y / 2.0
	queue_redraw()


func set_lobby_ready(ready: bool, countdown: int) -> void:
	_lobby_ready.text = "Cancel ready (%d)" % countdown if countdown > 0 else ("Cancel ready" if ready else "Ready")


func _show_map(seed_value: int, visited_ids: Array, current_id: int, host: bool, party: int, mode: String) -> void:
	if seed_value != run_seed or map.is_empty() or game_mode != mode:
		map = WORLD_MAP.generate_for_mode(seed_value, mode)
	game_mode = mode
	run_seed = seed_value
	visited = visited_ids
	current = current_id
	is_host = host
	players = party
	_hover = -1
	_selected = -1
	var next := _reachable()
	if _lobby_mode.is_empty() and next.size() == 1:
		_selected = next[0]
	_refresh_panel()
	queue_redraw()


func _process(delta: float) -> void:
	if visible:
		_t += delta
		queue_redraw()


func _reachable() -> Array[int]:
	if map.is_empty():
		return []
	return WORLD_MAP.reachable(map, current, visited)


# ---------------------------------------------------------------- layout / input

func _scale() -> float:
	var avail := _map_area()
	return minf(avail.x / ART.x, avail.y / ART.y)


func _offset() -> Vector2:
	var margin := 0.0 if _lobby_mode.is_empty() else LOBBY_MAP_MARGIN
	return Vector2(margin, margin) + (_map_area() - ART * _scale()) / 2.0


func _map_area() -> Vector2:
	if _lobby_mode.is_empty():
		return Vector2(size.x - PANEL_W, size.y)
	return size - Vector2(2.0 * LOBBY_MAP_MARGIN, 2.0 * LOBBY_MAP_MARGIN + LOBBY_FOOTER_HEIGHT)


func _to_screen(p: Vector2) -> Vector2:
	return _offset() + p * _scale()


## World map units (world_map.gd) are the artboard's units, so nodes sit exactly where the artboard put them.
func _radius(n: Dictionary) -> float:
	return ICON_RADIUS.get(n.type, 19.0) if not n.isle else 20.0


func _node_at(screen: Vector2) -> int:
	if map.is_empty():
		return -1
	for n in map.nodes:
		if screen.distance_to(_to_screen(n.pos)) <= (_radius(n) + 4.0) * _scale():
			return n.id
	return -1


func _gui_input(event: InputEvent) -> void:
	if not _lobby_mode.is_empty():
		return
	if event is InputEventMouseMotion:
		var h := _node_at(event.position)
		if h != _hover:
			_hover = h
			_refresh_panel()
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var n := _node_at(event.position)
		if n >= 0:
			_selected = n
			_refresh_panel()
			accept_event()


# ---------------------------------------------------------------- panel text

func _refresh_panel() -> void:
	if _info == null or map.is_empty() or not _lobby_mode.is_empty():
		return
	var next := _reachable()
	_travel.visible = is_host
	_abandon.visible = is_host
	_travel.disabled = not (_selected in next)
	_turn.text = "Turn %d" % turn
	for i in _legend.get_child_count():
		_legend.get_child(i).visible = game_mode != "spy" or i in [0, 1, 8, 9]
	if next.is_empty():
		_status.text = "The kingdom is retaken!"
	elif game_mode == "spy":
		_status.text = "Demon King's Spy: 3 levels, one per region. Two larger dungeons, then a short approach to the final boss."
		if not is_host:
			_status.text += " The host chooses when to travel."
	elif is_host:
		_status.text = "Pick a site with a gold ring, then travel. Regions and strongholds stay; sites, routes and rooms roll from the seed."
	else:
		_status.text = "The host picks the next site. Regions and strongholds stay; sites, routes and rooms roll from the seed."
	for c in _summary.get_children():
		c.queue_free()
	for ri in WORLD_MAP.REGIONS.size():
		var sites := 0
		var mystery := 0
		for n in map.nodes:
			if n.region == ri and n.type not in [WORLD_MAP.Site.START, WORLD_MAP.Site.MINI, WORLD_MAP.Site.BOSS]:
				if n.type == WORLD_MAP.Site.MYSTERY:
					mystery += 1
				else:
					sites += 1
		var row := HBoxContainer.new()
		var name_l := _text(WORLD_MAP.REGIONS[ri].name, _sans, 14, PANEL_TEXT)
		name_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_l.autowrap_mode = TextServer.AUTOWRAP_OFF
		row.add_child(name_l)
		var summary := "1 final level" if ri == 2 else "1 level"
		if game_mode != "spy":
			summary = "%d sites · %s · %d mystery" % [sites, "final boss" if ri == 2 else "mini boss", mystery]
		var r := _text(summary, _sans, 14, PANEL_MUTED)
		r.autowrap_mode = TextServer.AUTOWRAP_OFF
		row.add_child(r)
		_summary.add_child(row)
	var show := _hover if _hover >= 0 else _selected
	if show < 0:
		show = current
	_info.text = site_description(show)
	_travel.text = ("Travel to: %s" % _site_title(map.nodes[_selected])) if _selected >= 0 else "Click a site to inspect it"


func _site_title(n: Dictionary) -> String:
	if n.isle:
		return "Isle of Ravens"
	var t: String = WORLD_MAP.SITE_NAMES[n.type]
	return "%s · %s" % [t, n.place] if n.place != "" else t


func site_description(id: int) -> String:
	var n: Dictionary = map.nodes[id]
	var lines: Array[String] = [_site_title(n)]
	if n.isle:
		lines.append("Secret island. Not on any route; finding the way across is part of the mystery.")
		return "\n".join(lines)
	lines.append(WORLD_MAP.REGIONS[n.region].name)
	if id == current:
		lines.append("The party is here.")
	elif id in visited:
		lines.append("Visited.")
	elif id in _reachable():
		lines.append("Reachable from here.")
	var kind := WORLD_MAP.level_kind(n.type)
	if kind >= 0 and n.type != WORLD_MAP.Site.MYSTERY:
		var layout := LEVEL_GEN.generate(WORLD_MAP.site_seed(run_seed, id), kind, n.region, game_mode)
		lines.append("")
		lines.append("%s · %d areas · ~%d min" % [LEVEL_GEN.KIND_NAMES[kind], layout.chunks.size(), roundi(LEVEL_GEN.estimated_minutes(layout))])
		var path: Array[String] = []
		for c in layout.chunks:
			if c.main:
				path.append(c.name)
		lines.append(" → ".join(path))
	elif n.type == WORLD_MAP.Site.MYSTERY:
		lines.append("\nAn extra perk or a hidden boss, revealed on arrival. Reached by the dotted path.")
	else:
		lines.append("\n" + {
			WORLD_MAP.Site.START: "The camp where the run begins.",
			WORLD_MAP.Site.EVENT: "An encounter on the road (placeholder: passes without effect for now).",
			WORLD_MAP.Site.SHOP: "A travelling merchant (placeholder: shops come later).",
			WORLD_MAP.Site.CACHE: "Supplies left behind: XP for everyone.",
			WORLD_MAP.Site.CAMP: "Rest before the stronghold: XP for everyone.",
		}.get(n.type, ""))
	return "\n".join(lines)


# ---------------------------------------------------------------- drawing

func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), PANEL_BG)
	if not _lobby_mode.is_empty():
		draw_rect(Rect2(Vector2.ONE, size - Vector2(2, 2)), PANEL_BORDER, false, 2.0)
	if map.is_empty():
		return
	var base := Transform2D(0.0, Vector2.ONE * _scale(), 0.0, _offset())
	draw_set_transform_matrix(base)
	draw_rect(Rect2(Vector2.ZERO, ART), PARCHMENT)
	for w in WAVES:
		_wave(Vector2(w[0], w[1]))
	# Kingdom and the isle.
	draw_colored_polygon(_coast, LAND)
	_stroke(_coast, INK, 3.0, true)
	var isle := _ellipse(Vector2(110, 200), Vector2(62, 38))
	draw_colored_polygon(isle, LAND)
	_stroke(isle, INK, 2.5, true)
	# Regions: hatched north (Hollow Crown, darker) and east (Drowned Vale, lighter).
	for seg in _hatch_crown:
		draw_polyline(seg, Color(Color("#5a1414"), 0.35), 2.0, true)
	draw_colored_polygon(_crown, Color(Color("#3b2a24"), 0.12))
	for seg in _hatch_vale:
		draw_polyline(seg, Color(Color("#5a1414"), 0.35 * 0.55), 2.0, true)
	_dots(_border_north, INK, 9.0, 1.1)
	_dots(_border_east, INK, 9.0, 1.1)
	draw_polyline(_river, Color("#7d8a8c"), 5.0, true)
	for m in MOUNTAINS:
		_mountain(Vector2(m[0], m[1]), m[2])
	for t in TREES:
		_tree(Vector2(t[0], t[1]))
	_compass(Vector2(985, 845))
	# Lettering.
	_label(_cinzel, "The Fallen Kingdom of Valdren", Vector2(28, 24), 34, INK)
	if _lobby_mode.is_empty():
		var run_label := "Demon King's Spy · 3 levels · Seed %d" % run_seed if game_mode == "spy" else "Run seed “%d” · %d sites this run" % [run_seed, map.nodes.size()]
		_label(_fell, run_label, Vector2(28, 64), 18, INK_SOFT)
	for r in REGION_LABELS:
		_label(_fell, r[2], Vector2(r[0], r[1]), 26, INK)
		_label(_fell, r[3], Vector2(r[0], r[1] + 29), 15, CHAPTER)
	_label(_fell, "Isle of Ravens", Vector2(62, 244), 17, INK)
	# Routes.
	var route := {}
	for i in range(1, visited.size()):
		route[Vector2i(visited[i - 1], visited[i])] = true
	var next := _reachable()
	for e in map.edges:
		var a_n: Dictionary = map.nodes[e.from]
		var b_n: Dictionary = map.nodes[e.to]
		var dir: Vector2 = (b_n.pos - a_n.pos).normalized()
		var a: Vector2 = a_n.pos + dir * _radius(a_n)
		var b: Vector2 = b_n.pos - dir * _radius(b_n)
		if route.has(Vector2i(e.from, e.to)):
			draw_line(a, b, BLOOD, 4.0, true)
		elif e.dashed:
			_dots(PackedVector2Array([a, b]), Color(INK, 0.55), 6.0, 1.0)
		else:
			var open: bool = e.from == current and e.to in next
			draw_dashed_line(a, b, Color(INK_SOFT, 1.0 if open else 0.8), 3.5 if open else 3.0, 9.0, true)
	# Sites.
	for n in map.nodes:
		_site(n, base)
	draw_set_transform_matrix(base)
	for n in map.nodes:
		if n.place != "" and not n.isle:
			_place_label(n)
	# Party state on top: where we stand, where we can go, what is selected.
	var pulse := 0.5 + 0.5 * sin(_t * 4.0)
	for n in map.nodes:
		var r := _radius(n)
		if n.id in next:
			draw_arc(n.pos, r + 6.0 + 3.0 * pulse, 0, TAU, 48, Color(GOLD, 0.65 + 0.35 * pulse), 3.5, true)
		if n.id == current:
			_pennant(n.pos + Vector2(r * 0.7, -r * 0.7))
		if n.id == _selected or n.id == _hover:
			draw_arc(n.pos, r + 4.0, 0, TAU, 48, INK, 3.0, true)
	draw_set_transform_matrix(Transform2D.IDENTITY)


func _label(font: Font, s: String, top_left: Vector2, font_size: int, color: Color) -> void:
	draw_string(font, top_left + Vector2(0, font.get_ascent(font_size)), s, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)


func _place_label(n: Dictionary) -> void:
	var fs := 13
	var w := _cinzel.get_string_size(n.place, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var top: float = n.pos.y + (40.0 if n.type == WORLD_MAP.Site.BOSS else 28.0)
	var rect := Rect2(n.pos.x - w / 2 - 8, top, w + 16, _cinzel.get_height(fs) + 4)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(LAND, 0.85)
	sb.set_corner_radius_all(4)
	draw_style_box(sb, rect)
	draw_string(_cinzel, Vector2(rect.position.x + 8, top + 2 + _cinzel.get_ascent(fs)), n.place, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, INK)


## One site icon, drawn in its SVG's own viewBox units (sizes and shapes from the artboard).
func _site(n: Dictionary, base: Transform2D) -> void:
	var fade: bool = n.id in visited and n.id != current
	if n.isle:
		_icon(base, n.pos, Vector2(40, 40), 44.0)
		_mystery_icon()
	else:
		match n.type:
			WORLD_MAP.Site.START:
				_icon(base, n.pos, Vector2(40, 40), 40.0)
				draw_circle(Vector2(20, 20), 18, GOLD)
				draw_arc(Vector2(20, 20), 18, 0, TAU, 40, INK, 2.5, true)
				draw_colored_polygon(PackedVector2Array([Vector2(13, 11), Vector2(28, 11), Vector2(24, 16), Vector2(28, 21), Vector2(13, 21)]), BLOOD)
				_stroke(PackedVector2Array([Vector2(13, 11), Vector2(28, 11), Vector2(24, 16), Vector2(28, 21), Vector2(13, 21)]), INK, 2.0, true)
				draw_line(Vector2(13, 30), Vector2(13, 10), INK, 2.0, true)
			WORLD_MAP.Site.LEVEL:
				_icon(base, n.pos, Vector2(34, 40), 40.0)
				var shield: PackedVector2Array = _path("M20 2 L37 8 V22 C37 33 29 41 20 44 C11 41 3 33 3 22 V8 Z")[0]
				draw_colored_polygon(shield, LAND)
				_stroke(shield, INK, 3.0, true)
				draw_line(Vector2(20, 12), Vector2(20, 34), INK, 3.0, true)
				draw_line(Vector2(12, 20), Vector2(28, 20), INK, 3.0, true)
			WORLD_MAP.Site.MINI:
				_icon(base, n.pos, Vector2(42, 42), 48.0)
				draw_circle(Vector2(24, 24), 21, BLOOD)
				draw_arc(Vector2(24, 24), 21, 0, TAU, 40, INK, 2.5, true)
				var skull: PackedVector2Array = _path("M24 12c-6 0-10 4-10 9.5 0 3 1.5 5.2 3.5 6.3V32h13v-4.2c2-1.1 3.5-3.3 3.5-6.3C34 16 30 12 24 12z")[0]
				draw_colored_polygon(skull, Color("#f3e6c4"))
				draw_circle(Vector2(20, 22), 2.6, BLOOD)
				draw_circle(Vector2(28, 22), 2.6, BLOOD)
			WORLD_MAP.Site.MYSTERY:
				_icon(base, n.pos, Vector2(40, 40), 44.0)
				_mystery_icon()
			WORLD_MAP.Site.EVENT:
				_icon(base, n.pos, Vector2(36, 36), 40.0)
				var diamond := PackedVector2Array([Vector2(20, 3), Vector2(36, 20), Vector2(20, 37), Vector2(4, 20)])
				draw_colored_polygon(diamond, LAND_DARK)
				_stroke(diamond, INK, 2.5, true)
				draw_line(Vector2(20, 12), Vector2(20, 23), INK, 3.5, true)
				draw_circle(Vector2(20, 29), 2.2, INK)
			WORLD_MAP.Site.CAMP:
				_icon(base, n.pos, Vector2(38, 38), 40.0)
				draw_circle(Vector2(20, 20), 18, Color("#3a2e24"))
				draw_arc(Vector2(20, 20), 18, 0, TAU, 40, INK, 2.5, true)
				var flame: PackedVector2Array = _path("M20 8 C25 14 27 18 25 24 C24 28 16 28 15 24 C14 20 17 18 17 14 C19 17 20 16 20 8 Z")[0]
				draw_colored_polygon(flame, Color("#e8873a"))
				draw_line(Vector2(11, 31), Vector2(29, 27), GOLD, 2.5, true)
				draw_line(Vector2(11, 27), Vector2(29, 31), GOLD, 2.5, true)
			WORLD_MAP.Site.SHOP:
				_icon(base, n.pos, Vector2(36, 36), 40.0)
				draw_circle(Vector2(20, 20), 17, GOLD)
				draw_arc(Vector2(20, 20), 17, 0, TAU, 40, INK, 2.5, true)
				draw_arc(Vector2(20, 20), 10, 0, TAU, 32, INK, 2.0, true)
				draw_line(Vector2(20, 14), Vector2(20, 26), INK, 2.5, true)
			WORLD_MAP.Site.CACHE:
				_icon(base, n.pos, Vector2(40, 34), 44.0)
				var lid: PackedVector2Array = _path("M6 10 C6 3 38 3 38 10 Z")[0]
				draw_colored_polygon(lid, Color("#a8743c"))
				_stroke(lid, INK, 2.5, false)
				var body := Rect2(3, 10, 38, 23)
				draw_rect(body, Color("#8a5a2b"))
				draw_rect(body, INK, false, 2.5)
				draw_line(Vector2(3, 18), Vector2(41, 18), INK, 2.5)
				draw_rect(Rect2(18, 15, 8, 8), GOLD)
				draw_rect(Rect2(18, 15, 8, 8), INK, false, 1.5)
			WORLD_MAP.Site.BOSS:
				_icon(base, n.pos, Vector2(72, 72), 72.0)
				draw_circle(Vector2(36, 36), 33, BLOOD)
				draw_arc(Vector2(36, 36), 33, 0, TAU, 56, INK, 3.0, true)
				draw_arc(Vector2(36, 36), 26, 0, TAU, 56, Color(GOLD_LIGHT, 0.7), 1.5, true)
				draw_colored_polygon(PackedVector2Array([Vector2(21, 47), Vector2(19, 28), Vector2(29, 36), Vector2(36, 22),
					Vector2(43, 36), Vector2(53, 28), Vector2(51, 47)]), GOLD_LIGHT)
				draw_line(Vector2(21, 51), Vector2(51, 51), GOLD_LIGHT, 3.0)
	if fade:  # visited: washed out like old ink, with a red tick
		draw_set_transform_matrix(base)
		draw_circle(n.pos, _radius(n) + 1.0, Color(LAND, 0.5))
		draw_polyline(PackedVector2Array([n.pos + Vector2(-7, 0), n.pos + Vector2(-2, 6), n.pos + Vector2(8, -7)]), BLOOD, 3.0, true)


func _mystery_icon() -> void:
	draw_circle(Vector2(22, 22), 19, Color(LAND, 0.7))
	_dashes(_ellipse(Vector2(22, 22), Vector2(19, 19)), INK, 2.5, 4.0, 5.0)
	var fs := 20
	var w := _cinzel.get_string_size("?", HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	draw_string(_cinzel, Vector2(22 - w / 2, 29), "?", HORIZONTAL_ALIGNMENT_LEFT, -1, fs, INK)


## Draw the next shapes in an icon's viewBox: an SVG of `px` size whose viewBox is `vb` wide, centred on p.
func _icon(base: Transform2D, p: Vector2, px: Vector2, vb: float) -> void:
	var k := px.x / vb
	draw_set_transform_matrix(base * Transform2D(0.0, Vector2(k, k), 0.0, p - px / 2.0))


func _wave(p: Vector2) -> void:
	var pts: PackedVector2Array = _path("M1 6 C6 1 9 1 14 6 C19 1 22 1 29 6")[0]
	for i in pts.size():
		pts[i] += p
	draw_polyline(pts, Color("#6d6450"), 1.4, true)


func _mountain(p: Vector2, w: float) -> void:
	var k := w / 40.0
	var pts := PackedVector2Array([Vector2(2, 25), Vector2(16, 4), Vector2(22, 12), Vector2(27, 6), Vector2(38, 25)])
	for i in pts.size():
		pts[i] = p + pts[i] * k
	draw_colored_polygon(pts, LAND_DARK)
	_stroke(pts, INK, 1.6, true)
	draw_line(p + Vector2(16, 4) * k, p + Vector2(19, 25) * k, Color(INK, 0.5), 1.0, true)
	draw_line(p + Vector2(27, 6) * k, p + Vector2(29, 25) * k, Color(INK, 0.5), 1.0, true)


func _tree(p: Vector2) -> void:
	var crown: PackedVector2Array = _path("M7 1 C2 6 2 11 7 13 C12 11 12 6 7 1 Z")[0]
	for i in crown.size():
		crown[i] += p
	draw_colored_polygon(crown, Color("#9c9a6e"))
	_stroke(crown, INK, 1.2, true)
	draw_line(p + Vector2(7, 13), p + Vector2(7, 17), INK, 1.4, true)


func _compass(c: Vector2) -> void:
	draw_circle(c, 34, LAND)
	draw_arc(c, 34, 0, TAU, 48, INK, 2.0, true)
	draw_colored_polygon(PackedVector2Array([c + Vector2(0, -30), c + Vector2(7, 0), c + Vector2(0, 30), c + Vector2(-7, 0)]), INK)
	draw_colored_polygon(PackedVector2Array([c + Vector2(-30, 0), c + Vector2(0, -6), c + Vector2(30, 0), c + Vector2(0, 6)]), Color(INK, 0.55))
	draw_colored_polygon(PackedVector2Array([c + Vector2(0, -30), c + Vector2(7, 0), c + Vector2(-7, 0)]), BLOOD)


## The party's banner beside the site it stands on.
func _pennant(p: Vector2) -> void:
	draw_line(p + Vector2(0, 8), p + Vector2(0, -16), INK, 2.5, true)
	var flag := PackedVector2Array([p + Vector2(0, -16), p + Vector2(14, -16), p + Vector2(10, -11), p + Vector2(14, -6), p + Vector2(0, -6)])
	draw_colored_polygon(flag, BLOOD)
	_stroke(flag, INK, 1.5, true)


func _stroke(pts: PackedVector2Array, color: Color, width: float, closed: bool) -> void:
	var line := pts.duplicate()
	if closed and pts.size() > 0:
		line.append(pts[0])
	draw_polyline(line, color, width, true)


## Round dots every `gap` units along a polyline (SVG dasharray "2 7" with round caps).
func _dots(pts: PackedVector2Array, color: Color, gap: float, radius: float) -> void:
	var carry := 0.0
	for i in pts.size() - 1:
		var a := pts[i]
		var b := pts[i + 1]
		var seg := a.distance_to(b)
		var d := carry
		while d <= seg:
			draw_circle(a.lerp(b, d / maxf(seg, 0.001)), radius, color)
			d += gap
		carry = d - seg


func _dashes(pts: PackedVector2Array, color: Color, width: float, dash: float, gap: float) -> void:
	var line := pts.duplicate()
	line.append(pts[0])
	var on := true
	var left := dash
	for i in line.size() - 1:
		var a := line[i]
		var b := line[i + 1]
		while a.distance_to(b) > 0.001:
			var step := minf(left, a.distance_to(b))
			var c := a.move_toward(b, step)
			if on:
				draw_line(a, c, color, width, true)
			a = c
			left -= step
			if left <= 0.001:
				on = not on
				left = dash if on else gap


func _ellipse(c: Vector2, r: Vector2) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i in 48:
		var a := TAU * i / 48.0
		pts.append(c + Vector2(cos(a) * r.x, sin(a) * r.y))
	return pts


## Hatch lines rotated 35 degrees, 10 units apart, clipped to the polygon (the artboard's #hatch pattern).
func _hatch(poly: PackedVector2Array) -> Array:
	var out: Array = []
	var dir := Vector2.DOWN.rotated(deg_to_rad(35.0))
	var normal := Vector2(-dir.y, dir.x)
	var centre := Vector2(520, 450)
	for i in range(-90, 91):
		var o := centre + normal * (i * 10.0)
		var line := PackedVector2Array([o - dir * 1400.0, o + dir * 1400.0])
		for seg in Geometry2D.intersect_polyline_with_polygon(line, poly):
			out.append(seg)
	return out


## Minimal SVG path parser (M, L, H, V, C, Z and their relative forms). Returns one polyline per subpath.
static func _path(d: String) -> Array:
	var tokens: Array[String] = []
	var re := RegEx.new()
	re.compile("[MLHVCZmlhvcz]|-?\\d*\\.?\\d+")
	for m in re.search_all(d):
		tokens.append(m.get_string())
	var paths: Array = []
	var cur := PackedVector2Array()
	var pos := Vector2.ZERO
	var start := Vector2.ZERO
	var cmd := ""
	var i := 0
	while i < tokens.size():
		var tk: String = tokens[i]
		if tk.length() == 1 and "MLHVCZmlhvcz".contains(tk):
			cmd = tk
			i += 1
			if cmd == "Z" or cmd == "z":
				pos = start
			continue
		var rel := cmd == cmd.to_lower()
		var n := _numbers(tokens, i, {"M": 2, "L": 2, "H": 1, "V": 1, "C": 6}.get(cmd.to_upper(), 1))
		i += n.size()
		match cmd.to_upper():
			"M", "L":
				var p := Vector2(n[0], n[1])
				pos = pos + p if rel else p
				if cmd.to_upper() == "M":
					if cur.size() > 0:
						paths.append(cur)
					cur = PackedVector2Array()
					start = pos
					cmd = "l" if rel else "L"
				cur.append(pos)
			"H":
				pos.x = pos.x + n[0] if rel else n[0]
				cur.append(pos)
			"V":
				pos.y = pos.y + n[0] if rel else n[0]
				cur.append(pos)
			"C":
				var c1 := Vector2(n[0], n[1])
				var c2 := Vector2(n[2], n[3])
				var e := Vector2(n[4], n[5])
				if rel:
					c1 += pos
					c2 += pos
					e += pos
				for s in range(1, 13):
					var t := s / 12.0
					var u := 1.0 - t
					cur.append(pos * u * u * u + c1 * 3 * u * u * t + c2 * 3 * u * t * t + e * t * t * t)
				pos = e
	if cur.size() > 0:
		paths.append(cur)
	return paths


static func _numbers(tokens: Array[String], from: int, count: int) -> Array[float]:
	var out: Array[float] = []
	for k in count:
		out.append(float(tokens[from + k]))
	return out
