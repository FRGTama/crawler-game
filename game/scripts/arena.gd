extends Node3D
## Builds rooms from KayKit Dungeon pieces:
## - build(seed): the practice arena, a seeded 7x7-tile room (same seed -> same room on every peer).
##   Stand-in for the chunk stitcher in docs/05-level-design.md.
## - build_tavern(): the lobby tavern, a fixed hand-placed room with the war table (level select).
## - build_level(layout): a campaign level from level_gen.gd: an open, cave-like dungeon where every chunk is an
##   irregular "area" and linked areas meet through wide openings, on a 4 m tile grid (walls are placed wherever
##   floor meets empty space). Enemies path with AStarGrid2D.

enum Mode { NONE, ARENA, TAVERN, LEVEL }

const TILE := 4.0
const VISION_BLOCKER_LAYER := 1 << 3  # Structural geometry that also blocks hero sight.
const N := 7  # tiles per side
const HALF := TILE * N / 2.0  # 14 m
const DUNGEON := "res://assets/kaykit/dungeon/%s.glb"
const TRAINING_DUMMY := preload("res://scripts/training_dummy.gd")

var mode := Mode.NONE
var war_table_pos := Vector3.ZERO
var practice_dummy: Node3D
var pillar_cells: Array[Vector2i] = []
var _blockers: Array[Rect2] = []  # top-down footprints of solid/cluttered things (x, z); spawns avoid them
var _rng := RandomNumberGenerator.new()
var _cache := {}


func build(level_seed: int) -> void:
	clear()
	mode = Mode.ARENA
	_rng.seed = level_seed
	_build_floor()
	_build_walls()
	_build_pillars()
	_build_props()


func clear() -> void:
	for c in get_children():
		c.queue_free()
	pillar_cells.clear()
	_blockers.clear()
	_floor.clear()
	_solid.clear()
	rooms.clear()
	_area_tiles.clear()
	_cores.clear()
	_reserved.clear()
	_wall_used.clear()
	_astar = null
	exit_marker = null
	practice_dummy = null
	for tw: Tween in _light_tweens:
		if tw.is_valid():
			tw.kill()
	_light_tweens.clear()
	room_lights.clear()
	_lit_rooms.clear()
	_lights_out = false
	_light_room = -1
	mode = Mode.NONE


## Cell centre in world space. Cells run 0..N-1 on x (west->east) and z (north->south).
func cell_pos(cell: Vector2i) -> Vector3:
	return Vector3(-HALF + TILE * (cell.x + 0.5), 0.0, -HALF + TILE * (cell.y + 0.5))


## Clear spots in the north half of the arena (2 m grid), used for enemy spawns.
func enemy_spawn_points() -> Array[Vector3]:
	var pts: Array[Vector3] = []
	var x := -HALF + 2.0
	while x <= HALF - 2.0:
		var z := -HALF + 2.0
		while z <= 0.0:
			var p := Vector3(x, 0, z)
			if is_free(p, 0.9):
				pts.append(p)
			z += 2.0
		x += 2.0
	return pts


func player_spawn_point(index: int) -> Vector3:
	var base := Vector3(-4.0 + 2.0 * (index % 5), 0.0, HALF - 4.0)
	if mode == Mode.TAVERN:
		base = Vector3(-1.0 + 1.8 * (index % 5), 0.0, 1.5)
	elif mode == Mode.LEVEL:
		base = room_center(0) + Vector3(-3.0 + 1.5 * (index % 5), 0.0, 1.5)
	return free_point_near(base, index, 0.7)


## True if a body of `radius` at p overlaps no wall, pillar, prop or rubble tile.
func is_free(p: Vector3, radius := 0.8) -> bool:
	var q := Vector2(p.x, p.z)
	for r in _blockers:
		if r.grow(radius).has_point(q):
			return false
	return true


## p if it is clear, otherwise the nearest clear spot found on growing rings around it (deterministic).
func free_point_near(p: Vector3, salt: int, radius := 0.8) -> Vector3:
	if is_free(p, radius):
		return p
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(Vector2i(roundi(p.x * 10), roundi(p.z * 10))) ^ salt
	for i in 60:
		var a := rng.randf() * TAU
		var q := p + Vector3(cos(a), 0.0, sin(a)) * (0.8 + i * 0.12)
		if is_free(q, radius):
			return q
	return p


func _block(center: Vector3, size_x: float, size_z: float) -> void:
	_blockers.append(Rect2(center.x - size_x / 2.0, center.z - size_z / 2.0, size_x, size_z))


func _piece(piece: String, pos: Vector3, rot_y_deg := 0.0) -> Node3D:
	if not _cache.has(piece):
		_cache[piece] = load(DUNGEON % piece)
	var scene: PackedScene = _cache[piece]
	var node: Node3D = scene.instantiate()
	node.position = pos
	node.rotation_degrees.y = rot_y_deg
	add_child(node)
	return node


func _box(size: Vector3, pos: Vector3, blocks_vision := false) -> void:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	if blocks_vision:
		body.collision_layer |= VISION_BLOCKER_LAYER
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	body.position = pos
	add_child(body)
	if pos.y >= 0.0:  # everything but the floor slab
		_block(pos, size.x, size.z)


func _build_floor() -> void:
	var variants := ["floor_tile_large", "floor_tile_large", "floor_tile_large", "floor_tile_large",
		"floor_tile_large_rocks", "floor_tile_big_grate"]
	for x in N:
		for z in N:
			var v: String = variants[_rng.randi() % variants.size()]
			_piece(v, cell_pos(Vector2i(x, z)), 90.0 * (_rng.randi() % 4))
			if v == "floor_tile_large_rocks":  # rubble is decoration only, but nothing should spawn in it
				_block(cell_pos(Vector2i(x, z)), TILE * 0.8, TILE * 0.8)
	_box(Vector3(TILE * N, 1.0, TILE * N), Vector3(0, -0.5, 0))


func _build_walls() -> void:
	var wall_variants := ["wall", "wall", "wall", "wall_cracked", "wall_window_open", "wall_arched"]
	var door_x := 1 + _rng.randi() % (N - 2)
	for i in N:
		var along := -HALF + TILE * (i + 0.5)
		# North wall (far from camera): full height, one doorway = level exit.
		var north_piece: String = "wall_doorway" if i == door_x else wall_variants[_rng.randi() % wall_variants.size()]
		_piece(north_piece, Vector3(along, 0, -HALF), 0.0)
		# West wall (far from camera): full height.
		_piece(wall_variants[_rng.randi() % wall_variants.size()], Vector3(-HALF, 0, along), 90.0)
		# South and east sides face the camera: low barriers so walls never hide players.
		_piece("barrier", Vector3(along, 0, HALF), 0.0)
		_piece("barrier", Vector3(HALF, 0, along), 90.0)
	for corner in [Vector3(-HALF, 0, -HALF), Vector3(HALF, 0, -HALF), Vector3(-HALF, 0, HALF), Vector3(HALF, 0, HALF)]:
		_piece("pillar", corner)
	# Collision for the four sides.
	_box(Vector3(TILE * N + 2, 4, 1), Vector3(0, 2, -HALF))
	_box(Vector3(TILE * N + 2, 4, 1), Vector3(0, 2, HALF))
	_box(Vector3(1, 4, TILE * N + 2), Vector3(-HALF, 2, 0))
	_box(Vector3(1, 4, TILE * N + 2), Vector3(HALF, 2, 0))
	# Torches on the far walls.
	for i in range(1, N, 2):
		var along := -HALF + TILE * (i + 0.5)
		_torch(Vector3(along, 2.2, -HALF + 0.5), 0.0)
		_torch(Vector3(-HALF + 0.5, 2.2, along), 90.0)


## Wall torch (torch_mounted + a small emissive flame). In a level room it starts unlit (see light_room()).
func _torch(pos: Vector3, rot_y: float) -> void:
	_piece("torch_mounted", pos, rot_y)
	var fwd := Vector3(0, 0, 1).rotated(Vector3.UP, deg_to_rad(rot_y))
	var flame := _flame(pos + Vector3(0, 0.8, 0) + fwd * 0.3, 1.0)
	var light := _omni(pos + Vector3(0, 0.6, 0) + fwd * 0.8, TORCH_ENERGY, TORCH_RANGE)
	_add_source(light, [], [flame])


