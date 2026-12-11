extends SceneTree
## Headless check of the campaign: map + level generation sweep, then a full run as host
## (travel, walk every room, kill what spawns, leave, repeat until the final boss).
## godot --headless -s res://tools/campaign_test.gd [-- --seeds=200]

const WORLD_MAP := preload("res://scripts/world_map.gd")
const LEVEL_GEN := preload("res://scripts/level_gen.gd")

var main: Node
var fails := 0


func _initialize() -> void:
	_run.call_deferred()


func _p(s: String) -> void:
	print("[campaign] ", s)


func _fail(s: String) -> void:
	fails += 1
	print("[campaign] FAIL ", s)


func _wait(t: float) -> void:
	await create_timer(t).timeout


func _run() -> void:
	var seeds := 200
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--seeds="):
			seeds = int(a.get_slice("=", 1))
	_sweep(seeds)
	change_scene_to_file("res://scenes/main.tscn")
	await _wait(0.5)
	main = current_scene
	_sweep_levels(40)
	root.get_node("Net").host_game("Host")
	await _wait(0.3)
	await _pathing_test()
	await _full_run()
	_p("done, %d failures" % fails)
	quit(1 if fails > 0 else 0)


## Every map: the final boss is reachable from the start through the directed edges, every region has sites.
func _sweep(n: int) -> void:
	var sites := 0
	var types := {}
	for s in n:
		var m := WORLD_MAP.generate(s * 7919 + 13)
		var boss := -1
		for node in m.nodes:
			types[node.type] = types.get(node.type, 0) + 1
			if node.type == WORLD_MAP.Site.BOSS:
				boss = node.id
		sites += m.nodes.size()
		var seen := {0: true}
		var frontier := [0]
		while not frontier.is_empty():
			var cur: int = frontier.pop_back()
			for e in m.edges:
				if e.from == cur and not seen.has(e.to):
					seen[e.to] = true
					frontier.append(e.to)
		if not seen.has(boss):
			_fail("seed %d: final boss unreachable" % s)
		for node in m.nodes:  # every non-isle site is on some route
			if not node.isle and not seen.has(node.id):
				_fail("seed %d: site %d unreachable" % [s, node.id])
		if WORLD_MAP.generate(s * 7919 + 13).edges.size() != m.edges.size():
			_fail("seed %d: not deterministic" % s)
	var names := {}
	for t in types:
		names[WORLD_MAP.SITE_NAMES[t]] = types[t]
	_p("maps: %d seeds, %.1f sites per map, types %s" % [n, float(sites) / n, names])


## Build levels of every kind/region; check every room can be reached from the entry on the walk grid.
func _sweep_levels(n: int) -> void:
	var total_chunks := 0
	var t0 := Time.get_ticks_msec()
	for s in n:
		var kind := s % 4
		var region := (s / 4) % 3
		var layout := LEVEL_GEN.generate(s * 31 + 7, kind, region)
		if layout.chunks.filter(func(c: Dictionary) -> bool: return c.main).size() != LEVEL_GEN.PATH_LEN[kind]:
			_fail("level seed %d kind %d: main path too short" % [s, kind])
		main.arena.build_level(layout, s)
		for c in layout.chunks:
			total_chunks += 1
			if main.arena.path_tiles(0, c.id) < 0:
				_fail("level seed %d: chunk %d (%s) unreachable" % [s, c.id, c.role])
	_p("levels: %d built, %d rooms, all reachable unless FAIL above, %.1f ms per build" % [
		n, total_chunks, float(Time.get_ticks_msec() - t0) / n])
	var sample := LEVEL_GEN.generate(12345, 0, 0)
	var roles: Array[String] = []
	for c in sample.chunks:
		roles.append("%s:%s(%s)" % [c.role, c.name, "main" if c.main else "side"])
	_p("sample level: " + ", ".join(roles))


