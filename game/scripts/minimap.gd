extends Control
## Dungeon Souls style minimap, drawn in code from the level's tiles (arena._floor, arena.rooms).
## Added to main.ui_layer by rooms.gd; shown only in campaign levels. Top-right corner, centred on the local
## player; M toggles a large centred view of the whole level. Turned 45 degrees like the isometric camera,
## so "up" on the map is "up" on screen.
## Unexplored floor is dark grey; explored floor (rooms once lit, hallway tiles once a party member was near)
## is parchment; rooms still fighting are warmer, cleared rooms paler. Players are dots (you white),
## the open exit a gold ring, chests gold squares (if loot.gd offers chest_positions()), sealed challenge
## rooms a red outline (challenge.gd is_sealed(i)).

const SMALL := 240.0             # px, corner view side
const MARGIN := 16.0
const SMALL_SCALE := 5.0         # px per tile in the corner view
const BIG_FRACTION := 0.8        # the large view fills this much of the screen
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
const MATES := [Color(0.35, 0.75, 1.0), Color(0.45, 0.95, 0.45), Color(1.0, 0.45, 0.8), Color(0.75, 0.55, 1.0)]

var main: Node
var rooms: Node
var big := false
var draw_count := 0              # tests: number of _draw calls
var _tiles: Array[Vector2i] = [] # cached floor tiles of the current level
var _built_for := {}             # arena.layout the cache was made for
var _bounds := Rect2()           # rotated (map space) bounds of the level, in tiles


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	clip_contents = true
	_layout()


func reset() -> void:
	_tiles.clear()
	_built_for = {}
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
	_layout()
	queue_redraw()


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == KEY_M:
		toggle_big()
		get_viewport().set_input_as_handled()


func _process(_delta: float) -> void:
	if visible:
		queue_redraw()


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


## Tile space (x east, y south) -> map space (turned 45 degrees like the camera).
static func _rot(v: Vector2) -> Vector2:
	return Transform2D(PI / 4.0, Vector2.ZERO) * v


func _me() -> Node3D:
	return main.players.get_node_or_null(str(main.multiplayer.get_unique_id()))


func _draw() -> void:
	draw_count += 1
	if main == null or rooms == null or not main.arena.is_level():
		return
	_ensure_cache()
	var arena: Node = main.arena
	var area := Rect2(Vector2.ZERO, size)
	var map_rect := area
	# Map space -> screen: scale, then centre on the player (small) or the whole level (big).
	var scale_px := SMALL_SCALE
	var focus := Vector2.ZERO  # map-space point drawn at the centre of map_rect
	if big:
		draw_rect(area, Color(0, 0, 0, 0.55))
		var avail := size * BIG_FRACTION
		scale_px = minf(avail.x / maxf(_bounds.size.x, 1.0), avail.y / maxf(_bounds.size.y, 1.0))
		focus = _bounds.get_center()
	else:
		draw_rect(map_rect, C_BG)
		var me := _me()
		if me:
			focus = _rot(Vector2(me.global_position.x, me.global_position.z) / arena.TILE)
		else:
			focus = _bounds.get_center()
	var xf := Transform2D(PI / 4.0, Vector2(scale_px, scale_px), 0.0, map_rect.get_center() - focus * scale_px)
	draw_set_transform_matrix(xf)
	# Floor tiles.
	var sealed: bool = main.challenge != null and main.challenge.has_method("is_sealed")
	for t in _tiles:
		var chunk: int = arena._floor[t]
		var col := C_UNEXPLORED
		if rooms.explored.has(t):
			if chunk < 0:
				col = C_HALL
			else:
				col = C_CLEARED if rooms.cleared.has(chunk) else C_ACTIVE
		draw_rect(Rect2(Vector2(t), Vector2.ONE), col)
	# Room outlines: sealed challenge rooms red, others a faint edge once explored.
	var line := 1.5 / scale_px
	for i in arena.rooms.size():
		var r: Rect2i = arena.rooms[i]
		if sealed and main.challenge.is_sealed(i):
			draw_rect(Rect2(r.position, r.size), C_SEALED, false, 3.0 / scale_px)
		elif rooms.lit.has(i):
			draw_rect(Rect2(r.position, r.size), Color(0.3, 0.22, 0.12, 0.8), false, line)
	# Exit (once open) and chests.
	if main.exit_open and arena.exit_marker:
		var ex := _tile_space(arena.exit_marker.global_position)
		draw_arc(ex, 0.7, 0.0, TAU, 20, C_EXIT, 3.0 / scale_px)
		draw_circle(ex, 0.3, C_EXIT)
	if main.loot != null and main.loot.has_method("chest_positions"):
		for p: Vector3 in main.loot.chest_positions():
			var c := _tile_space(p)
			if rooms.explored.has(Vector2i(floori(c.x), floori(c.y))):
				draw_rect(Rect2(c - Vector2(0.3, 0.3), Vector2(0.6, 0.6)), C_CHEST)
	# Players: teammates coloured, you white on top.
	var me := _me()
	var k := 0
	for p in main.players.get_children():
		if p == me:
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
	# Frame and the cleared count (a strip along the bottom of the corner view).
	if not big:
		draw_rect(Rect2(0, size.y - 20, size.x, 20), Color(0, 0, 0, 0.6))
		draw_rect(map_rect, C_FRAME, false, 2.0)
	var font := get_theme_default_font()
	var done := 0
	for c in main.level_layout.get("chunks", []):
		if rooms.cleared.has(c.id):
			done += 1
	var text := "Rooms cleared %d/%d    [M] %s" % [done, main.level_layout.get("chunks", []).size(), "close" if big else "map"]
	var at := Vector2(6, size.y - 5) if not big else Vector2(size.x / 2 - 120, size.y * (0.5 + BIG_FRACTION / 2) + 24)
	draw_string_outline(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, 4, Color.BLACK)
	draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(1, 0.9, 0.7))


func _tile_space(p: Vector3) -> Vector2:
	return Vector2(p.x, p.z) / main.arena.TILE