func _build_pillars() -> void:
	var count := 3 + _rng.randi() % 3
	var tries := 0
	while pillar_cells.size() < count and tries < 50:
		tries += 1
		var c := Vector2i(1 + _rng.randi() % (N - 2), 1 + _rng.randi() % (N - 3))
		if c in pillar_cells or c == Vector2i(N / 2, N / 2):
			continue
		pillar_cells.append(c)
		_piece("pillar_decorated" if _rng.randf() < 0.3 else "pillar", cell_pos(c))
		_box(Vector3(1.5, 4, 1.5), cell_pos(c) + Vector3(0, 2, 0))


func _build_props() -> void:
	var props := ["barrel_large", "crates_stacked", "box_large", "barrel_small_stack", "box_stacked"]
	for i in 6:
		var along := -HALF + TILE * (_rng.randi() % N + 0.5)
		var on_north := _rng.randf() < 0.5
		var pos := Vector3(along, 0, -HALF + 1.6) if on_north else Vector3(-HALF + 1.6, 0, along)
		_piece(props[_rng.randi() % props.size()], pos, _rng.randf_range(0, 360))
		_box(Vector3(1.6, 2, 1.6), pos + Vector3(0, 1, 0))


# ---------------------------------------------------------------- tavern (lobby)

const TAV_W := 10.0  # half width (x), 5 tiles
const TAV_D := 8.0   # half depth (z), 4 tiles


func build_tavern() -> void:
	clear()
	mode = Mode.TAVERN
	# Floor: alternating light/dark planks.
	for ix in 5:
		for iz in 4:
			var piece := "floor_wood_large" if (ix + iz) % 2 == 0 else "floor_wood_large_dark"
			_piece(piece, Vector3(-TAV_W + 2.0 + 4.0 * ix, 0, -TAV_D + 2.0 + 4.0 * iz), 90.0 * ((ix * 3 + iz) % 2))
	_box(Vector3(TAV_W * 2, 1, TAV_D * 2), Vector3(0, -0.5, 0))

	# Far walls (north, west) full height; camera-side edges low barriers.
	var north := ["wall_shelves", "wall_window_open", "wall", "wall_window_open", "wall_shelves"]
	for i in 5:
		_piece(north[i], Vector3(-TAV_W + 2.0 + 4.0 * i, 0, -TAV_D), 0.0)
		_piece("barrier", Vector3(-TAV_W + 2.0 + 4.0 * i, 0, TAV_D), 0.0)
	var west := ["wall", "wall_doorway", "wall_window_open", "wall"]
	for i in 4:
		_piece(west[i], Vector3(-TAV_W, 0, -TAV_D + 2.0 + 4.0 * i), 90.0)
		if i != 2:
			_piece("barrier", Vector3(TAV_W, 0, -TAV_D + 2.0 + 4.0 * i), 90.0)
	for corner in [Vector3(-TAV_W, 0, -TAV_D), Vector3(TAV_W, 0, -TAV_D), Vector3(-TAV_W, 0, TAV_D), Vector3(TAV_W, 0, TAV_D)]:
		_piece("pillar", corner)
	_box(Vector3(TAV_W * 2 + 2, 4, 1), Vector3(0, 2, -TAV_D))
	_box(Vector3(TAV_W * 2 + 2, 4, 1), Vector3(0, 2, TAV_D))
	_box(Vector3(1, 4, TAV_D * 2 + 2), Vector3(-TAV_W, 2, 0))
	_box(Vector3(1, 4, 9), Vector3(TAV_W, 2, -4.5))
	_box(Vector3(1, 4, 5), Vector3(TAV_W, 2, 6.5))

	# Bar counter along the north wall, kegs behind it, stools in front.
	for x in [-6.0, -2.0]:
		_piece("table_long", Vector3(x, 0, -4.5), 90.0)
	_box(Vector3(8.0, 1.2, 2.0), Vector3(-4.0, 0.6, -4.5))
	_piece("bottle_A_brown", Vector3(-7.2, 1.0, -4.6))
	_piece("bottle_B_green", Vector3(-6.6, 1.0, -4.3))
	_piece("candle_triple", Vector3(-4.6, 1.0, -4.6))
	_piece("bottle_A_labeled_green", Vector3(-2.2, 1.0, -4.4))
	_piece("plate_stack", Vector3(-0.8, 1.0, -4.6))
	_piece("keg_decorated", Vector3(-5.2, 0, -6.6))
	_piece("barrel_large_decorated", Vector3(-1.2, 0, -6.7))
	_box(Vector3(7.0, 2.2, 2.0), Vector3(-3.5, 1.1, -6.6))
	for x in [-7.2, -5.6, -4.0, -2.4, -0.8]:
		_piece("stool", Vector3(x, 0, -3.0))

	# Dining tables with chairs.
	_dining_table("table_medium_tablecloth_decorated_B", Vector3(-5.5, 0, 2.0), 1.0)
	_dining_table("table_medium_tablecloth_decorated_B", Vector3(-5.5, 0, 6.0), 1.0)
	_piece("table_small_decorated_A", Vector3(-1.5, 0, 6.0))
	_box(Vector3(1.1, 1.2, 1.2), Vector3(-1.5, 0.6, 6.0))
	_piece("stool", Vector3(-2.4, 0, 6.0))
	_piece("stool", Vector3(-0.6, 0, 6.0))

	# War table: the room's map and rally point.
	war_table_pos = Vector3(5.5, 0, -3.0)
	_piece("table_long_tablecloth", war_table_pos, 90.0)
	_tavern_box(Vector3(2.0, 0.03, 1.12), war_table_pos + Vector3(0, 1.06, 0), Color("cfac70"))
	_tavern_box(Vector3(1.5, 0.013, 0.07), war_table_pos + Vector3(0, 1.08, -0.27), Color("795539"))
	_tavern_box(Vector3(0.95, 0.013, 0.06), war_table_pos + Vector3(0.17, 1.08, 0.02), Color("795539"))
	_piece("candle_triple", war_table_pos + Vector3(-1.29, 1.0, 0.2))
	_box(Vector3(4.2, 1.2, 2.2), war_table_pos + Vector3(0, 0.6, 0))
	_piece("banner_patternA_red", Vector3(4.0, 0, -TAV_D + 0.1))
	_piece("banner_patternA_red", Vector3(7.0, 0, -TAV_D + 0.1))
	_piece("chest_gold", Vector3(8.6, 0, -5.8), -30.0)
	var label := Label3D.new()
	label.text = "War Table"
	label.font_size = 64
	label.pixel_size = 0.012
	label.outline_size = 14
	label.modulate = Color(1.0, 0.85, 0.45)
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.position = war_table_pos + Vector3(0, 2.9, 0)
	add_child(label)
	var glow := OmniLight3D.new()
	glow.light_color = Color(1.0, 0.75, 0.4)
	glow.light_energy = 2.5
	glow.omni_range = 6.0
	glow.position = war_table_pos + Vector3(0, 2.5, 0.5)
	add_child(glow)

	# Corner clutter.
	_piece("barrel_small_stack", Vector3(-8.8, 0, 6.8))
	_piece("crates_stacked", Vector3(8.4, 0, 6.6), 20.0)
	_box(Vector3(2.2, 2, 2.2), Vector3(8.4, 1, 6.6))

	# Warm light: wall torches plus a hearth-like glow over the dining area.
	for x in [-6.0, 2.0, 6.0]:
		_torch(Vector3(x, 2.2, -TAV_D + 0.5), 0.0)
	for z in [-4.0, 4.0]:
		_torch(Vector3(-TAV_W + 0.5, 2.2, z), 90.0)
	var hearth := OmniLight3D.new()
	hearth.light_color = Color(1.0, 0.6, 0.3)
	hearth.light_energy = 1.6
	hearth.omni_range = 10.0
	hearth.position = Vector3(-4.0, 3.0, 4.0)
	add_child(hearth)
	_build_practice_yard()


