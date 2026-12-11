extends Control
## Dungeon Souls style minimap, drawn in code from the level's tiles (arena._floor, arena.room_tiles).
## Added to main.ui_layer by rooms.gd; shown only in campaign levels. Top-right corner, centred on the local
## player; M toggles a draggable large view centered on the player. Turned 45 degrees like the isometric camera,
## so "up" on the map is "up" on screen. Esc while the large view is open only closes it (input handled, so
## nothing else sees that Esc).
## Fog of war: unexplored floor is dark grey; explored floor (areas once lit, tiles a party member came near)
## is parchment; areas still fighting are warmer, cleared areas paler. Each area's irregular outline is drawn
## from its tile edges (dark once lit, red while a challenge area is sealed). Players are dots (you white),
## the open exit a gold ring, chests gold squares (if loot.gd offers chest_positions()).
## Spy heroes' corner map clips world sight to the camera's screen. The large map has no sight shading.

const SMALL := 240.0             # px, corner view side
const MARGIN := 16.0
const SMALL_SCALE := 5.0         # px per tile in the corner view
const BIG_FRACTION := 0.8        # the large view fills this much of the screen
const UI_BLOCKER := "dungeon_map"
const TRAP_OPTIONS := preload("res://scripts/sabotage_options.gd")
const C_BG := Color(0.04, 0.035, 0.03, 0.72)
const C_FRAME := Color(0.55, 0.45, 0.3, 0.9)
const C_UNEXPLORED := Color(0.24, 0.24, 0.26, 0.9)
const C_HALL := Color(0.80, 0.70, 0.52)
const C_ACTIVE := Color(0.93, 0.66, 0.40)    # lit room, enemies still about
const C_CLEARED := Color(0.86, 0.80, 0.62)   # lit and cleared
const C_SEALED := Color(0.95, 0.15, 0.12)
const C_EXIT := Color(1.0, 0.82, 0.3)
const C_CHEST := Color(1.0, 0.75, 0.2)
const C_ME := Color(1, 1, 1)
const C_SPY_BORDER := Color("a64a50")
const C_SPY_HOVER := Color("ff9b9b")
const C_TRAPPED := Color("f24c5b")
const MATES := [Color(0.35, 0.75, 1.0), Color(0.45, 0.95, 0.45), Color(1.0, 0.45, 0.8), Color(0.75, 0.55, 1.0)]

var main: Node
var rooms: Node
var big := false
var draw_count := 0              # tests: number of _draw calls
var _tiles: Array[Vector2i] = [] # cached floor tiles of the current level
var _built_for := {}             # arena.layout the cache was made for
var _bounds := Rect2()           # rotated (map space) bounds of the level, in tiles
var _outlines: Array = []        # chunk -> PackedVector2Array of segment end points (tile space) around the area
var _hover_room := -1
var _selected_room := -1
var _trap_options: Control
var _vision_mask: ColorRect
var _foreground: Control
var _pan := Vector2.ZERO
var _drag_start := Vector2.ZERO
var _drag_origin := Vector2.ZERO
var _dragging := false
var _dragged := false


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	clip_contents = true
	mouse_exited.connect(func() -> void: _hover_room = -1)
	_vision_mask = ColorRect.new()
	_vision_mask.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_vision_mask)
	_vision_mask.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_vision_mask.hide()
	_foreground = Control.new()
	_foreground.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_foreground)
	_foreground.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_foreground.draw.connect(_draw_foreground)
	_layout()


func reset() -> void:
	_tiles.clear()
	_outlines.clear()
	_built_for = {}
	_hover_room = -1
	_pan = Vector2.ZERO
	_dragging = false
	_dragged = false
	_vision_mask.hide()
	close_trap_options()
	if big:
		toggle_big()
	queue_redraw()


func _layout() -> void:
	if big:
		set_anchors_preset(Control.PRESET_FULL_RECT)
		offset_left = 0
		offset_top = 0
		offset_right = 0
		offset_bottom = 0
	else:
		set_anchors_preset(Control.PRESET_TOP_RIGHT)
		offset_left = -SMALL - MARGIN
		offset_right = -MARGIN
		offset_top = MARGIN
		offset_bottom = MARGIN + SMALL


