extends SceneTree
## Renders the campaign map and a few level rooms. godot -s res://tools/campaign_shots.gd -- --out=DIR
## With --rooms: dark level shots instead (rooms_*.png: lit entry area, the dark next area seen through the
## opening with the lantern, an area while its lights come on, the large minimap).
## With --open[=N]: open-map shots of N levels (open_<site>_*.png: whole level from high up with every area lit,
## gameplay-scale views across openings, the fog-of-war minimap).
## (needs a GPU or xvfb-run + lavapipe, see game/README.md)

var main
var out := "/tmp/shots"


func _initialize() -> void:
	_run.call_deferred()


func _wait(t: float) -> void:
	await create_timer(t).timeout


func _shot(name: String) -> void:
	await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("%s/%s.png" % [out, name])
	print("[shot] ", name)


func _run() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.get_slice("=", 1)
	change_scene_to_file("res://scenes/main.tscn")
	await _wait(0.5)
	main = current_scene
	root.get_node("Net").host_game("Host")
	await _wait(0.3)
	if "--rooms" in OS.get_cmdline_user_args():
		await _rooms()
		quit()
		return
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--open"):
			await _open(int(a.get_slice("=", 1)) if "=" in a else 2)
			quit()
			return
	main.run_seed = 4242
	main.run_visited = [0]
	main.run_current = 0
	main._open_map()
	await _wait(1.0)
	await _shot("map")
	var next: Array = main.WORLD_MAP.reachable(main._map_ui.map, 0, [0])
	main._travel(next[0])
	await _wait(1.0)
	var me = main.players.get_node("1")
	for c in main.level_layout.chunks:
		me.global_position = main.arena.room_center(c.id) + Vector3(0, 0, 3)
		main.cam._snap(me.global_position)
		await _wait(1.4)
		await _shot("room_%d_%s" % [c.id, c.role])
	quit()


## Dark level: entry area lit, the dark next area seen from the opening, it lighting up, the big minimap.
func _rooms() -> void:
	main.run_seed = 4242
	main.run_visited = [0]
	main.run_current = 0
	main._open_map()
	await _wait(0.5)
	var next: Array = main.WORLD_MAP.reachable(main._map_ui.map, 0, [0])
	main._travel(next[0])
	await _wait(2.0)
	var me = main.players.get_node("1")
	var arena = main.arena
	me.global_position = arena.room_center(0) + Vector3(0, 0, 2)
	main.cam._snap(me.global_position)
	await _wait(1.0)
	await _shot("rooms_entry_lit")
	var a: Vector3 = arena.room_center(0)
	var b: Vector3 = arena.room_center(1)
	# Walk the tile path towards area 1 and stop on the last entry-area tile at the opening.
	var edge := a
	for t: Vector2i in arena.tile_path(a, b):
		if arena._floor.get(t, -1) != 0:
			break
		edge = arena.tile_pos(t)
		me.global_position = edge
		await _wait(0.15)
	main.cam._snap(edge)
	await _wait(0.6)
	await _shot("rooms_opening_dark")
	me.global_position = edge + (b - a).normalized() * 3.0
	main.cam._snap(b)
	await _wait(0.45)
	await _shot("rooms_lighting_up")
	await _wait(1.2)
	for e in main.enemies.get_children():
		e.apply_damage(1000000, 1)
	await _wait(0.6)
	await _shot("rooms_lit")
	main.rooms.minimap.toggle_big()
	await _wait(0.3)
	await _shot("rooms_minimap_big")


## Open maps: every area lit, the whole level from high up, then gameplay views across each opening.
func _open(levels: int) -> void:
	main.run_seed = 4242
	main.run_visited = [0]
	main.run_current = 0
	main._open_map()
	await _wait(0.5)
	var sites: Array = []
	for n in main._map_ui.map.nodes:
		if main.WORLD_MAP.level_kind(n.type) >= 0 and n.id != 0:
			sites.append(n.id)
	for k in mini(levels, sites.size()):
		var id: int = sites[k * 3 % sites.size()]
		main._start_level(id)
		await _wait(1.0)
		var arena = main.arena
		var me = main.players.get_node("1")
		me.max_hp = 100000
		me.hp = 100000
		for c in main.level_layout.chunks:
			main.rooms._triggered[c.id] = true  # no spawns: look at the architecture
			main.rooms._light(c.id, Vector3.ZERO, 0.0)
		var lo := Vector3(INF, 0, INF)
		var hi := Vector3(-INF, 0, -INF)
		for t in arena._floor:
			var p: Vector3 = arena.tile_pos(t)
			lo = Vector3(minf(lo.x, p.x), 0, minf(lo.z, p.z))
			hi = Vector3(maxf(hi.x, p.x), 0, maxf(hi.z, p.z))
		var tag := "open_%d_%s" % [id, main.level_layout.end_role]
		var env: Environment = main.get_node("WorldEnvironment").environment
		var amb := env.ambient_light_energy
		env.ambient_light_energy = 0.5
		main.cam.size = maxf(hi.x - lo.x, hi.z - lo.z) * 1.05
		main.cam.far = 600.0
		main.cam.distance = 250.0
		me.global_position = (lo + hi) / 2.0
		main.cam._snap((lo + hi) / 2.0)
		main.cam.target = null
		await _wait(0.5)
		await _shot(tag + "_overview")
		env.ambient_light_energy = amb
		main.cam.size = 24.0
		main.cam.distance = 40.0
		main.cam.target = me
		var shots := 0
		for l in main.level_layout.links:
			if shots >= 3:
				break
			var a: Vector3 = arena.room_center(l[0])
			var b: Vector3 = arena.room_center(l[1])
			var mid := a.lerp(b, 0.5)
			me.global_position = arena.free_point_near(mid, 1, 0.6)
			main.cam._snap(me.global_position)
			await _wait(0.6)
			await _shot("%s_link_%d_%d" % [tag, l[0], l[1]])
			shots += 1
		for i in arena.rooms_with_role("reviveshrine"):
			me.global_position = arena.shrine_pos(i) + Vector3(0, 0, 2.5)
			main.cam._snap(me.global_position)
			await _wait(0.6)
			await _shot("%s_reviveshrine_%d" % [tag, i])
		me.global_position = arena.room_center(main.level_layout.chunks.size() / 2)
		main.cam._snap(me.global_position)
		main.rooms.minimap.toggle_big()
		await _wait(0.3)
		await _shot(tag + "_minimap")
		main.rooms.minimap.toggle_big()