func _build_practice_yard() -> void:
	const YARD_EDGE := 26.0
	var center := (TAV_W + YARD_EDGE) / 2.0
	_box(Vector3(YARD_EDGE - TAV_W, 1, TAV_D * 2), Vector3(center, -0.5, 0))
	_tavern_box(Vector3(YARD_EDGE - TAV_W, 0.3, TAV_D * 2), Vector3(center, -0.15, 0), Color("4d5840"))
	_tavern_box(Vector3(4.0, 0.06, 3.0), Vector3(TAV_W + 1.0, -0.024, 2), Color("978975"))
	_tavern_box(Vector3(10.0, 0.06, 7.0), Vector3(18, -0.024, 2), Color("8b6a4c"))
	_tavern_box(Vector3(9.7, 0.025, 6.7), Vector3(18, 0.009, 2), Color("a48762"))
	var stone := Color("655d54")
	for z in [-TAV_D, TAV_D]:
		_box(Vector3(16, 3, 0.6), Vector3(center, 1.5, z))
		_tavern_box(Vector3(16, 0.85, 0.7), Vector3(center, 0.425, z), stone)
		for x in [10.0, 14.0, 18.0, 22.0, 26.0]:
			_tavern_box(Vector3(0.85, 1.15, 0.85), Vector3(x, 0.575, z), stone.lightened(0.08))
	_box(Vector3(0.6, 3, 16), Vector3(YARD_EDGE, 1.5, 0))
	_tavern_box(Vector3(0.7, 0.85, 16), Vector3(YARD_EDGE, 0.425, 0), stone)
	for z in [-4.0, 0.0, 4.0]:
		_tavern_box(Vector3(0.85, 1.15, 0.85), Vector3(YARD_EDGE, 0.575, z), stone.lightened(0.08))
	_piece("barrel_small_stack", Vector3(23.8, 0, -5.8), 25)
	_piece("crates_stacked", Vector3(23.4, 0, 6.4), -16)
	for p in [Vector3(11.2, 0, -0.55), Vector3(11.2, 0, 4.6), Vector3(22.8, 0, -2.6)]:
		_standing_torch(p)
	_label(Vector3(12.1, 2.9, 2), "Practice Yard", Color("e7c48c"))
	practice_dummy = TRAINING_DUMMY.new()
	practice_dummy.position = Vector3(20.0, 0, 2.0)
	add_child(practice_dummy)


func _tavern_box(size: Vector3, pos: Vector3, color: Color) -> void:
	var model := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mesh.material = mat
	model.mesh = mesh
	model.position = pos
	add_child(model)


func _dining_table(piece: String, pos: Vector3, rot: float) -> void:
	_piece(piece, pos, rot)
	_box(Vector3(2.0, 1.2, 2.0), pos + Vector3(0, 0.6, 0))
	for off in [Vector3(-1.5, 0, 0), Vector3(1.5, 0, 0)]:
		_piece("chair", pos + off, 90.0 if off.x < 0 else -90.0)


# ---------------------------------------------------------------- campaign level (level_gen.gd layout)
## Open, cave-like levels (Dungeon Souls style). Every layout chunk becomes an "area": an irregular blob of
## floor tiles grown around a clear rectangular core (overlapping rects, ragged edges, a few pillars or rock
## clusters inside). Linked neighbours meet through a wide opening: a band OPENING_MIN..OPENING_MAX tiles wide
## runs from one area's centre to the other's, so the two areas flow into each other through a short wide
## passage. Areas never reach past AREA_REACH tiles from their centre, so unlinked neighbours always keep at
## least one empty tile between them and the walkable graph is exactly the layout's link graph.
## Every floor tile belongs to exactly one area (_floor[t] = chunk id): an area triggers when a player stands on
## one of its tiles (room_at). `rooms[i]` is the area's bounding rect; room_tiles(i) lists its tiles.

const CELL_PITCH := 12        # tiles between chunk centres on the layout grid
const AREA_REACH := 5         # an area's own tiles stay within this many tiles of its centre (2 * 5 + 1 < CELL_PITCH)
const OPENING_MIN := 2        # opening width between two linked areas, in tiles (8-16 m)
const OPENING_MAX := 4
const CORE_SIZE := {          # role -> clear core in tiles (always floor, never cluttered: centre, exit, chest, altar)
	"entry": Vector2i(4, 4), "corridor": Vector2i(4, 4), "ambush": Vector2i(5, 5), "arena": Vector2i(6, 6),
	"challenge": Vector2i(7, 7), "reviveshrine": Vector2i(4, 4), "loot": Vector2i(4, 4), "secret": Vector2i(4, 4),
	"exit": Vector2i(4, 4), "boss": Vector2i(7, 7), "shrine": Vector2i(4, 4), "hiddenboss": Vector2i(6, 6),
	"finalboss": Vector2i(8, 8),
}
const AREA_TILES := {         # role -> [min, max] own tiles an area grows to (old rooms: 16 / 36 / 64 plus hallways)
	"entry": [34, 42], "corridor": [34, 46], "ambush": [44, 56], "arena": [52, 64], "challenge": [68, 82],
	"reviveshrine": [30, 38], "loot": [26, 34], "secret": [26, 34], "exit": [34, 42], "boss": [70, 84],
	"shrine": [30, 38], "hiddenboss": [56, 68], "finalboss": [80, 94],
}
const BLOB_SIZE := [2, 4]     # side length in tiles of the overlapping rects an area grows from (min, max)
const RAGGED_ADD := 0.25      # chance an empty tile touching the area becomes floor (bumps)
const RAGGED_CUT := 0.3       # chance a corner tile (two open sides) is cut away (notches)
const ROCKS := {              # role -> [min, max] rock clusters (solid, on interior tiles)
	"entry": [0, 1], "corridor": [1, 2], "ambush": [1, 1], "arena": [0, 1], "challenge": [2, 3], "loot": [0, 1],
	"secret": [0, 1], "exit": [0, 1], "boss": [0, 1], "hiddenboss": [1, 1],
}
const REGION_FLOORS := [
	["floor_dirt_large", "floor_dirt_large", "floor_tile_large", "floor_dirt_large_rocky"],
	["floor_tile_large", "floor_tile_large", "floor_tile_big_grate", "floor_tile_large_rocks"],
	["floor_tile_large", "floor_tile_large", "floor_tile_large", "floor_tile_big_grate", "floor_tile_large_rocks"],
]
const REGION_WALLS := [
	["wall", "wall", "wall_cracked", "wall_broken", "wall_window_open"],
	["wall", "wall", "wall_cracked", "wall_arched", "wall_archedwindow_open"],
	["wall", "wall", "wall_window_open", "wall_arched", "wall_cracked"],
]
const REGION_BANNERS := ["banner_patternA_red", "banner_patternB_blue", "banner_shield_yellow"]
const ALTAR := preload("res://scripts/altar.gd")  # sacrificial revive altar visuals (revive agent owns it)
const RUBBLE_FLOORS := ["floor_dirt_large_rocky", "floor_tile_large_rocks"]
const DIRS4 := [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]

var layout: Dictionary = {}           # the level_gen.gd layout being shown
var rooms: Array[Rect2i] = []         # chunk index -> bounding rect of the area's tiles
var exit_marker: Node3D               # glowing ring in the last chunk; visible once the exit is open
var _floor := {}                      # Vector2i tile -> chunk index (area) owning it
var _solid := {}                      # Vector2i tile -> true: blocked for enemy pathing (pillars, rocks, cover)
var _area_tiles: Array = []           # chunk index -> Array[Vector2i]
var _cores: Array[Rect2i] = []        # chunk index -> clear core rect (room_center is its middle)
var _reserved := {}                   # Vector2i -> true: core and opening-band tiles, kept free of obstacles
var _wall_used := {}                  # Vector3i(tile x, tile y, side) -> true: a banner / torch hangs there
var _astar: AStarGrid2D