func toggle_big() -> void:
	big = not big
	_pan = Vector2.ZERO
	_dragging = false
	_dragged = false
	mouse_filter = Control.MOUSE_FILTER_STOP if big else Control.MOUSE_FILTER_IGNORE
	if big:
		_vision_mask.hide()
		main.ui_blockers[UI_BLOCKER] = true
	else:
		main.ui_blockers.erase(UI_BLOCKER)
		close_trap_options()
		_hover_room = -1
	main.ui_open = main.state == main.State.MAP or not main.ui_blockers.is_empty()
	_layout()
	queue_redraw()


func _unhandled_input(event: InputEvent) -> void:
	if not rooms.in_level() or main._intro_token > 0:
		return
	if event.is_action_pressed("map") and not event.is_echo():
		if not big:
			main.loot.minimize_stat_choice()
			if not main.ui_blockers.is_empty():
				return
		toggle_big()
		get_viewport().set_input_as_handled()
	elif visible and big and event.is_action_pressed("ui_cancel"):
		if _selected_room >= 0:
			close_trap_options()
		else:
			toggle_big()
		get_viewport().set_input_as_handled()


func _gui_input(event: InputEvent) -> void:
	if not big:
		return
	if event is InputEventMouseMotion:
		if _dragging:
			if not _dragged and event.position.distance_to(_drag_start) > 6.0:
				_dragged = true
				close_trap_options()
			if _dragged:
				_pan = _drag_origin + event.position - _drag_start
				_hover_room = -1
			accept_event()
		elif main.imposter.local_spy_view():
			_hover_room = _room_at_map(event.position)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_dragging = true
			_dragged = false
			_drag_start = event.position
			_drag_origin = _pan
		else:
			if _dragging and not _dragged and main.imposter.local_spy_view():
				var room := _room_at_map(event.position)
				if room >= 0:
					show_trap_options(room, event.position)
				else:
					close_trap_options()
			_dragging = false
		accept_event()


func _room_at_map(at: Vector2) -> int:
	_ensure_cache()
	var tile := _map_transform().affine_inverse() * at
	return main.arena._floor.get(Vector2i(floori(tile.x), floori(tile.y)), -1)


func show_trap_options(room: int, at: Vector2) -> void:
	if not big or not main.imposter.local_spy_view() or room < 0 or room >= main.level_layout.chunks.size():
		return
	var me := _me()
	if me == null or me.is_dead():
		return
	if main.imposter.traps.has(room):
		close_trap_options()
		main.imposter._ui.notice("%s is already armed here" % main.imposter.action_label(main.imposter.traps[room].action))
		return
	if _trap_options == null:
		_trap_options = TRAP_OPTIONS.new()
		_trap_options.system = main.imposter
		_trap_options.top_inset = 82.0
		add_child(_trap_options)
		_trap_options.dismissed.connect(close_trap_options)
		_trap_options.chosen.connect(_arm_trap)
	_selected_room = room
	_trap_options.open_at(main.level_layout.chunks[room].name, main.imposter.TRAPS, at)


func _arm_trap(action: String, extra: int) -> void:
	if big and _selected_room >= 0:
		main.imposter.request_action.rpc_id(1, action, _selected_room, extra)


func close_trap_options() -> void:
	_selected_room = -1
	if _trap_options:
		_trap_options.hide()


func _process(_delta: float) -> void:
	if _selected_room >= 0 and not main.imposter.local_spy_view():
		close_trap_options()
		_hover_room = -1
	if visible:
		_update_vision_mask()
		queue_redraw()
		_foreground.queue_redraw()


func _update_vision_mask() -> void:
	var vision: CanvasLayer = main.hero_vision
	var me := _me()
	_vision_mask.visible = not big and vision.active and me != null and main.arena.is_level()
	if not _vision_mask.visible:
		return
	if _vision_mask.material == null:
		_vision_mask.material = vision.material.duplicate()
	_ensure_cache()
	var xf := _map_transform()
	var material := _vision_mask.material as ShaderMaterial
	material.set_shader_parameter("viewport_size", size)
	material.set_shader_parameter("origin", xf * _tile_space(me.global_position))
	material.set_shader_parameter("world_x", xf.basis_xform(Vector2(1.0 / main.arena.TILE, 0)))
	material.set_shader_parameter("world_z", xf.basis_xform(Vector2(0, 1.0 / main.arena.TILE)))
	material.set_shader_parameter("sight_radius", vision.material.get_shader_parameter("sight_radius"))
	material.set_shader_parameter("blackout", vision.material.get_shader_parameter("blackout"))
	var camera: Camera3D = main.cam
	var origin := camera.unproject_position(me.global_position)
	material.set_shader_parameter("screen_clip", true)
	material.set_shader_parameter("screen_origin", origin)
	material.set_shader_parameter("screen_world_x", camera.unproject_position(me.global_position + Vector3.RIGHT) - origin)
	material.set_shader_parameter("screen_world_z", camera.unproject_position(me.global_position + Vector3.BACK) - origin)
	material.set_shader_parameter("screen_size", get_viewport_rect().size)


