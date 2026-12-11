extends Node
## Campaign level areas ("rooms"; host-driven, child "Rooms" of Main): a living player standing on one of an
## area's floor tiles (arena.room_at, tile membership: levels are open caves, areas flow into each other through
## wide openings) wakes it, each area tracks the enemies it spawned, and its reward only comes once all of them
## are dead. Spawns scale with main.run_turn (level_gen.threat_budget) and their RNG mixes in the turn, so a
## level revisited later in the run (same layout, same seed) gets different mobs.
## Also owns the level's darkness: every room starts dark and lights up (torches and candles coming on one
## after another, arena.light_room()) on every peer when the party first walks in; each player carries a dim
## lantern; the minimap (minimap.gd) shows explored tiles and cleared areas.
##
## Contract used by the other systems:
##   signal room_entered(c: Dictionary, inside: Array[Vector3])   host, first time a living player walks in
##   signal room_cleared(c: Dictionary)                           host, every enemy the room spawned is dead
##       (the only place loot / secret / boss rewards come from; emitted once per room)
##   track(i, enemy)        host: count an enemy as belonging to room i (challenge waves use it)
##   finish_room(i)         host: room i's own logic is done (challenge rooms call this after the last wave);
##                          the room clears now, or as soon as the enemies still tracked to it are dead
##   spawn_chunk(c, away), alive_in(i), is_triggered(i), is_cleared(i)
##   reset()                every peer, from Main's _enter_* RPCs
##   sync_to(peer_id)       host, late joiner (lit and cleared rooms)
## Every peer: lit[i], cleared[i] (chunk -> true) and explored (Vector2i tile -> true) for the minimap.
## No checkpoints any more: each level has one revive shrine area instead (level_gen / revive.gd).

signal room_entered(c: Dictionary, inside: Array)
signal room_cleared(c: Dictionary)

const ROOM_XP := {"shrine": 60}  # clearing these rooms, x region number (loot/secret rooms give a chest instead, loot.gd)
const MINIMAP := preload("res://scripts/minimap.gd")
const DARK_AMBIENT := 0.07       # WorldEnvironment ambient energy in levels (the scene's own value elsewhere)
const DARK_SUN := 0.04           # Sun energy in levels
const LIGHT_UP_TIME := 1.0       # s: a room's lights come on one after another over this time
const LANTERN_ENERGY := 0.9      # every player's personal light in levels
const LANTERN_RANGE := 6.0
const LANTERN_COLOR := Color(1.0, 0.74, 0.45)
const EXPLORE_RADIUS := 6.0      # m: floor tiles this close to any party member become explored (peeking into the next area)
const EXPLORE_EVERY := 0.15      # s between exploration updates

var main: Node
var lit := {}          # every peer: chunk index -> true once its lights came on
var cleared := {}      # every peer: chunk index -> true once cleared (host broadcasts)
var explored := {}     # every peer: Vector2i tile -> true (whole area when lit, tiles near players)
var minimap: Control
var _triggered := {}   # host: chunk index -> true once players walked in
var difficulty := {}  # Host snapshots the party entering each area.
var _enemies := {}     # host: chunk index -> enemy nodes spawned there
var _cleared := {}     # host: chunk index -> true once its reward was given
var _deferred := {}    # host: rooms whose clearing is driven elsewhere (challenge waves) until finish_room()
var _dark := false     # every peer: level darkness applied
var _saved := {}       # original ambient / sun energies
var _explore_t := 0.0


func _ready() -> void:
	if main and main.ui_layer:
		minimap = MINIMAP.new()
		minimap.name = "Minimap"
		minimap.rooms = self
		minimap.main = main
		minimap.visible = false
		main.ui_layer.add_child(minimap)


func reset() -> void:
	_triggered.clear()
	difficulty.clear()
	_enemies.clear()
	_cleared.clear()
	_deferred.clear()
	lit.clear()
	cleared.clear()
	explored.clear()
	if minimap:
		minimap.reset()


func is_triggered(i: int) -> bool:
	return _triggered.has(i)


func is_cleared(i: int) -> bool:
	return _cleared.has(i) or cleared.has(i)


func is_lit(i: int) -> bool:
	return lit.has(i)


func track(i: int, e: Node) -> void:
	if not _enemies.has(i):
		_enemies[i] = []
	_enemies[i].append(e)


func tracks_enemy(room: int, enemy: Node3D) -> bool:
	return enemy in _enemies.get(room, [])


func defer_clear(i: int) -> void:
	_deferred[i] = true


func finish_room(i: int) -> void:
	_deferred.erase(i)
	if _triggered.has(i) and alive_in(i).is_empty():
		_clear_room(i)
	# Otherwise host_tick clears it once the last enemy tracked to it dies.