# Room lights: in a level every area's torches and candles start unlit; rooms.gd calls light_room()
# on every peer when the party first walks in. Outside levels (tavern, practice) lights are always on.
const TORCH_ENERGY := 2.2
const TORCH_RANGE := 9.0
const CANDLE_ENERGY := 1.1
const CANDLE_RANGE := 5.0
const BRAZIER_ENERGY := 2.6       # standing torches in challenge areas
const BRAZIER_RANGE := 11.0
const BRAZIER_SCALE := 2.0
const FILL_ENERGY := 0.55         # soft overhead light per area, comes on last
const FLAME_COLOR := Color(1.0, 0.55, 0.18)
const LIGHT_COLOR := Color(1.0, 0.62, 0.3)
const LIGHT_FADE := 0.45          # s: each light's fade-in
var room_lights := {}             # chunk index -> Array of {light, energy, off: Array[Node3D], on: Array[Node3D], last}
var _lit_rooms := {}              # chunk index -> true once light_room() ran
var _light_room := -1             # chunk whose fixtures are being placed (-1: lights start on)
var _light_tweens: Array[Tween] = []
var _flame_mat: StandardMaterial3D


func build_level(level_layout: Dictionary, level_seed: int) -> void:
	clear()
	mode = Mode.LEVEL
	layout = level_layout
	_rng.seed = level_seed
	var region: int = layout.region
	var n: int = layout.chunks.size()
	_area_tiles.resize(n)
	var shapes: Array = []
	var necks: Array = []  # chunk -> [[direction, across start, width], ...] for its links
	for c in layout.chunks:
		var size: Vector2i = CORE_SIZE[c.role]
		var centre: Vector2i = c.cell * CELL_PITCH
		_cores.append(Rect2i(centre - size / 2, size))
		shapes.append({})
		necks.append([])
	# Opening bands between linked areas: centre to centre, OPENING_MIN..OPENING_MAX tiles wide. Every core is
	# at least 4 tiles across around its centre (-2..+1), so the band always starts inside both cores.
	var bands: Array = []  # [a, b, Array[Vector2i] tiles, direction a -> b]
	for l in layout.links:
		var a: Dictionary = layout.chunks[l[0]]
		var b: Dictionary = layout.chunks[l[1]]
		var d: Vector2i = b.cell - a.cell
		var side := Vector2i(absi(d.y), absi(d.x))  # across the band
		var w := OPENING_MIN + _rng.randi() % (OPENING_MAX - OPENING_MIN + 1)
		var start := -2 + _rng.randi() % (5 - w)  # band covers start .. start + w - 1 across (within -2..1)
		var tiles: Array[Vector2i] = []
		for k in CELL_PITCH + 1:
			for s in w:
				tiles.append(a.cell * CELL_PITCH + d * k + side * (start + s))
		bands.append([a.id, b.id, tiles, d])
		necks[a.id].append([d, start, w])
		necks[b.id].append([-d, start, w])
	for c in layout.chunks:
		shapes[c.id] = _grow_area(c, necks[c.id])
	# Band tiles: the half nearer each centre belongs to that area (and is reserved: openings stay clear).
	for band in bands:
		var a_cell: Vector2i = layout.chunks[band[0]].cell
		var d: Vector2i = band[3]
		for t: Vector2i in band[2]:
			var off: Vector2i = t - a_cell * CELL_PITCH
			var k: int = off.x * d.x + off.y * d.y
			var owner: int = band[0] if k <= CELL_PITCH / 2 - 1 else band[1]
			shapes[owner][t] = true
			_reserved[t] = true
	for c in layout.chunks:
		var shape: Dictionary = shapes[c.id]
		var tiles: Array[Vector2i] = []
		var lo := Vector2i(1 << 20, 1 << 20)
		var hi := -lo
		for t: Vector2i in shape:
			_floor[t] = c.id
			tiles.append(t)
			lo = Vector2i(mini(lo.x, t.x), mini(lo.y, t.y))
			hi = Vector2i(maxi(hi.x, t.x), maxi(hi.y, t.y))
		tiles.sort()
		_area_tiles[c.id] = tiles
		rooms.append(Rect2i(lo, hi - lo + Vector2i.ONE))
		var core := _cores[c.id]
		for x in range(core.position.x, core.end.x):
			for y in range(core.position.y, core.end.y):
				_reserved[Vector2i(x, y)] = true
	_build_level_floor(region)
	_build_level_walls(region)
	for c in layout.chunks:
		_furnish(c, region)
	_build_astar()


## One area's own tiles (before the opening bands are added): the core, a wide neck towards every linked
## neighbour (so the openings are short), overlapping rects grown from what is there until the role's tile
## target, ragged bumps and notches, then only what is still connected to the core.
func _grow_area(c: Dictionary, links: Array) -> Dictionary:
	var core := _cores[c.id]
	var centre: Vector2i = c.cell * CELL_PITCH
	var box := Rect2i(centre - Vector2i(AREA_REACH, AREA_REACH), Vector2i.ONE * (AREA_REACH * 2 + 1))
	var shape := {}
	var fill := func(pos: Vector2i, size: Vector2i) -> void:
		for x in range(pos.x, pos.x + size.x):
			for y in range(pos.y, pos.y + size.y):
				if box.has_point(Vector2i(x, y)):
					shape[Vector2i(x, y)] = true
	var span: Array = AREA_TILES[c.role]
	var target: int = span[0] + _rng.randi() % (span[1] - span[0] + 1)
	# Body: the core grown 0-2 tiles on each side, kept under ~70% of the target (blobs add the rest).
	var g: Array[int] = [_rng.randi() % 3, _rng.randi() % 3, _rng.randi() % 3, _rng.randi() % 3]  # left, top, right, bottom
	while (core.size.x + g[0] + g[2]) * (core.size.y + g[1] + g[3]) > target * 0.7 and g.max() > 0:
		var k := _rng.randi() % 4
		g[k] = maxi(g[k] - 1, 0)
	var body := core.grow_individual(g[0], g[1], g[2], g[3]).intersection(box)
	fill.call(body.position, body.size)
	# Necks: up to a tile wider than the opening on each side, reaching (almost) the area's edge.
	for l: Array in links:
		var d: Vector2i = l[0]
		var side := Vector2i(absi(d.y), absi(d.x))
		var a0: int = l[1] - _rng.randi() % 2
		var a1: int = l[1] + l[2] - 1 + _rng.randi() % 2
		var reach := AREA_REACH - (1 if _rng.randf() < 0.3 else 0)
		for k in reach + 1:
			for s in range(a0, a1 + 1):
				var t: Vector2i = centre + d * k + side * s
				if box.has_point(t):
					shape[t] = true
	for b in 24:
		if shape.size() >= target:
			break
		var keys: Array = shape.keys()
		keys.sort()
		var anchor: Vector2i = keys[_rng.randi() % keys.size()]
		var size := Vector2i(BLOB_SIZE[0] + _rng.randi() % (BLOB_SIZE[1] - BLOB_SIZE[0] + 1),
			BLOB_SIZE[0] + _rng.randi() % (BLOB_SIZE[1] - BLOB_SIZE[0] + 1))
		fill.call(anchor - Vector2i(_rng.randi() % size.x, _rng.randi() % size.y), size)
	# Ragged edge: bumps out, notches in at corners (never into the core).
	var bumps: Array[Vector2i] = []
	var tiles: Array = shape.keys()
	tiles.sort()
	for t: Vector2i in tiles:
		for d: Vector2i in DIRS4:
			var o := t + d
			if box.has_point(o) and not shape.has(o) and not bumps.has(o):
				bumps.append(o)
	for o in bumps:
		if _rng.randf() < RAGGED_ADD:
			shape[o] = true
	tiles = shape.keys()
	tiles.sort()
	for t: Vector2i in tiles:
		if core.has_point(t):
			continue
		var open_x := not shape.has(t + Vector2i(1, 0)) or not shape.has(t + Vector2i(-1, 0))
		var open_y := not shape.has(t + Vector2i(0, 1)) or not shape.has(t + Vector2i(0, -1))
		if open_x and open_y and _rng.randf() < RAGGED_CUT:
			shape.erase(t)
	# Keep what is connected to the core.
	var keep := {}
	var todo: Array[Vector2i] = [core.position]
	keep[core.position] = true
	while not todo.is_empty():
		var t: Vector2i = todo.pop_back()
		for d: Vector2i in DIRS4:
			var o: Vector2i = t + d
			if shape.has(o) and not keep.has(o):
				keep[o] = true
				todo.append(o)
	return keep


