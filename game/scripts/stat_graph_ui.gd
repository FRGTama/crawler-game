extends Control
## Stat graph screen (Tab). Left: the web of nodes; click to allocate, click again to refund.
## Right: level, points, origin, stat totals and the hovered node.
## Works on the local Progress autoload; the player re-reads stats whenever Progress changes.

const G := preload("res://scripts/stat_graph.gd")
const GOLD := Color(0.85, 0.65, 0.27)
const DIM := Color(0.35, 0.3, 0.26)

var _canvas: Control
var _hover := -1
var _info: Label
var _summary: Label
var _origin_box: HBoxContainer
var _totals: Label
var _origin_hint: Label


func _ready() -> void:
	G.ensure_built()
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	mouse_filter = MOUSE_FILTER_STOP
	var bg := ColorRect.new()
	bg.color = Color(0.06, 0.05, 0.04, 0.97)
	bg.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	add_child(bg)
	var row := HBoxContainer.new()
	row.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	row.add_theme_constant_override("separation", 0)
	add_child(row)

	_canvas = Control.new()
	_canvas.size_flags_horizontal = SIZE_EXPAND_FILL
	_canvas.mouse_filter = MOUSE_FILTER_STOP
	_canvas.draw.connect(_draw_graph)
	_canvas.gui_input.connect(_on_canvas_input)
	row.add_child(_canvas)

	var side := PanelContainer.new()
	side.custom_minimum_size = Vector2(380, 0)
	row.add_child(side)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	side.add_child(scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 8)
	scroll.add_child(box)

	var title := Label.new()
	title.text = "Stat graph"
	title.add_theme_font_size_override("font_size", 26)
	box.add_child(title)
	_summary = Label.new()
	box.add_child(_summary)

	box.add_child(_heading("Origin"))
	_origin_box = HBoxContainer.new()
	box.add_child(_origin_box)
	for i in G.ORIGINS.size():
		var b := Button.new()
		b.text = G.ORIGINS[i].name
		b.toggle_mode = true
		b.pressed.connect(func() -> void: Progress.set_origin(i))
		_origin_box.add_child(b)
	_origin_hint = Label.new()
	_origin_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_origin_hint.modulate = Color(1, 1, 1, 0.75)
	box.add_child(_origin_hint)

	box.add_child(_heading("Totals  (* = affects gameplay now)"))
	_totals = Label.new()
	_totals.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_totals)

	box.add_child(_heading("Node"))
	_info = Label.new()
	_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_info.custom_minimum_size = Vector2(340, 0)
	box.add_child(_info)

	var close := Button.new()
	close.text = "Close (Tab / Esc)"
	close.pressed.connect(func() -> void: visible = false)
	box.add_child(close)

	Progress.changed.connect(_refresh)
	_refresh()


func _heading(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 18)
	l.add_theme_color_override("font_color", GOLD)
	return l


func _refresh() -> void:
	_summary.text = "Level %d   ·   XP %d / %d\nGraph points left: %d / %d" % [
		Progress.level, Progress.xp, Progress.xp_to_next(Progress.level),
		Progress.graph_points_left(), Progress.graph_points_total()]
	var can_change_origin := Progress.allocated.size() == 1
	for i in _origin_box.get_child_count():
		var b: Button = _origin_box.get_child(i)
		b.button_pressed = i == Progress.origin
		b.disabled = not can_change_origin and i != Progress.origin
	_origin_hint.text = G.ORIGINS[Progress.origin].desc + ("" if can_change_origin else "\n(Refund all nodes to change origin.)")
	var st := Progress.stats()
	var lines := []
	var keys := st.keys()
	keys.sort()
	for k in keys:
		if is_zero_approx(st[k]):
			continue
		var lab: Array = G.LABELS.get(k, [k, ""])
		var mark := "* " if k in G.WIRED else "   "
		lines.append("%s%s: %s%s" % [mark, lab[0], str(snappedf(st[k], 0.1)), lab[1]])
	var ks := Progress.keystones()
	if not ks.is_empty():
		lines.append("")
		for id in ks:
			lines.append("Keystone %s: %s (no effect yet)" % [G.nodes[id].name, G.nodes[id].kd])
	_totals.text = "\n".join(lines)
	_update_info()
	_canvas.queue_redraw()


# ---------------------------------------------------------------- drawing

func _xf() -> Array:
	var sz := _canvas.size
	var scale := minf(sz.x, sz.y) / 1400.0
	return [sz / 2.0, scale]