func alive_in(i: int) -> Array:
	return _enemies.get(i, []).filter(func(e) -> bool:
		return is_instance_valid(e) and e.is_inside_tree() and not e.is_dying())


## Host -> late joiner: rooms already lit (at once, no stagger) and cleared.
func sync_to(peer: int) -> void:
	_sync_state.rpc_id(peer, lit.keys(), cleared.keys())


@rpc("authority", "call_remote", "reliable")
func _sync_state(lit_rooms: Array, cleared_rooms: Array) -> void:
	for i in lit_rooms:
		_light(i, Vector3.ZERO, 0.0)
	for i in cleared_rooms:
		cleared[i] = true


## Host -> everyone: the party walked into room i; light it starting from `from`.
@rpc("authority", "call_local", "reliable")
func _light_room(i: int, from: Vector3) -> void:
	_light(i, from, LIGHT_UP_TIME)


func _light(i: int, from: Vector3, duration: float) -> void:
	if lit.has(i) or not main.arena.is_level() or i < 0 or i >= main.arena.rooms.size():
		return
	lit[i] = true
	main.arena.light_room(i, from, duration)
	for t: Vector2i in main.arena.room_tiles(i):
		explored[t] = true


## Host -> everyone: room i is cleared (minimap / HUD).
@rpc("authority", "call_local", "reliable")
func _mark_cleared(i: int) -> void:
	cleared[i] = true


func in_level() -> bool:
	return main != null and main.state == main.State.LEVEL and main.arena.is_level()


func _process(delta: float) -> void:
	if main == null:
		return
	var level := in_level()
	_set_dark(level)
	_update_lanterns(level)
	if minimap:
		var only_map_open: bool = minimap.big and main.ui_blockers.size() == 1
		minimap.visible = level and (not main.ui_open or only_map_open)
	if not level:
		return
	_explore_t -= delta
	if _explore_t <= 0.0:
		_explore_t = EXPLORE_EVERY
		_explore()


## Every peer: floor tiles near any party member become explored (positions are replicated).
func _explore() -> void:
	var arena: Node = main.arena
	var reach := ceili(EXPLORE_RADIUS / arena.TILE)
	for p in main.players.get_children():
		var pos: Vector3 = p.global_position
		var t0: Vector2i = arena.tile_of(pos)
		for dx in range(-reach, reach + 1):
			for dy in range(-reach, reach + 1):
				var t := t0 + Vector2i(dx, dy)
				if explored.has(t) or not arena._floor.has(t):
					continue
				var c: Vector3 = arena.tile_pos(t)
				# Distance from the player to the nearest point of the tile.
				var q := Vector2(clampf(pos.x, c.x - arena.TILE / 2, c.x + arena.TILE / 2),
					clampf(pos.z, c.z - arena.TILE / 2, c.z + arena.TILE / 2))
				if q.distance_to(Vector2(pos.x, pos.z)) <= EXPLORE_RADIUS:
					explored[t] = true


## Levels are dark (low ambient, almost no sun); the tavern and practice room keep the scene's values.
func _set_dark(dark: bool) -> void:
	if dark == _dark:
		return
	var env_node := main.get_node_or_null("WorldEnvironment") as WorldEnvironment
	var sun := main.get_node_or_null("Sun") as DirectionalLight3D
	if _saved.is_empty():
		_saved = {"ambient": env_node.environment.ambient_light_energy if env_node and env_node.environment else 0.0,
			"sun": sun.light_energy if sun else 0.0}
	_dark = dark
	if env_node and env_node.environment:
		env_node.environment.ambient_light_energy = DARK_AMBIENT if dark else _saved.ambient
	if sun:
		sun.light_energy = DARK_SUN if dark else _saved.sun


## Every peer: each player carries a dim lantern in levels (added here so player.gd stays untouched).
func _update_lanterns(level: bool) -> void:
	for p in main.players.get_children():
		var l := p.get_node_or_null("Lantern") as OmniLight3D
		if level and l == null:
			l = OmniLight3D.new()
			l.name = "Lantern"
			l.light_color = LANTERN_COLOR
			l.light_energy = LANTERN_ENERGY
			l.omni_range = LANTERN_RANGE
			l.omni_attenuation = 1.4
			l.position = Vector3(0, 2.2, 0)
			p.add_child(l)
		if l != null:
			l.visible = level and not main.imposter.lights_out()


func _alive(p: Node) -> bool:
	return not p.is_dead() and p.hp > 0