func is_level() -> bool:
	return mode == Mode.LEVEL


## World position of a tile's centre.
func tile_pos(t: Vector2i) -> Vector3:
	return Vector3((t.x + 0.5) * TILE, 0.0, (t.y + 0.5) * TILE)


func tile_of(p: Vector3) -> Vector2i:
	return Vector2i(floori(p.x / TILE), floori(p.z / TILE))


## Middle of area i's clear core (always walkable floor).
func room_center(i: int) -> Vector3:
	if i < 0 or i >= _cores.size():
		return Vector3.ZERO
	var r := _cores[i]
	return Vector3((r.position.x + r.size.x / 2.0) * TILE, 0.0, (r.position.y + r.size.y / 2.0) * TILE)


## Area i's floor tiles (sorted). Empty outside levels.
func room_tiles(i: int) -> Array[Vector2i]:
	if i < 0 or i >= _area_tiles.size():
		return []
	return _area_tiles[i]


## The clear core rect of area i (tiles).
func room_core(i: int) -> Rect2i:
	return _cores[i] if i >= 0 and i < _cores.size() else Rect2i()


## Area whose tiles contain p, or -1 (outside / not a level). Tile membership, not rects.
func room_at(p: Vector3) -> int:
	if mode != Mode.LEVEL:
		return -1
	return _floor.get(tile_of(p), -1)


func chunk_name_at(p: Vector3) -> String:
	var i := room_at(p)
	return layout.chunks[i].name if i >= 0 else ""


## Clear spots on a 2 m grid over area i's tiles, at least `min_dist` from `away` (the players who walked in).
func room_spawn_points(i: int, away: Array, min_dist := 6.0) -> Array[Vector3]:
	var pts: Array[Vector3] = []
	for t in room_tiles(i):
		if _solid.has(t):
			continue
		for ox in [1.0, 3.0]:
			for oz in [1.0, 3.0]:
				var p := Vector3(t.x * TILE + ox, 0, t.y * TILE + oz)
				var ok := is_free(p, 0.9)
				for a: Vector3 in away:
					if Vector2(a.x - p.x, a.z - p.z).length() < min_dist:
						ok = false
				if ok:
					pts.append(p)
	return pts


## Where an enemy at `from` should head to reach `to`: straight if nothing is in the way,
## otherwise the next tile on the grid path (AStarGrid2D over the floor tiles).
func next_waypoint(from: Vector3, to: Vector3) -> Vector3:
	if mode != Mode.LEVEL or _astar == null:
		return to
	var a := tile_of(from)
	var b := tile_of(to)
	if a == b or line_clear(from, to):
		return to
	if not _astar.is_in_boundsv(a) or not _astar.is_in_boundsv(b) or _astar.is_point_solid(b):
		return to
	var path := _astar.get_id_path(a, b, true)
	if path.size() < 2:
		return to
	var wp := tile_pos(path[1])
	for k in range(2, mini(path.size(), 5)):
		if line_clear(from, tile_pos(path[k])):
			wp = tile_pos(path[k])
	return wp


## True if a 1.2 m wide body can walk straight from a to b over floor tiles (ignores props).
func line_clear(a: Vector3, b: Vector3) -> bool:
	var d := Vector2(b.x - a.x, b.z - a.z)
	var steps := maxi(1, ceili(d.length() / 0.5))
	for i in steps + 1:
		var p := Vector2(a.x, a.z) + d * (float(i) / steps)
		for off in [Vector2(0.6, 0.6), Vector2(-0.6, 0.6), Vector2(0.6, -0.6), Vector2(-0.6, -0.6)]:
			var q: Vector2 = p + off
			var t := Vector2i(floori(q.x / TILE), floori(q.y / TILE))
			if not _floor.has(t) or _solid.has(t):
				return false
	return true


func set_exit_open(open: bool) -> void:
	if exit_marker:
		exit_marker.visible = open


func exit_pos() -> Vector3:
	return room_center(_last_main())


func _last_main() -> int:
	var last := 0
	for c in layout.chunks:
		if c.main:
			last = c.id
	return last


func _build_level_floor(region: int) -> void:
	var lo := Vector2i(1 << 20, 1 << 20)
	var hi := -lo
	var floors: Array = REGION_FLOORS[region]
	var tiles: Array = _floor.keys()
	tiles.sort()
	for t: Vector2i in tiles:
		lo = Vector2i(mini(lo.x, t.x), mini(lo.y, t.y))
		hi = Vector2i(maxi(hi.x, t.x), maxi(hi.y, t.y))
		var chunk: int = _floor[t]
		var piece: String = floors[_rng.randi() % floors.size()]
		if layout.chunks[chunk].role == "challenge":
			piece = "floor_dirt_large_rocky" if _rng.randf() < 0.15 else "floor_dirt_large"
		if piece in RUBBLE_FLOORS and _cores[chunk].has_point(t):
			piece = floors[0]  # cores stay clean (chests, altar, exit, spawns)
		_piece(piece, tile_pos(t), 90.0 * (_rng.randi() % 4))
		if piece in RUBBLE_FLOORS:  # decoration only, but nothing should spawn in it
			_block(tile_pos(t), TILE * 0.8, TILE * 0.8)
	# One slab under everything; walls keep everyone on the floor tiles.
	var size := Vector3((hi.x - lo.x + 1) * TILE, 1.0, (hi.y - lo.y + 1) * TILE)
	var mid := Vector3((lo.x + hi.x + 1) * TILE / 2.0, -0.5, (lo.y + hi.y + 1) * TILE / 2.0)
	_box(size, mid)


## Walls wherever floor meets empty space (never between two areas: they meet through open floor).
## North/west edges (far from the camera) get full walls, south/east edges low barriers so walls never hide
## the players. "challenge" areas use barriers all round.
func _build_level_walls(region: int) -> void:
	var walls: Array = REGION_WALLS[region]
	var corners := {}  # vertex (tile corner) -> true if a full wall touches it
	var tiles: Array = _floor.keys()
	tiles.sort()
	for t: Vector2i in tiles:
		var chunk: int = _floor[t]
		var open_room: bool = layout.chunks[chunk].role == "challenge"
		var x0 := t.x * TILE
		var z0 := t.y * TILE
		if not _floor.has(t + Vector2i(0, -1)):  # north
			var full := not open_room
			_piece(walls[_rng.randi() % walls.size()] if full else "barrier", Vector3(x0 + TILE / 2, 0, z0), 0.0)
			_box(Vector3(TILE, 4, 1), Vector3(x0 + TILE / 2, 2, z0), true)
			corners[Vector2i(t.x, t.y)] = corners.get(Vector2i(t.x, t.y), false) or full
			corners[Vector2i(t.x + 1, t.y)] = corners.get(Vector2i(t.x + 1, t.y), false) or full
		if not _floor.has(t + Vector2i(-1, 0)):  # west
			var full := not open_room
			_piece(walls[_rng.randi() % walls.size()] if full else "barrier", Vector3(x0, 0, z0 + TILE / 2), 90.0)
			_box(Vector3(1, 4, TILE), Vector3(x0, 2, z0 + TILE / 2), true)
			corners[Vector2i(t.x, t.y)] = corners.get(Vector2i(t.x, t.y), false) or full
			corners[Vector2i(t.x, t.y + 1)] = corners.get(Vector2i(t.x, t.y + 1), false) or full
		if not _floor.has(t + Vector2i(0, 1)):  # south
			_piece("barrier", Vector3(x0 + TILE / 2, 0, z0 + TILE), 0.0)
			_box(Vector3(TILE, 4, 1), Vector3(x0 + TILE / 2, 2, z0 + TILE), true)
			corners[Vector2i(t.x, t.y + 1)] = corners.get(Vector2i(t.x, t.y + 1), false)
			corners[Vector2i(t.x + 1, t.y + 1)] = corners.get(Vector2i(t.x + 1, t.y + 1), false)
		if not _floor.has(t + Vector2i(1, 0)):  # east
			_piece("barrier", Vector3(x0 + TILE, 0, z0 + TILE / 2), 90.0)
			_box(Vector3(1, 4, TILE), Vector3(x0 + TILE, 2, z0 + TILE / 2), true)
			corners[Vector2i(t.x + 1, t.y)] = corners.get(Vector2i(t.x + 1, t.y), false)
			corners[Vector2i(t.x + 1, t.y + 1)] = corners.get(Vector2i(t.x + 1, t.y + 1), false)
	# Posts where wall runs meet or end (skips straight runs between two walls of the same line).
	for v: Vector2i in corners:
		var fl := [_floor.has(v + Vector2i(-1, -1)), _floor.has(v + Vector2i(0, -1)),
			_floor.has(v + Vector2i(-1, 0)), _floor.has(v)]
		var n: int = fl.count(true)
		var straight: bool = (fl[0] == fl[1] and fl[2] == fl[3]) or (fl[0] == fl[2] and fl[1] == fl[3])
		if n == 4 or (n == 2 and straight):
			continue
		_piece("pillar" if corners[v] else "barrier_column", Vector3(v.x * TILE, 0, v.y * TILE))


