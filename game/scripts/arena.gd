extends Node3D
## Builds rooms from KayKit Dungeon pieces:
## - build(seed): the practice arena, a seeded 7x7-tile room (same seed -> same room on every peer).
##   Stand-in for the chunk stitcher in docs/05-level-design.md.
## - build_tavern(): the lobby tavern, a fixed hand-placed room with the war table (level select).
## - build_level(layout): a campaign level from level_gen.gd: one room per chunk, joined by hallways,
##   on a tile grid (walls are placed wherever floor meets empty space). Enemies path with AStarGrid2D.

enum Mode { NONE, ARENA, TAVERN, LEVEL }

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
	_floor.clear()
	_solid.clear()
	rooms.clear()
	_astar = null
	exit_marker = null
	for tw: Tween in _light_tweens:
		if tw.is_valid():
			tw.kill()
	_light_tweens.clear()
	room_lights.clear()
	_lit_rooms.clear()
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


# ---------------------------------------------------------------- hero select (lobby stage)

## The lobby's fixed stage (hero_select.gd puts the party on the pedestals and owns the camera): a hall
## with a burning sky behind arched windows, torches, banners and five stone pedestals in a V.
const HERO_PEDESTALS := [Vector3(0, 0, 1.2), Vector3(-2.3, 0, -0.4), Vector3(2.3, 0, -0.4),
	Vector3(-4.3, 0, -1.9), Vector3(4.3, 0, -1.9)]
const PEDESTAL_H := 0.45


func build_hero_select() -> void:
	clear()
	for ix in range(-3, 3):
		for iz in range(-2, 2):
			_piece("floor_tile_large", Vector3(ix * 4.0 + 2.0, 0, iz * 4.0 + 2.0), 90.0 * ((ix + iz + 6) % 4))
	_box(Vector3(24, 1, 16), Vector3(0, -0.5, 0))
	var back := ["wall", "wall_archedwindow_open", "wall_arched", "wall_archedwindow_open", "wall_archedwindow_open", "wall_arched", "wall_archedwindow_open", "wall"]
	for i in back.size():
		_piece(back[i], Vector3(-14.0 + 4.0 * i, 0, -6.0), 0.0)
	for x in [-14.0, 18.0, -6.0, 10.0]:
		_piece("pillar", Vector3(x - 2.0, 0, -6.0))
	for z in [-2.0, 2.0]:
		_piece("wall", Vector3(-12.0, 0, z), 90.0)
		_piece("wall", Vector3(12.0, 0, z), 90.0)
	# Burning sky seen through the windows.
	var sky := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(40, 14)
	sky.mesh = quad
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var grad := Gradient.new()
	grad.set_color(0, Color("dd8146"))
	grad.set_color(1, Color("3a0f0c"))
	grad.add_point(0.4, Color("9a3524"))
	var tex := GradientTexture2D.new()
	tex.gradient = grad
	tex.fill_from = Vector2(0, 1)
	tex.fill_to = Vector2(0, 0)
	mat.albedo_texture = tex
	sky.material_override = mat
	sky.position = Vector3(0, 5, -8.5)
	add_child(sky)
	for x in [-10.0, -2.0, 6.0]:
		_torch(Vector3(x, 2.2, -5.5), 0.0)
	for x in [-6.0, 2.0, 10.0]:
		_piece(REGION_BANNERS[0] if x < 0 else "banner_patternA_red", Vector3(x - 2.0, 0, -5.9))
	for i in HERO_PEDESTALS.size():
		var p: Vector3 = HERO_PEDESTALS[i]
		var ped := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = 0.95 if i == 0 else 0.8
		cyl.bottom_radius = cyl.top_radius + 0.12
		cyl.height = PEDESTAL_H
		ped.mesh = cyl
		var pm := StandardMaterial3D.new()
		pm.albedo_color = Color("4a4038")
		pm.roughness = 0.9
		ped.material_override = pm
		ped.position = p + Vector3(0, PEDESTAL_H / 2.0, 0)
		add_child(ped)
	for side in [-1.0, 1.0]:
		_piece("barrel_small_stack", Vector3(side * 9.5, 0, -4.4))
		_piece("candle_triple", Vector3(side * 7.6, 0, -4.6))
	var fill := OmniLight3D.new()
	fill.light_color = Color(1.0, 0.72, 0.45)
	fill.light_energy = 1.4
	fill.omni_range = 14.0
	fill.position = Vector3(0, 5, 4)
	add_child(fill)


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