func _ensure_cache() -> void:
	var arena: Node = main.arena
	if not _tiles.is_empty() and is_same(_built_for, arena.layout):
		return
	_built_for = arena.layout
	_tiles.clear()
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for t: Vector2i in arena._floor:
		_tiles.append(t)
		for corner in [Vector2(t), Vector2(t) + Vector2(1, 0), Vector2(t) + Vector2(0, 1), Vector2(t) + Vector2(1, 1)]:
			var q := _rot(corner)
			lo = Vector2(minf(lo.x, q.x), minf(lo.y, q.y))
			hi = Vector2(maxf(hi.x, q.x), maxf(hi.y, q.y))
	_bounds = Rect2(lo, hi - lo) if not _tiles.is_empty() else Rect2()
	_outlines.clear()
	for i in arena.rooms.size():
		var segs := PackedVector2Array()
		for t: Vector2i in arena.room_tiles(i):
			var p := Vector2(t)
			if arena._floor.get(t + Vector2i(0, -1), -1) != i:
				segs.append_array([p, p + Vector2(1, 0)])
			if arena._floor.get(t + Vector2i(0, 1), -1) != i:
				segs.append_array([p + Vector2(0, 1), p + Vector2(1, 1)])
			if arena._floor.get(t + Vector2i(-1, 0), -1) != i:
				segs.append_array([p, p + Vector2(0, 1)])
			if arena._floor.get(t + Vector2i(1, 0), -1) != i:
				segs.append_array([p + Vector2(1, 0), p + Vector2(1, 1)])
		_outlines.append(segs)


## Tile space (x east, y south) -> map space (turned 45 degrees like the camera).
static func _rot(v: Vector2) -> Vector2:
	return Transform2D(PI / 4.0, Vector2.ZERO) * v


func _me() -> Node3D:
	return main.players.get_node_or_null(str(main.multiplayer.get_unique_id()))


func _map_transform() -> Transform2D:
	var scale_px := SMALL_SCALE
	var focus := _bounds.get_center()
	if big:
		var avail := size * BIG_FRACTION
		scale_px = minf(avail.x / maxf(_bounds.size.x, 1.0), avail.y / maxf(_bounds.size.y, 1.0))
	var me := _me()
	if me:
		focus = _rot(_tile_space(me.global_position))
	var pan := _pan if big else Vector2.ZERO
	return Transform2D(PI / 4.0, Vector2(scale_px, scale_px), 0.0, size * 0.5 - focus * scale_px + pan)