## Area contents per role. Obstacles (pillars, rocks, cover) only go on tiles off the core and the opening
## bands, and each one is kept only if the area's free tiles stay connected.
func _furnish(c: Dictionary, region: int) -> void:
	_light_room = c.id
	var i: int = c.id
	var core := _cores[i]
	var centre := room_center(i)
	var spots := _obstacle_tiles(i)
	match c.role:
		"arena", "boss", "finalboss", "hiddenboss":
			# Pillars: the core's inset corners first (symmetric hall), arena areas add some off-core ones.
			var inset: Array[Vector2i] = []
			if core.size.x >= 6:
				inset = [core.position + Vector2i(1, 1), Vector2i(core.end.x - 2, core.position.y + 1),
					Vector2i(core.position.x + 1, core.end.y - 2), core.end - Vector2i(2, 2)]
			var count := 4 if c.role != "arena" else 2 + _rng.randi() % 3
			var cands: Array[Vector2i] = inset.duplicate()
			if c.role == "arena":
				_shuffle(cands)
				cands = cands.slice(0, 2)
				cands.append_array(spots)
			var placed := 0
			for t in cands:
				if placed >= count:
					break
				if _try_solid(i, t):
					var deco: bool = c.role != "arena" or _rng.randf() < 0.3
					_piece("pillar_decorated" if deco else "pillar", tile_pos(t))
					_box(Vector3(1.5, 4, 1.5), tile_pos(t) + Vector3(0, 2, 0), true)
					placed += 1
		"ambush":
			var cover := ["crates_stacked", "barrel_large", "box_stacked", "barrel_small_stack", "table_long_broken"]
			var placed := 0
			for t in spots:
				if placed >= 3 + _rng.randi() % 2:
					break
				if _try_solid(i, t):
					_piece(cover[_rng.randi() % cover.size()], tile_pos(t), _rng.randf_range(0, 360))
					_box(Vector3(2.2, 2, 2.2), tile_pos(t) + Vector3(0, 1, 0))
					placed += 1
		"entry":
			_banner(i, REGION_BANNERS[region], centre.x - 6.0)
			_corner_prop(i, "barrel_small_stack")
		"loot", "secret":
			# The chest itself is spawned by loot.gd once the area is cleared (chest_spot()).
			var chest_pos := chest_spot(i)
			_block(chest_pos, 1.8, 1.4)
			_piece("coin_stack_large", chest_pos + Vector3(-1.6, 0, 0.4))
		"reviveshrine":
			var altar := shrine_pos(i)
			add_child(ALTAR.build(altar, region))
			_box(Vector3(2.2, 4, 1.6), altar + Vector3(0, 2, -0.2))  # collision for players and enemies
			for sx in [-2.8, 2.8]:
				_candles(altar + Vector3(sx, 0, 0.2))
		"shrine":
			_piece("column", centre + Vector3(0, 0, -2.5))
			_box(Vector3(1.4, 4, 1.4), centre + Vector3(0, 2, -2.5))
			_candles(centre + Vector3(-1.2, 0, -2.0))
			_candles(centre + Vector3(1.2, 0, -2.0))
			_label(centre + Vector3(0, 3.2, -2.5), "Shrine", Color(0.8, 0.7, 1.0))
		"corridor":
			_corner_prop(i, ["barrel_large", "box_large", "crates_stacked"][_rng.randi() % 3])
	# Cave look: a few rock clusters on interior tiles.
	var rocks: Array = ROCKS.get(c.role, [0, 0])
	var want: int = rocks[0] + _rng.randi() % (rocks[1] - rocks[0] + 1)
	for t in _obstacle_tiles(i):
		if want <= 0:
			break
		if _try_solid(i, t):
			_rock(tile_pos(t))
			want -= 1
	if c.role in ["boss", "finalboss", "hiddenboss"]:
		for dx in [-10.0, 10.0]:
			_banner(i, REGION_BANNERS[region], centre.x + dx)
	_room_fixtures(c)
	_light_room = -1
	if c.main and c.id == _last_main():
		_build_exit(centre + Vector3(0, 0, 2.0))


## Interior tiles of area i that may take an obstacle: off the core and the opening bands, all eight
## neighbours floor of the same area (never against a wall, so no pockets), shuffled.
func _obstacle_tiles(i: int) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for t in room_tiles(i):
		if _reserved.has(t) or _solid.has(t):
			continue
		var ok := true
		for dx in range(-1, 2):
			for dy in range(-1, 2):
				if _floor.get(t + Vector2i(dx, dy), -1) != i:
					ok = false
		if ok:
			out.append(t)
	_shuffle(out)
	return out


## Marks t solid if area i's free tiles stay connected; returns whether it did.
func _try_solid(i: int, t: Vector2i) -> bool:
	if _solid.has(t) or _floor.get(t, -1) != i:
		return false
	_solid[t] = true
	var tiles := room_tiles(i)
	var start := tile_of(room_center(i))
	var free := 0
	for u in tiles:
		if not _solid.has(u):
			free += 1
	var seen := {start: true}
	var todo: Array[Vector2i] = [start]
	while not todo.is_empty():
		var u: Vector2i = todo.pop_back()
		for d: Vector2i in DIRS4:
			var o: Vector2i = u + d
			if not seen.has(o) and _floor.get(o, -1) == i and not _solid.has(o):
				seen[o] = true
				todo.append(o)
	if seen.size() != free:
		_solid.erase(t)
		return false
	return true


## A rock cluster on a solid tile: two rubble heaps (KayKit rubble_half, 4 x 3 m, origin at one end) scaled down,
## centred and turned, about 2.8 m across; collision box to match.
func _rock(pos: Vector3) -> void:
	for k in 2:
		var sc := 0.7 if k == 0 else 0.45
		var a := 90.0 * (_rng.randi() % 4) + _rng.randf_range(-12.0, 12.0) + 90.0 * k
		var dir := Vector3(1, 0, 0).rotated(Vector3.UP, deg_to_rad(a))
		var heap := _piece("rubble_half", pos - dir * 2.0 * sc + (Vector3(0.5, 0, 0.5) if k == 1 else Vector3.ZERO), a)
		heap.scale = Vector3.ONE * sc
	_box(Vector3(2.8, 2.4, 2.8), pos + Vector3(0, 1.2, 0))