func _to_screen(p: Vector2) -> Vector2:
	var xf := _xf()
	return xf[0] + p * xf[1]


func _radius(t: String) -> float:
	return {"ring": 10.0, "gate": 13.0, "fork": 11.0, "key": 15.0}.get(t, 8.0) * _xf()[1] * 1.6


func _node_color(n: Dictionary) -> Color:
	return G.BRANCHES[n.br].color if n.has("br") else GOLD


func _draw_graph() -> void:
	var font := ThemeDB.fallback_font
	for e in G.edges:
		var a: int = e[0]
		var b: int = e[1]
		var on: bool = a in Progress.allocated and b in Progress.allocated
		_canvas.draw_line(_to_screen(G.nodes[a].pos), _to_screen(G.nodes[b].pos), GOLD if on else DIM, 4.0 if on else 2.0, true)
	for n in G.nodes:
		var c := _to_screen(n.pos)
		var r := _radius(n.t)
		var on: bool = n.id in Progress.allocated
		var avail := Progress.can_allocate(n.id)
		var locked := Progress.is_locked(n.id)
		var fill := _node_color(n) if on else Color(0.16, 0.14, 0.12)
		var rim := Color.WHITE if n.id == _hover else (GOLD if avail else Color(0.45, 0.4, 0.33))
		if locked:
			fill = fill.darkened(0.6)
			rim = Color(0.25, 0.22, 0.2)
		if n.t == "gate":
			var pts := PackedVector2Array([c + Vector2(0, -r), c + Vector2(r, 0), c + Vector2(0, r), c + Vector2(-r, 0)])
			_canvas.draw_colored_polygon(pts, fill)
			pts.append(pts[0])
			_canvas.draw_polyline(pts, rim, 2.5, true)
		else:
			_canvas.draw_circle(c, r, fill)
			_canvas.draw_arc(c, r, 0, TAU, 32, rim, 2.5 if avail or n.id == _hover else 1.5, true)
			if n.t == "key":
				_canvas.draw_circle(c, r * 0.4, _node_color(n))
		if n.id == G.start_node(Progress.origin):
			_canvas.draw_arc(c, r + 5, 0, TAU, 32, GOLD, 2.0, true)
	for bi in G.BRANCHES.size():
		var b: Dictionary = G.BRANCHES[bi]
		var gp := _to_screen(G._p(195, b.angle))
		_canvas.draw_string(font, gp - Vector2(40, 0), b.name, HORIZONTAL_ALIGNMENT_CENTER, 80, 18, b.color)
		for si in 3:
			var s: Dictionary = b.subs[si]
			var a: float = b.angle + [-36.0, 0.0, 36.0][si]
			var lp := _to_screen(G._p(640, a))
			_canvas.draw_string(font, lp - Vector2(60, 0), s.name, HORIZONTAL_ALIGNMENT_CENTER, 120, 14, Color(0.85, 0.8, 0.7))


func _on_canvas_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var h := _node_at(event.position)
		if h != _hover:
			_hover = h
			_update_info()
			_canvas.queue_redraw()
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var id := _node_at(event.position)
		if id >= 0:
			Progress.toggle_node(id)
		_canvas.accept_event()


func _node_at(p: Vector2) -> int:
	var best := -1
	var best_d := INF
	for n in G.nodes:
		var d := p.distance_to(_to_screen(n.pos))
		if d <= _radius(n.t) + 6.0 and d < best_d:
			best_d = d
			best = n.id
	return best


func _update_info() -> void:
	if _hover < 0:
		_info.text = "Hover a node. Click to allocate (next to your owned nodes), click again to refund.\nTaking a gate locks the other branches."
		return
	var n: Dictionary = G.nodes[_hover]
	var kind: String = {"ring": "Core ring", "gate": "Gate (locks the other branches)", "ap": "Approach", "node": "Subclass node",
		"fork": "Notable (alternate route)", "key": "Keystone"}.get(n.t, n.t)
	var where: String = (G.BRANCHES[n.br].name + (" · " + n.sub if n.has("sub") else "")) if n.has("br") else "Core"
	var state := "Allocated" if _hover in Progress.allocated else ("Available" if Progress.can_allocate(_hover) else ("Locked" if Progress.is_locked(_hover) else "Not connected / no points"))
	var text: String = "%s\n%s · %s\n%s" % [n.name, where, kind, G.describe(n.st)]
	if n.has("kd"):
		text += "\n" + n.kd
	_info.text = text + "\n[" + state + "]"
