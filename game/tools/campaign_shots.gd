extends SceneTree
## Renders the campaign map and a few level rooms. godot -s res://tools/campaign_shots.gd -- --out=DIR
## With --rooms: dark level shots instead (rooms_*.png: lit entry room, dark hallway with the lantern,
## a room while its lights come on, the large minimap).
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


## Dark level: entry room lit, the hallway beyond it, the next room while its lights come on, the big minimap.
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
	var hall := a
	for k in range(1, 10):
		var p: Vector3 = a.lerp(b, k / 10.0)
		if arena.room_at(p) < 0:
			hall = p
			me.global_position = p
			await _wait(0.2)
	me.global_position = hall
	main.cam._snap(hall)
	await _wait(0.6)
	await _shot("rooms_hallway_dark")
	var into: Vector3 = b + (a - b).normalized() * (arena.rooms[1].size.x * 2.0 - 2.0)
	me.global_position = into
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