## An enemy in one room should walk around walls to a player in another room.
func _pathing_test() -> void:
	main.run_seed = 999
	main.run_visited = [0]
	main.run_current = 0
	main._open_map()
	await _wait(0.3)
	var next: Array = WORLD_MAP.reachable(main._map_ui.map, 0, [0])
	main._travel(next[0])
	await _wait(0.5)
	var me: Node3D = main.players.get_node("1")
	var arena: Node = main.arena
	# Enemy on the entry area's far tile, player somewhere 14-30 m away with no straight line between them.
	main.rooms._triggered = {}
	for c in main.level_layout.chunks:
		main.rooms._triggered[c.id] = true  # no encounter spawns during this test
	# Open areas are big and convex-ish, so look over the whole level for an enemy spot and a player spot
	# 10-25 m apart (inside AGGRO_RANGE, 28 m) with no straight line between them (a wall or a corner).
	var tiles: Array = arena._floor.keys().filter(func(t: Vector2i) -> bool: return not arena._solid.has(t))
	tiles.sort()
	var start: Vector3 = arena.room_center(0)
	var goal: Vector3 = arena.room_center(1)
	var found := false
	for a in range(0, tiles.size(), 3):
		var pa: Vector3 = arena.tile_pos(tiles[a])
		for b in range(a % 7, tiles.size(), 5):
			var pb: Vector3 = arena.tile_pos(tiles[b])
			var d := pa.distance_to(pb)
			if d > 10.0 and d < 25.0 and not arena.line_clear(pa, pb):
				start = pa
				goal = pb
				found = true
				break
		if found:
			break
	if not found:
		_fail("pathing: no blocked pair 10-25 m apart in this level")
	me.global_position = goal
	var e: Node3D = main.ENEMY_SCENE.instantiate()
	e.kind = 0
	e.position = start
	main.enemies.add_child(e, true)
	await _wait(0.2)
	var d0: float = e.global_position.distance_to(me.global_position)
	_p("pathing: straight line clear=%s" % arena.line_clear(e.global_position, me.global_position))
	await _wait(12.0)
	var d1: float = e.global_position.distance_to(me.global_position)
	_p("pathing: enemy %.1f m -> %.1f m from the player (no straight line)" % [d0, d1])
	if d1 > 3.0:
		_fail("enemy did not reach the player around the walls")
	main._retreat()
	await _wait(0.5)
	if main.state != main.State.MAP or main.run_current != 0:
		_fail("retreat should go back to the map without progress")


func _full_run() -> void:
	main._start_campaign()
	await _wait(0.5)
	var me: Node3D = main.players.get_node("1")
	var steps := 0
	while steps < 40:
		steps += 1
		if main.state == main.State.LOBBY:
			break
		var map: Dictionary = main._map_ui.map
		var next: Array = WORLD_MAP.reachable(map, main.run_current, main.run_visited)
		if next.is_empty():
			_fail("no reachable site from %d" % main.run_current)
			break
		var id: int = next[0]
		var node: Dictionary = map.nodes[id]
		main._travel(id)
		await _wait(0.5)
		me = main.players.get_node("1")
		if main.state != main.State.LEVEL:
			_p("site %d %s (region %d): non-combat, back on the map=%s" % [id, WORLD_MAP.SITE_NAMES[node.type], node.region, main.state == main.State.MAP])
			continue
		var spawned := 0
		for c in main.level_layout.chunks:
			me.global_position = main.arena.room_center(c.id)
			me.spawn_point = me.global_position
			await _wait(0.15)
			spawned += main.rooms._enemies.get(c.id, []).size()
			for en in main.enemies.get_children():
				if not en.is_dying():
					en.apply_damage(100000, 1)
			await _wait(0.1)
		await _wait(0.3)
		me.global_position = main.arena.exit_marker.global_position
		await _wait(0.2)
		_p("site %d %s (region %d, %s): %d rooms, %d enemies spawned, exit open=%s, Lv %d" % [
			id, WORLD_MAP.SITE_NAMES[node.type], node.region, main.level_layout.end_role,
			main.level_layout.chunks.size(), spawned, main.exit_open, root.get_node("Progress").level])
		if not main.exit_open:
			_fail("exit did not open at site %d" % id)
			main._set_exit.rpc(true)
		if not main._prompt.visible:
			_fail("no exit prompt at the exit")
		main._complete_site(id)
		await _wait(0.5)
	if main.state != main.State.LOBBY:
		_fail("run did not end in the tavern after the final boss")
	_p("run finished in %d steps, visited %s" % [steps, main.run_visited])