## Host, every physics frame in a level.
func host_tick() -> void:
	var layout: Dictionary = main.level_layout
	var party: Array = main.players.get_children()
	for c in layout.chunks:
		var i: int = c.id
		if _triggered.has(i):
			if not _cleared.has(i) and not _deferred.has(i) and alive_in(i).is_empty():
				_clear_room(i)
			continue
		var inside: Array = []
		var level_sum := 0
		for p in party:
			if _alive(p) and main.arena.room_at(p.global_position) == i:
				inside.append(p.global_position)
				level_sum += maxi(1, p.level)
		if inside.is_empty():
			continue
		_triggered[i] = true
		var average_level := float(level_sum) / inside.size()
		difficulty[i] = {"players": inside.size(), "level": average_level,
			"budget": area_budget(c.threat, main.run_turn, inside.size(), average_level)}
		_light_room.rpc(i, inside[0])
		_on_entered(c, inside)


func _on_entered(c: Dictionary, inside: Array) -> void:
	var i: int = c.id
	room_entered.emit(c, inside)
	if main.challenge.handles(c):
		_deferred[i] = true
		main.challenge.start(c, inside)
	else:
		spawn_chunk(c, inside)
	# Entry, revive shrine and other empty areas clear at once.
	if not _deferred.has(i) and alive_in(i).is_empty():
		_clear_room(i)


func _clear_room(i: int) -> void:
	if _cleared.has(i) or not _triggered.has(i):
		return
	_cleared[i] = true
	_mark_cleared.rpc(i)
	var c: Dictionary = main.level_layout.chunks[i]
	if ROOM_XP.has(c.role):
		var xp: int = ROOM_XP[c.role] * (main.level_layout.region + 1)
		main._party_xp(xp)
		main._announce.rpc("%s: +%d XP for everyone" % [c.name, xp])
	# The exit opens when the level's last room (exit room, boss room, mystery shrine / hidden boss) is cleared.
	if not main.exit_open and c.main and c.role == main.level_layout.end_role:
		main._set_exit.rpc(true)
		if c.role in main.LEVEL_GEN.BOSS_ROLES:
			main._announce.rpc("%s defeated! The exit is open." % c.name)
	room_cleared.emit(c)


## Host: spend a chunk's threat budget (scaled by the run's turn) on skeletons (a champion first in boss areas).
static func area_budget(base: int, turn: int, count: int, level: float) -> int:
	var generator := preload("res://scripts/level_gen.gd")
	return roundi(generator.threat_budget(base, turn, count) * (1.0 + 0.07 * maxf(0.0, level - 1.0)))


func budget_for(c: Dictionary) -> int:
	if difficulty.has(c.id):
		return difficulty[c.id].budget
	return area_budget(c.get("threat", 0), main.run_turn, main.players.get_child_count(), 1.0)


func spawn_chunk(c: Dictionary, away: Array, override_budget := -1, leash := -1) -> void:
	var turn: int = main.run_turn
	var budget := budget_for(c) if override_budget < 0 else override_budget
	if budget < 2:
		return
	var points: Array[Vector3] = main.arena.room_spawn_points(c.id, away)
	if points.is_empty():
		points = main.arena.room_spawn_points(c.id, [], 0.0)
	var rng := RandomNumberGenerator.new()
	rng.seed = spawn_seed(main.level_seed, c.id, turn)
	var n := 0
	while budget >= 2 and not points.is_empty():
		var kind := rng.randi() % 3
		if override_budget < 0 and c.role in main.LEVEL_GEN.BOSS_ROLES and n == 0:
			kind = main.ENEMY_SCRIPT.CHAMPION
		var price: int = main.ENEMY_SCRIPT.cost(kind)
		if price > budget and kind != main.ENEMY_SCRIPT.CHAMPION:
			kind = 0
			price = 2
		var p: Vector3 = points[rng.randi() % points.size()]
		points.erase(p)
		# Elites outside challenge areas: small chance from turn ELITE_NORMAL_MIN_TURN on (challenge.gd).
		var buffs: int = 0
		if kind != main.ENEMY_SCRIPT.CHAMPION and main.challenge.has_method("roll_elite"):
			buffs = main.challenge.roll_elite(rng, turn)
		var e: Node3D = main.spawn_enemy(kind, main.arena.free_point_near(p, n, 0.9),
			func(en: Node3D) -> void:
				en.elite = buffs
				en.leash_room = leash)
		if override_budget < 0:
			track(c.id, e)
		budget -= price
		n += 1


## Spawn RNG seed for an area: same level, area and turn -> same mobs; a later visit (higher turn) rerolls them.
static func spawn_seed(level_seed: int, i: int, turn: int) -> int:
	return hash([level_seed, i, "spawn", turn])