## Tiles of area i with a wall on side d (no floor beyond it).
func _wall_tiles(i: int, d: Vector2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for t in room_tiles(i):
		if not _floor.has(t + d) and not _wall_used.has(Vector3i(t.x, t.y, d.x * 2 + d.y)):
			out.append(t)
	return out


## Banner on area i's north wall, the free spot nearest to world x `near_x`.
func _banner(i: int, piece: String, near_x: float) -> void:
	var walls := _wall_tiles(i, Vector2i(0, -1))
	if walls.is_empty():
		return
	var best: Vector2i = walls[0]
	for t in walls:
		if absf(tile_pos(t).x - near_x) < absf(tile_pos(best).x - near_x):
			best = t
	_wall_used[Vector3i(best.x, best.y, -1)] = true
	_piece(piece, Vector3(tile_pos(best).x, 0, best.y * TILE + 0.1))


## A prop in a concave corner of area i (off the core).
func _corner_prop(i: int, piece: String) -> void:
	for spot in _corner_spots(i, 1.4):
		if not _cores[i].has_point(tile_of(spot)) and is_free(spot, 0.6):
			_piece(piece, spot, _rng.randf_range(0, 360))
			_box(Vector3(1.6, 2, 1.6), spot + Vector3(0, 1, 0))
			return


## Points `inset` m from both walls in area i's concave corners (two walls meeting), shuffled.
func _corner_spots(i: int, inset: float) -> Array[Vector3]:
	var out: Array[Vector3] = []
	for t in room_tiles(i):
		for dx in [-1, 1]:
			for dy in [-1, 1]:
				if not _floor.has(t + Vector2i(dx, 0)) and not _floor.has(t + Vector2i(0, dy)):
					out.append(tile_pos(t) + Vector3(dx * (TILE / 2 - inset), 0, dy * (TILE / 2 - inset)))
	_shuffle(out)
	return out


## Up to n of `cands` (tiles), each at least min_d tiles from the ones already picked.
func _spread(cands: Array, n: int, min_d: float) -> Array:
	_shuffle(cands)
	var out: Array = []
	for t: Vector2i in cands:
		if out.size() >= n:
			break
		var ok := true
		for o: Vector2i in out:
			if Vector2(t - o).length() < min_d:
				ok = false
		if ok:
			out.append(t)
	return out


## Light fixtures of one area: wall torches spread along its full north/west walls, candle clusters in its
## concave corners, standing torches (braziers) in challenge areas, and a soft overhead fill light that comes on last.
func _room_fixtures(c: Dictionary) -> void:
	var i: int = c.id
	var tiles := room_tiles(i)
	var r := rooms[i]
	var centre := room_center(i)
	if c.role == "challenge":  # barriers all round: braziers at the far ends, candles along the edges
		var ends := [tiles[0], tiles[0], tiles[0], tiles[0]]
		for t in tiles:
			if t.x + t.y < ends[0].x + ends[0].y: ends[0] = t
			if t.x + t.y > ends[1].x + ends[1].y: ends[1] = t
			if t.x - t.y < ends[2].x - ends[2].y: ends[2] = t
			if t.x - t.y > ends[3].x - ends[3].y: ends[3] = t
		var done := {}
		for t: Vector2i in ends:
			if not done.has(t) and is_free(tile_pos(t), 0.6):
				done[t] = true
				_standing_torch(tile_pos(t))
		var k := 0
		for spot in _corner_spots(i, 1.2):
			if k >= 4:
				break
			if is_free(spot, 0.5):
				_candles(spot)
				k += 1
	else:
		var want := clampi(tiles.size() / 14, 2, 5)
		for t: Vector2i in _spread(_wall_tiles(i, Vector2i(0, -1)), want, 2.5):
			_wall_used[Vector3i(t.x, t.y, -1)] = true
			_torch(Vector3(tile_pos(t).x, 2.2, t.y * TILE + 0.5), 0.0)
		for t: Vector2i in _spread(_wall_tiles(i, Vector2i(-1, 0)), 1 if tiles.size() < 40 else 2, 3.0):
			if _floor.has(t + Vector2i(0, -1)):  # corner tiles: the north torch lights it
				_wall_used[Vector3i(t.x, t.y, -2)] = true
				_torch(Vector3(t.x * TILE + 0.5, 2.2, tile_pos(t).z), 90.0)
		var k := 0
		for spot in _corner_spots(i, 1.3):
			if k >= 3:
				break
			if is_free(spot, 0.5) and spot.z > centre.z - 2.0 * TILE:  # mostly the camera-side corners
				_candles(spot)
				k += 1
		if k == 0:
			for spot in _corner_spots(i, 1.3):
				if is_free(spot, 0.5):
					_candles(spot)
					break
	var big := maxf(r.size.x, r.size.y)
	var fill := _omni(centre + Vector3(0, 7.0, 0), FILL_ENERGY * (1.0 + (big - 4.0) / 8.0) * (1.4 if c.role == "challenge" else 1.0),
		big * TILE * 0.75)
	fill.light_color = Color(1.0, 0.8, 0.6) if c.role != "challenge" else Color(0.8, 0.82, 1.0)
	_add_source(fill, [], [], true)


## A cluster of 2-3 candles (one light). Unlit models swap to the KayKit lit versions when the room lights up.
func _candles(pos: Vector3) -> void:
	var off: Array = []
	var on: Array = []
	var count := 2 + _rng.randi() % 2
	for k in count:
		var thin := k > 0 and _rng.randf() < 0.6
		var a := TAU * k / count + _rng.randf_range(-0.4, 0.4)
		var p := pos + Vector3(cos(a), 0, sin(a)) * (0.0 if k == 0 else 0.32)
		var rot := _rng.randf_range(0, 360)
		var unlit := _piece("candle_thin" if thin else "candle", p, rot)
		var lit := _piece("candle_thin_lit" if thin else "candle_lit", p, rot)
		if k == 0:
			unlit.scale = Vector3.ONE * 1.25
			lit.scale = Vector3.ONE * 1.25
		off.append(unlit)
		on.append(lit)
	_block(pos, 1.0, 1.0)
	_add_source(_omni(pos + Vector3(0, 1.4, 0), CANDLE_ENERGY, CANDLE_RANGE), off, on)


## Standing torch ("brazier") on the floor: the KayKit torch scaled up, swapping to torch_lit.
func _standing_torch(pos: Vector3) -> void:
	var base := pos + Vector3(0, 0.395 * BRAZIER_SCALE, 0)
	var unlit := _piece("torch", base)
	var lit := _piece("torch_lit", base)
	unlit.scale = Vector3.ONE * BRAZIER_SCALE
	lit.scale = Vector3.ONE * BRAZIER_SCALE
	_box(Vector3(0.7, 2.0, 0.7), pos + Vector3(0, 1.0, 0))
	var flame := _flame(pos + Vector3(0, (0.395 + 0.78) * BRAZIER_SCALE, 0), 1.6)
	_add_source(_omni(pos + Vector3(0, 3.0, 0), BRAZIER_ENERGY, BRAZIER_RANGE), [unlit], [lit, flame])


## Small emissive flame (glows with the environment's glow).
func _flame(pos: Vector3, size: float) -> MeshInstance3D:
	if _flame_mat == null:
		_flame_mat = StandardMaterial3D.new()
		_flame_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_flame_mat.albedo_color = Color(1.0, 0.78, 0.4)
		_flame_mat.emission_enabled = true
		_flame_mat.emission = FLAME_COLOR
		_flame_mat.emission_energy_multiplier = 4.0
	var m := MeshInstance3D.new()
	var mesh := SphereMesh.new()
	mesh.radius = 0.09 * size
	mesh.height = 0.3 * size
	mesh.radial_segments = 8
	mesh.rings = 4
	m.mesh = mesh
	m.material_override = _flame_mat
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	m.position = pos
	add_child(m)
	return m


func _omni(pos: Vector3, energy: float, light_range: float) -> OmniLight3D:
	var light := OmniLight3D.new()
	light.light_color = LIGHT_COLOR
	light.light_energy = energy
	light.omni_range = light_range
	light.position = pos
	add_child(light)
	return light


## Registers a light (and the models to swap) with the room being furnished; outside a level room it stays on.
func _add_source(light: OmniLight3D, off: Array, on: Array, last := false) -> void:
	if _light_room < 0:
		for n: Node3D in off:
			n.visible = false
		return
	if not room_lights.has(_light_room):
		room_lights[_light_room] = []
	room_lights[_light_room].append({"light": light, "energy": light.light_energy, "off": off, "on": on, "last": last, "lit": false})
	light.light_energy = 0.0
	light.visible = false
	for n: Node3D in on:
		n.visible = false


## Every peer: light room i's fixtures. They come on one after another, nearest to `from` first, spread over
## `duration` s (0 = all at once, e.g. for a late joiner); the overhead fill light comes on last.
func light_room(i: int, from: Vector3, duration := 1.0) -> void:
	if _lit_rooms.has(i):
		return
	_lit_rooms[i] = true
	var srcs: Array = room_lights.get(i, []).duplicate()
	srcs.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a.last != b.last:
			return b.last
		return a.light.position.distance_squared_to(from) < b.light.position.distance_squared_to(from))
	if duration <= 0.0 or srcs.is_empty():
		for s: Dictionary in srcs:
			_switch_on(s)
			s.light.light_energy = s.energy
		return
	var tw := create_tween().set_parallel(true)
	_light_tweens.append(tw)
	for k in srcs.size():
		var s: Dictionary = srcs[k]
		var delay := duration * k / maxf(1.0, srcs.size() - 1.0) * 0.85
		tw.tween_callback(_switch_on.bind(s)).set_delay(delay)
		# A quick flare then settle: reads as a wick catching.
		tw.tween_property(s.light, "light_energy", s.energy * 1.35, LIGHT_FADE * 0.6).from(0.0).set_delay(delay)
		tw.tween_property(s.light, "light_energy", s.energy, LIGHT_FADE * 0.4).set_delay(delay + LIGHT_FADE * 0.6)
	tw.finished.connect(func() -> void: _light_tweens.erase(tw))


