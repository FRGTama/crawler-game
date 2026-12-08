extends Node3D
## Builds a seeded arena room from KayKit Dungeon pieces.
## Milestone 1 stand-in for the chunk stitcher in docs/05-level-design.md:
## one 7x7-tile room, same seed -> same room on every peer.

const TILE := 4.0
const N := 7  # tiles per side
const HALF := TILE * N / 2.0  # 14 m
const DUNGEON := "res://assets/kaykit/dungeon/%s.glb"

var pillar_cells: Array[Vector2i] = []
var _rng := RandomNumberGenerator.new()
var _cache := {}


func build(level_seed: int) -> void:
	for c in get_children():
		c.queue_free()
	pillar_cells.clear()
	_rng.seed = level_seed
	_build_floor()
	_build_walls()
	_build_pillars()
	_build_props()


## Cell centre in world space. Cells run 0..N-1 on x (west->east) and z (north->south).
func cell_pos(cell: Vector2i) -> Vector3:
	return Vector3(-HALF + TILE * (cell.x + 0.5), 0.0, -HALF + TILE * (cell.y + 0.5))


## Free cells in the north half, used for enemy spawns.
func enemy_spawn_points() -> Array[Vector3]:
	var pts: Array[Vector3] = []
	for x in N:
		for z in range(0, 4):
			var c := Vector2i(x, z)
			if c not in pillar_cells:
				pts.append(cell_pos(c))
	return pts


func player_spawn_point(index: int) -> Vector3:
	return Vector3(-4.0 + 2.0 * (index % 5), 0.0, HALF - 4.0)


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


func _build_floor() -> void:
	var variants := ["floor_tile_large", "floor_tile_large", "floor_tile_large", "floor_tile_large",
		"floor_tile_large_rocks", "floor_tile_big_grate"]
	for x in N:
		for z in N:
			var v: String = variants[_rng.randi() % variants.size()]
			_piece(v, cell_pos(Vector2i(x, z)), 90.0 * (_rng.randi() % 4))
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
