extends SceneTree
## Renders the campaign map and a few level rooms. godot -s res://tools/campaign_shots.gd -- --out=DIR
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