var _lights_out := false


func set_lights_out(active: bool) -> void:
	_lights_out = active
	for fixtures in room_lights.values():
		for fixture: Dictionary in fixtures:
			_show_fixture(fixture)
	for altar in get_tree().get_nodes_in_group(ALTAR.GROUP):
		if is_ancestor_of(altar) and not altar.is_queued_for_deletion():
			altar.set_candles_lit(not active)


func _switch_on(s: Dictionary) -> void:
	s.lit = true
	_show_fixture(s)


func _show_fixture(s: Dictionary) -> void:
	if not is_instance_valid(s.light):
		return
	var lit: bool = s.lit and not _lights_out
	s.light.visible = lit
	for n: Node3D in s.off:
		n.visible = not lit
	for n: Node3D in s.on:
		n.visible = lit


func is_room_lit(i: int) -> bool:
	return _lit_rooms.has(i)


## Sum of room i's current light energies (0 while dark). Used by tools/rooms_test.gd.
func room_light_energy(i: int) -> float:
	var e := 0.0
	for s: Dictionary in room_lights.get(i, []):
		if s.light.visible:
			e += s.light.light_energy
	return e


func _build_exit(pos: Vector3) -> void:
	exit_marker = Node3D.new()
	exit_marker.position = pos
	add_child(exit_marker)
	var ring := MeshInstance3D.new()
	var mesh := TorusMesh.new()
	mesh.inner_radius = 1.3
	mesh.outer_radius = 1.6
	ring.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(1.0, 0.85, 0.4)
	ring.material_override = mat
	ring.position.y = 0.1
	exit_marker.add_child(ring)
	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.8, 0.4)
	light.light_energy = 2.5
	light.omni_range = 7.0
	light.position.y = 1.5
	exit_marker.add_child(light)
	var label := Label3D.new()
	label.text = "Exit"
	label.font_size = 64
	label.pixel_size = 0.012
	label.outline_size = 14
	label.modulate = Color(1.0, 0.85, 0.45)
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.position.y = 2.4
	exit_marker.add_child(label)
	exit_marker.visible = false



## Where loot.gd puts a loot / secret area's chest: the north-east tile of the clear core.
func chest_spot(i: int) -> Vector3:
	var core := room_core(i)
	return tile_pos(Vector2i(core.end.x - 1, core.position.y)) + Vector3(0.3, 0, -0.2)


## Revive shrine altar: players stand in front of it (+z, towards the core's middle) to raise a fallen teammate
## (revive.gd). The core around it is always clear floor.
func shrine_pos(i: int) -> Vector3:
	return room_center(i) + Vector3(0, 0, -2.0)


## Area indices with this role (e.g. "reviveshrine").
func rooms_with_role(role: String) -> Array[int]:
	var out: Array[int] = []
	for c in layout.get("chunks", []):
		if c.role == role:
			out.append(c.id)
	return out


## Block / unblock tiles for enemy pathing (challenge.gd seals an area's openings with this).
func set_tiles_solid(tiles: Array, solid: bool) -> void:
	if _astar == null:
		return
	for t: Vector2i in tiles:
		if _astar.is_in_boundsv(t):
			_astar.set_point_solid(t, solid or not _floor.has(t) or _solid.has(t))


## Every [outside tile, inside tile] pair where area i's floor meets another area's floor (its openings).
func room_doorways(i: int) -> Array:
	var out: Array = []
	for t in room_tiles(i):
		for d: Vector2i in DIRS4:
			var o: Vector2i = t + d
			if _floor.has(o) and _floor[o] != i:
				out.append([o, t])
	return out


## Area i's openings: contiguous runs of doorway pairs on one edge line.
## [{dir: Vector2i (outwards), pairs: [[outside, inside], ...] in order along the edge}, ...]
func room_openings(i: int) -> Array:
	var groups := {}
	for pair in room_doorways(i):
		var d: Vector2i = pair[0] - pair[1]
		var line: int = pair[1].x if d.x != 0 else pair[1].y
		var key := Vector3i(d.x, d.y, line)
		if not groups.has(key):
			groups[key] = []
		groups[key].append(pair)
	var out: Array = []
	for key: Vector3i in groups:
		var pairs: Array = groups[key]
		var along := func(p: Array) -> int: return p[1].y if key.x != 0 else p[1].x
		pairs.sort_custom(func(a: Array, b: Array) -> bool: return along.call(a) < along.call(b))
		var run: Array = [pairs[0]]
		for k in range(1, pairs.size()):
			if along.call(pairs[k]) == along.call(pairs[k - 1]) + 1:
				run.append(pairs[k])
			else:
				out.append({"dir": Vector2i(key.x, key.y), "pairs": run})
				run = [pairs[k]]
		out.append({"dir": Vector2i(key.x, key.y), "pairs": run})
	return out


## Areas linked to area i (neighbours through an opening), from the layout.
func room_neighbours(i: int) -> Array[int]:
	var out: Array[int] = []
	for l in layout.get("links", []):
		if l[0] == i:
			out.append(l[1])
		elif l[1] == i:
			out.append(l[0])
	return out


func _label(pos: Vector3, text: String, color: Color) -> void:
	var label := Label3D.new()
	label.text = text
	label.font_size = 48
	label.pixel_size = 0.012
	label.outline_size = 12
	label.modulate = color
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.position = pos
	add_child(label)


func _build_astar() -> void:
	var lo := Vector2i(1 << 20, 1 << 20)
	var hi := -lo
	for t: Vector2i in _floor:
		lo = Vector2i(mini(lo.x, t.x), mini(lo.y, t.y))
		hi = Vector2i(maxi(hi.x, t.x), maxi(hi.y, t.y))
	_astar = AStarGrid2D.new()
	_astar.region = Rect2i(lo - Vector2i.ONE, hi - lo + Vector2i(3, 3))
	_astar.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	_astar.update()
	for x in range(_astar.region.position.x, _astar.region.end.x):
		for y in range(_astar.region.position.y, _astar.region.end.y):
			var t := Vector2i(x, y)
			if not _floor.has(t) or _solid.has(t):
				_astar.set_point_solid(t, true)


## Deterministic shuffle (Array.shuffle uses the global RNG, which differs between peers).
func _shuffle(a: Array) -> void:
	for i in range(a.size() - 1, 0, -1):
		var j := _rng.randi() % (i + 1)
		var tmp = a[i]
		a[i] = a[j]
		a[j] = tmp


## Path length in tiles between two areas' centres (-1 if unreachable). Used by tools/campaign_test.gd.
func path_tiles(a: int, b: int) -> int:
	var ta := tile_of(room_center(a))
	var tb := tile_of(room_center(b))
	if _astar.is_point_solid(ta) or _astar.is_point_solid(tb):
		return -1
	var path := _astar.get_id_path(ta, tb)
	return path.size() - 1 if not path.is_empty() else -1


## Tile path between two points (empty if none). Tests walk it.
func tile_path(from: Vector3, to: Vector3) -> Array[Vector2i]:
	if _astar == null:
		return []
	return _astar.get_id_path(tile_of(from), tile_of(to))