func _draw() -> void:
	draw_count += 1
	if main == null or rooms == null or not main.arena.is_level():
		return
	_ensure_cache()
	var arena: Node = main.arena
	var map_rect := Rect2(Vector2.ZERO, size)
	draw_rect(map_rect, Color(0, 0, 0, 0.82) if big else C_BG)
	var xf := _map_transform()
	var scale_px := xf.x.length()
	var spy_map: bool = big and main.imposter.local_spy_view()
	var limited_sight: bool = main.hero_vision.active
	var highlighted := _hover_room if _hover_room >= 0 else _selected_room
	draw_set_transform_matrix(xf)
	# Floor tiles.
	var sealed: bool = main.challenge != null and main.challenge.has_method("is_sealed")
	for t in _tiles:
		var chunk: int = arena._floor[t]
		var col := C_UNEXPLORED
		if (limited_sight and not big) or rooms.explored.has(t):
			if chunk < 0 or not rooms.lit.has(chunk):
				col = C_HALL  # seen from nearby, area not entered yet
			else:
				col = C_CLEARED if rooms.cleared.has(chunk) else C_ACTIVE
		if spy_map and chunk >= 0:
			if chunk == highlighted:
				col = col.lerp(Color("e26d75"), 0.55)
			elif main.imposter.traps.has(chunk):
				col = col.lerp(C_TRAPPED, 0.37)
		draw_rect(Rect2(Vector2(t), Vector2.ONE), col)
	# Area outlines (their own irregular shapes): sealed challenge areas red, others a dark edge once lit.
	var line := 1.5 / scale_px
	for i in mini(_outlines.size(), arena.rooms.size()):
		if sealed and main.challenge.is_sealed(i):
			draw_multiline(_outlines[i], C_SEALED, 3.0 / scale_px)
		elif spy_map:
			var color: Color = C_TRAPPED if main.imposter.traps.has(i) else C_SPY_BORDER
			draw_multiline(_outlines[i], color, 2.0 / scale_px)
		elif rooms.lit.has(i):
			draw_multiline(_outlines[i], Color(0.3, 0.22, 0.12, 0.8), line)
	if spy_map and highlighted >= 0 and highlighted < _outlines.size():
		draw_multiline(_outlines[highlighted], Color(C_SPY_HOVER, 0.22), 9.0 / scale_px)
		draw_multiline(_outlines[highlighted], Color(C_SPY_HOVER, 0.45), 5.0 / scale_px)
		draw_multiline(_outlines[highlighted], C_SPY_HOVER, 2.0 / scale_px)
	# Exit (once open) and chests.
	if main.exit_open and arena.exit_marker and (not limited_sight or main.hero_vision.can_see_on_screen(arena.exit_marker.global_position)):
		var ex := _tile_space(arena.exit_marker.global_position)
		draw_arc(ex, 0.7, 0.0, TAU, 20, C_EXIT, 3.0 / scale_px)
		draw_circle(ex, 0.3, C_EXIT)
	if main.loot != null and main.loot.has_method("chest_positions"):
		for p: Vector3 in main.loot.chest_positions(limited_sight):
			if limited_sight and not main.hero_vision.can_see_on_screen(p):
				continue
			var c := _tile_space(p)
			if limited_sight or rooms.explored.has(Vector2i(floori(c.x), floori(c.y))):
				draw_rect(Rect2(c - Vector2(0.3, 0.3), Vector2(0.6, 0.6)), C_CHEST)
	# Players: teammates coloured, you white on top.
	var me := _me()
	var k := 0
	for p in main.players.get_children():
		if p == me or (limited_sight and not main.hero_vision.can_see_on_screen(p.global_position)):
			continue
		var col: Color = MATES[k % MATES.size()]
		k += 1
		if p.get("hp") != null and p.hp <= 0:
			col = col.darkened(0.5)
		draw_circle(_tile_space(p.global_position), 0.55, Color.BLACK)
		draw_circle(_tile_space(p.global_position), 0.42, col)
	if me:
		draw_circle(_tile_space(me.global_position), 0.6, Color.BLACK)
		draw_circle(_tile_space(me.global_position), 0.45, C_ME)
	draw_set_transform_matrix(Transform2D.IDENTITY)


func _draw_foreground() -> void:
	if main == null or not main.arena.is_level():
		return
	var map_rect := Rect2(Vector2.ZERO, size)
	var spy_map: bool = big and main.imposter.local_spy_view()
	# Frame and the cleared count (a strip along the bottom of the corner view).
	if not big:
		_foreground.draw_rect(Rect2(0, size.y - 20, size.x, 20), Color(0, 0, 0, 0.6))
		_foreground.draw_rect(map_rect, C_FRAME, false, 2.0)
	var font := get_theme_default_font()
	var done := 0
	for c in main.level_layout.get("chunks", []):
		if rooms.cleared.has(c.id):
			done += 1
	var text := "Areas cleared %d/%d    [%s] %s" % [done, main.level_layout.get("chunks", []).size(), Inputs.action_text("map"), "close" if big else "map"]
	if big:
		text += "    ·    Drag to move"
	if spy_map:
		text += "    ·    Select an area to trap its chest"
	var width := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x
	var at := Vector2(6, size.y - 5) if not big else Vector2((size.x - width) * 0.5, size.y * (0.5 + BIG_FRACTION / 2) + 24)
	_foreground.draw_string_outline(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, 4, Color.BLACK)
	_foreground.draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(1, 0.9, 0.7))


func _tile_space(p: Vector3) -> Vector2:
	return Vector2(p.x, p.z) / main.arena.TILE
