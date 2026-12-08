extends Node3D
## Builds rooms from KayKit Dungeon pieces:
## - build(seed): the practice arena, a seeded 7x7-tile room (same seed -> same room on every peer).
##   Stand-in for the chunk stitcher in docs/05-level-design.md.
## - build_tavern(): the lobby tavern, a fixed hand-placed room with the war table (level select).

enum Mode { NONE, ARENA, TAVERN }

const TILE := 4.0
const N := 7  # tiles per side
const HALF := TILE * N / 2.0  # 14 m
const DUNGEON := "res://assets/kaykit/dungeon/%s.glb"

var mode := Mode.NONE
var war_table_pos := Vector3.ZERO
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


func _box(size: Vector3, pos: Vector3) -> void:
	var body := StaticBody3D.new()
	body.collision_layer = 1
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


func _torch(pos: Vector3, rot_y: float) -> void:
	_piece("torch_mounted", pos, rot_y)
	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.62, 0.3)
	light.light_energy = 2.2
	light.omni_range = 9.0
	light.position = pos + Vector3(0, 0.6, 0) + Vector3(0, 0, 0.8).rotated(Vector3.UP, deg_to_rad(rot_y))
	add_child(light)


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
		_piece("barrier", Vector3(TAV_W, 0, -TAV_D + 2.0 + 4.0 * i), 90.0)
	for corner in [Vector3(-TAV_W, 0, -TAV_D), Vector3(TAV_W, 0, -TAV_D), Vector3(-TAV_W, 0, TAV_D), Vector3(TAV_W, 0, TAV_D)]:
		_piece("pillar", corner)
	_box(Vector3(TAV_W * 2 + 2, 4, 1), Vector3(0, 2, -TAV_D))
	_box(Vector3(TAV_W * 2 + 2, 4, 1), Vector3(0, 2, TAV_D))
	_box(Vector3(1, 4, TAV_D * 2 + 2), Vector3(-TAV_W, 2, 0))
	_box(Vector3(1, 4, TAV_D * 2 + 2), Vector3(TAV_W, 2, 0))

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

	# War table: level select. Banners and the gold chest mark it.
	war_table_pos = Vector3(5.5, 0, -3.0)
	_piece("table_long_tablecloth_decorated_A", war_table_pos, 90.0)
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
	_piece("trunk_large_A", Vector3(8.8, 0, 2.5), -90.0)
	_box(Vector3(1.4, 1.0, 1.6), Vector3(8.8, 0.5, 2.5))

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


func _dining_table(piece: String, pos: Vector3, rot: float) -> void:
	_piece(piece, pos, rot)
	_box(Vector3(2.0, 1.2, 2.0), pos + Vector3(0, 0.6, 0))
	for off in [Vector3(-1.5, 0, 0), Vector3(1.5, 0, 0)]:
		_piece("chair", pos + off, 90.0 if off.x < 0 else -90.0)