# ---------------------------------------------------------------- campaign level (level_gen.gd layout)

const CELL_PITCH := 10        # tiles between chunk centres on the layout grid
const HALL_WIDTH := 2         # hallway width in tiles (8 m: room for the party, camera sees in)
const ROOM_SIZE := {          # role -> room size in tiles (w, h)
	"entry": Vector2i(4, 4), "checkpoint": Vector2i(4, 4), "corridor": Vector2i(4, 4), "ambush": Vector2i(6, 6),
	"arena": Vector2i(6, 6), "challenge": Vector2i(8, 8), "reviveshrine": Vector2i(4, 4), "loot": Vector2i(4, 4), "secret": Vector2i(4, 4),
	"exit": Vector2i(4, 4), "boss": Vector2i(8, 8), "shrine": Vector2i(4, 4), "hiddenboss": Vector2i(6, 6),
	"finalboss": Vector2i(8, 8),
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
const RUBBLE_FLOORS := ["floor_dirt_large_rocky", "floor_tile_large_rocks"]

var layout: Dictionary = {}           # the level_gen.gd layout being shown
var rooms: Array[Rect2i] = []         # chunk index -> room rect in tiles
var exit_marker: Node3D               # glowing ring in the last chunk; visible once the exit is open
var _floor := {}                      # Vector2i tile -> chunk index (-1 = hallway)
var _solid := {}                      # Vector2i tile -> true: blocked for enemy pathing (pillars, cover)
var _astar: AStarGrid2D

# Room lights: in a level every room's torches and candles start unlit; rooms.gd calls light_room()
# on every peer when the party first walks in. Outside levels (tavern, practice) lights are always on.
const TORCH_ENERGY := 2.2
const TORCH_RANGE := 9.0
const CANDLE_ENERGY := 1.1
const CANDLE_RANGE := 5.0
const BRAZIER_ENERGY := 2.6       # standing torches in challenge rooms
const BRAZIER_RANGE := 11.0
const BRAZIER_SCALE := 2.0
const FILL_ENERGY := 0.55         # soft overhead light per room, comes on last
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
	# Rooms.
	for c in layout.chunks:
		var size: Vector2i = ROOM_SIZE[c.role]
		var centre: Vector2i = c.cell * CELL_PITCH
		var r := Rect2i(centre - size / 2, size)
		rooms.append(r)
		for x in range(r.position.x, r.end.x):
			for y in range(r.position.y, r.end.y):
				_floor[Vector2i(x, y)] = c.id
	# Hallways between linked chunks (always neighbouring cells).
	for l in layout.links:
		var a: Dictionary = layout.chunks[l[0]]
		var b: Dictionary = layout.chunks[l[1]]
		var ca: Vector2i = a.cell * CELL_PITCH
		var cb: Vector2i = b.cell * CELL_PITCH
		var lo := Vector2i(mini(ca.x, cb.x), mini(ca.y, cb.y))
		var hi := Vector2i(maxi(ca.x, cb.x), maxi(ca.y, cb.y))
		if ca.y == cb.y:
			lo.y -= HALL_WIDTH / 2
			hi.y = lo.y + HALL_WIDTH - 1
		else:
			lo.x -= HALL_WIDTH / 2
			hi.x = lo.x + HALL_WIDTH - 1
		for x in range(lo.x, hi.x + 1):
			for y in range(lo.y, hi.y + 1):
				var t := Vector2i(x, y)
				if not _floor.has(t):
					_floor[t] = -1
	_build_level_floor(region)
	_build_level_walls(region)
	for c in layout.chunks:
		_furnish(c, region)
	_build_astar()


func is_level() -> bool:
	return mode == Mode.LEVEL


## World position of a tile's centre.
func tile_pos(t: Vector2i) -> Vector3:
	return Vector3((t.x + 0.5) * TILE, 0.0, (t.y + 0.5) * TILE)


func tile_of(p: Vector3) -> Vector2i:
	return Vector2i(floori(p.x / TILE), floori(p.z / TILE))


func room_center(i: int) -> Vector3:
	if i < 0 or i >= rooms.size():
		return Vector3.ZERO
	var r := rooms[i]
	return Vector3((r.position.x + r.size.x / 2.0) * TILE, 0.0, (r.position.y + r.size.y / 2.0) * TILE)


## Chunk whose room contains p, or -1 (hallway / outside / not a level).
func room_at(p: Vector3) -> int:
	if mode != Mode.LEVEL:
		return -1
	var t := tile_of(p)
	for i in rooms.size():
		if rooms[i].has_point(t):
			return i
	return -1


func chunk_name_at(p: Vector3) -> String:
	var i := room_at(p)
	return layout.chunks[i].name if i >= 0 else ""


## Clear 2 m grid spots in a chunk's room, at least `min_dist` from `away` (the players who walked in).
func room_spawn_points(i: int, away: Array, min_dist := 6.0) -> Array[Vector3]:
	var pts: Array[Vector3] = []
	var r := rooms[i]
	var x := r.position.x * TILE + 1.5
	while x <= r.end.x * TILE - 1.5:
		var z := r.position.y * TILE + 1.5
		while z <= r.end.y * TILE - 1.5:
			var p := Vector3(x, 0, z)
			var ok := is_free(p, 0.9)
			for a: Vector3 in away:
				if Vector2(a.x - p.x, a.z - p.z).length() < min_dist:
					ok = false
			if ok:
				pts.append(p)
			z += 2.0
		x += 2.0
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
	for t: Vector2i in _floor:
		lo = Vector2i(mini(lo.x, t.x), mini(lo.y, t.y))
		hi = Vector2i(maxi(hi.x, t.x), maxi(hi.y, t.y))
		var chunk: int = _floor[t]
		var piece: String = floors[_rng.randi() % floors.size()]
		if chunk >= 0 and layout.chunks[chunk].role == "challenge":
			piece = "floor_dirt_large_rocky" if _rng.randf() < 0.15 else "floor_dirt_large"
		_piece(piece, tile_pos(t), 90.0 * (_rng.randi() % 4))
		if piece in RUBBLE_FLOORS:  # decoration only, but nothing should spawn in it
			_block(tile_pos(t), TILE * 0.8, TILE * 0.8)
	# One slab under everything; walls keep everyone on the floor tiles.
	var size := Vector3((hi.x - lo.x + 1) * TILE, 1.0, (hi.y - lo.y + 1) * TILE)
	var mid := Vector3((lo.x + hi.x + 1) * TILE / 2.0, -0.5, (lo.y + hi.y + 1) * TILE / 2.0)
	_box(size, mid)


## Walls wherever floor meets empty space. North/west edges (far from the camera) get full walls,
## south/east edges get low barriers so walls never hide the players. "challenge" chunks use barriers all round.
func _build_level_walls(region: int) -> void:
	var walls: Array = REGION_WALLS[region]
	var corners := {}  # vertex (tile corner) -> true if a full wall touches it
	for t: Vector2i in _floor:
		var chunk: int = _floor[t]
		var open_room: bool = chunk >= 0 and layout.chunks[chunk].role == "challenge"
		var x0 := t.x * TILE
		var z0 := t.y * TILE
		if not _floor.has(t + Vector2i(0, -1)):  # north
			var full := not open_room
			_piece(walls[_rng.randi() % walls.size()] if full else "barrier", Vector3(x0 + TILE / 2, 0, z0), 0.0)
			_box(Vector3(TILE, 4, 1), Vector3(x0 + TILE / 2, 2, z0))
			corners[Vector2i(t.x, t.y)] = corners.get(Vector2i(t.x, t.y), false) or full
			corners[Vector2i(t.x + 1, t.y)] = corners.get(Vector2i(t.x + 1, t.y), false) or full
		if not _floor.has(t + Vector2i(-1, 0)):  # west
			var full := not open_room
			_piece(walls[_rng.randi() % walls.size()] if full else "barrier", Vector3(x0, 0, z0 + TILE / 2), 90.0)
			_box(Vector3(1, 4, TILE), Vector3(x0, 2, z0 + TILE / 2))
			corners[Vector2i(t.x, t.y)] = corners.get(Vector2i(t.x, t.y), false) or full
			corners[Vector2i(t.x, t.y + 1)] = corners.get(Vector2i(t.x, t.y + 1), false) or full
		if not _floor.has(t + Vector2i(0, 1)):  # south
			_piece("barrier", Vector3(x0 + TILE / 2, 0, z0 + TILE), 0.0)
			_box(Vector3(TILE, 4, 1), Vector3(x0 + TILE / 2, 2, z0 + TILE))
			corners[Vector2i(t.x, t.y + 1)] = corners.get(Vector2i(t.x, t.y + 1), false)
			corners[Vector2i(t.x + 1, t.y + 1)] = corners.get(Vector2i(t.x + 1, t.y + 1), false)
		if not _floor.has(t + Vector2i(1, 0)):  # east
			_piece("barrier", Vector3(x0 + TILE, 0, z0 + TILE / 2), 90.0)
			_box(Vector3(1, 4, TILE), Vector3(x0 + TILE, 2, z0 + TILE / 2))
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


## Room contents per role. Cover and pillars never go on the room's middle cross, so the
## doorways (always on the centre lines) stay connected.
func _furnish(c: Dictionary, region: int) -> void:
	_light_room = c.id
	var r := rooms[c.id]
	var centre := room_center(c.id)
	var interior: Array[Vector2i] = []
	for x in range(r.position.x + 1, r.end.x - 1):
		for y in range(r.position.y + 1, r.end.y - 1):
			var t := Vector2i(x, y)
			var mid := r.position + r.size / 2
			if x == mid.x or x == mid.x - 1 or y == mid.y or y == mid.y - 1:
				continue
			interior.append(t)
	_shuffle(interior)
	match c.role:
		"arena", "boss", "finalboss", "hiddenboss":
			var count := 4 if c.role != "arena" else 2 + _rng.randi() % 3
			for i in mini(count, interior.size()):
				var t := interior[i]
				_piece("pillar_decorated" if c.role != "arena" or _rng.randf() < 0.3 else "pillar", tile_pos(t))
				_box(Vector3(1.5, 4, 1.5), tile_pos(t) + Vector3(0, 2, 0))
				_solid[t] = true
		"ambush":
			var cover := ["crates_stacked", "barrel_large", "box_stacked", "barrel_small_stack", "table_long_broken"]
			for i in mini(3 + _rng.randi() % 2, interior.size()):
				var t := interior[i]
				_piece(cover[_rng.randi() % cover.size()], tile_pos(t), _rng.randf_range(0, 360))
				_box(Vector3(2.2, 2, 2.2), tile_pos(t) + Vector3(0, 1, 0))
				_solid[t] = true
		"challenge":
			for i in mini(2, interior.size()):
				_piece("rubble_large" if i == 0 else "rubble_half", tile_pos(interior[i]), _rng.randf_range(0, 360))
				_block(tile_pos(interior[i]), 2.5, 2.5)
		"entry":
			_piece(REGION_BANNERS[region], Vector3(centre.x - 6.0, 0, r.position.y * TILE + 0.1))
			_piece("barrel_small_stack", Vector3(r.position.x * TILE + 1.4, 0, r.position.y * TILE + 1.4))
			_block(Vector3(r.position.x * TILE + 1.4, 0, r.position.y * TILE + 1.4), 1.6, 1.6)
		"checkpoint":
			_piece("banner_shield_white", Vector3(centre.x - 6.0, 0, r.position.y * TILE + 0.1))
			_candles(centre + Vector3(-3.0, 0, -3.0))
			_label(centre + Vector3(0, 2.6, -3.0), "Checkpoint", Color(0.7, 0.9, 1.0))
		"loot", "secret":
			# The chest itself is spawned by loot.gd once the room is cleared (chest_spot()).
			var chest_pos := chest_spot(c.id)
			_block(chest_pos, 1.8, 1.4)
			_piece("coin_stack_large", chest_pos + Vector3(-1.6, 0, 0.4))
		"reviveshrine":
			var altar := shrine_pos(c.id)
			_piece("column", altar + Vector3(0, 0, -1.2))
			_box(Vector3(1.4, 4, 1.4), altar + Vector3(0, 2, -1.2))
			_candles(altar + Vector3(-1.3, 0, -0.6))
			_candles(altar + Vector3(1.3, 0, -0.6))
			_label(altar + Vector3(0, 3.4, -1.2), "Revive shrine", Color(0.75, 1.0, 0.8))
		"shrine":
			_piece("column", centre + Vector3(0, 0, -2.5))
			_box(Vector3(1.4, 4, 1.4), centre + Vector3(0, 2, -2.5))
			_candles(centre + Vector3(-1.2, 0, -2.0))
			_candles(centre + Vector3(1.2, 0, -2.0))
			_label(centre + Vector3(0, 3.2, -2.5), "Shrine", Color(0.8, 0.7, 1.0))
		"corridor":
			var props := ["barrel_large", "box_large", "crates_stacked"]
			var p := Vector3(r.position.x * TILE + 1.4, 0, r.end.y * TILE - 1.6)
			_piece(props[_rng.randi() % props.size()], p, _rng.randf_range(0, 360))
			_box(Vector3(1.6, 2, 1.6), p + Vector3(0, 1, 0))
	if c.role in ["boss", "finalboss", "hiddenboss"]:
		for dx in [-10.0, 10.0]:
			_piece(REGION_BANNERS[region], Vector3(centre.x + dx, 0, r.position.y * TILE + 0.1))
	_room_fixtures(c)
	_light_room = -1
	if c.main and c.id == _last_main():
		_build_exit(centre + Vector3(0, 0, 2.0))


## Light fixtures of one room: wall torches on full north/west walls, candle clusters in free corners,
## standing torches (braziers) in challenge rooms, and a soft overhead fill light that comes on last.
func _room_fixtures(c: Dictionary) -> void:
	var r := rooms[c.id]
	var centre := room_center(c.id)
	var x0 := r.position.x * TILE
	var z0 := r.position.y * TILE
	var x1 := r.end.x * TILE
	var z1 := r.end.y * TILE
	if c.role == "challenge":  # barriers all round: braziers in the corners, candles along the walls
		for corner in [Vector3(x0 + 2.0, 0, z0 + 2.0), Vector3(x1 - 2.0, 0, z0 + 2.0),
				Vector3(x0 + 2.0, 0, z1 - 2.0), Vector3(x1 - 2.0, 0, z1 - 2.0)]:
			_standing_torch(corner)
		for spot in [Vector3(x0 + r.size.x * TILE * 0.25, 0, z0 + 1.2), Vector3(x1 - r.size.x * TILE * 0.25, 0, z1 - 1.2),
				Vector3(x0 + 1.2, 0, z1 - r.size.y * TILE * 0.25), Vector3(x1 - 1.2, 0, z0 + r.size.y * TILE * 0.25)]:
			if is_free(spot, 0.5):
				_candles(spot)
	else:
		var want := 2 if r.size.x <= 4 else (3 if r.size.x <= 6 else 4)
		var spots: Array[int] = []
		for x in range(r.position.x, r.end.x):
			if not _floor.has(Vector2i(x, r.position.y - 1)):
				spots.append(x)
		_shuffle(spots)
		for i in mini(want, spots.size()):
			_torch(Vector3((spots[i] + 0.5) * TILE, 2.2, z0 + 0.5), 0.0)
		var west: Array[int] = []
		for y in range(r.position.y + 1, r.end.y):  # skip the corner tile (north torches light it)
			if not _floor.has(Vector2i(r.position.x - 1, y)):
				west.append(y)
		_shuffle(west)
		for i in mini(1 if r.size.y <= 4 else 2, west.size()):
			_torch(Vector3(x0 + 0.5, 2.2, (west[i] + 0.5) * TILE), 90.0)
		# Candles in the south corners (camera side, low barriers there) and the north-east one.
		for spot in [Vector3(x0 + 1.3, 0, z1 - 1.3), Vector3(x1 - 1.3, 0, z1 - 1.3), Vector3(x1 - 1.3, 0, z0 + 1.3)]:
			if is_free(spot, 0.5):
				_candles(spot)
	var big := maxf(r.size.x, r.size.y)
	var fill := _omni(centre + Vector3(0, 7.0, 0), FILL_ENERGY * (1.0 + (big - 4.0) / 6.0) * (1.4 if c.role == "challenge" else 1.0),
		big * TILE * 0.85)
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
	room_lights[_light_room].append({"light": light, "energy": light.light_energy, "off": off, "on": on, "last": last})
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


func _switch_on(s: Dictionary) -> void:
	if not is_instance_valid(s.light):
		return
	s.light.visible = true
	for n: Node3D in s.off:
		n.visible = false
	for n: Node3D in s.on:
		n.visible = true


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


## Where loot.gd puts a loot / secret room's chest (north-east part of the room, off the doorway cross).
func chest_spot(i: int) -> Vector3:
	var r := rooms[i]
	return Vector3(room_center(i).x + 5.0, 0, r.position.y * TILE + 1.8)


## Revive shrine altar: players stand here to raise a fallen teammate (revive.gd).
func shrine_pos(i: int) -> Vector3:
	return room_center(i) + Vector3(0, 0, -2.0)


## Room indices with this role (e.g. "reviveshrine").
func rooms_with_role(role: String) -> Array[int]:
	var out: Array[int] = []
	for c in layout.get("chunks", []):
		if c.role == role:
			out.append(c.id)
	return out


## Block / unblock tiles for enemy pathing (challenge.gd seals a room's doorways with this).
func set_tiles_solid(tiles: Array, solid: bool) -> void:
	if _astar == null:
		return
	for t: Vector2i in tiles:
		if _astar.is_in_boundsv(t):
			_astar.set_point_solid(t, solid or not _floor.has(t) or _solid.has(t))


## Every tile just outside room i that is floor (a doorway into a hallway). Used to seal rooms.
func room_doorways(i: int) -> Array:
	var out: Array = []  # [outside tile: Vector2i, inside tile: Vector2i]
	var r := rooms[i]
	for x in range(r.position.x, r.end.x):
		for y in range(r.position.y, r.end.y):
			var t := Vector2i(x, y)
			for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var o: Vector2i = t + d
				if not r.has_point(o) and _floor.has(o):
					out.append([o, t])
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


## Path length in tiles between two chunks' room centres (-1 if unreachable). Used by tools/campaign_test.gd.
func path_tiles(a: int, b: int) -> int:
	var ta := tile_of(room_center(a))
	var tb := tile_of(room_center(b))
	if _astar.is_point_solid(ta) or _astar.is_point_solid(tb):
		return -1
	return _astar.get_id_path(ta, tb).size() - 1
