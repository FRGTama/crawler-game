extends SceneTree
## Renders the challenge room (sealed gates, elites) and a downed player.
## xvfb-run -a godot -s res://tools/feature_shots.gd -- --out=DIR --port=N  (needs a GPU or lavapipe)

const WORLD_MAP := preload("res://scripts/world_map.gd")
const LEVEL_GEN := preload("res://scripts/level_gen.gd")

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


func _find_site(region: int) -> Array:
	for s in range(1, 400):
		var run_seed := s * 7919 + 101
		var map := WORLD_MAP.generate(run_seed)
		for node in map.nodes:
			var kind := WORLD_MAP.level_kind(node.type)
			if kind < 0 or node.region != region:
				continue
			var layout := LEVEL_GEN.generate(WORLD_MAP.site_seed(run_seed, node.id), kind, node.region)
			for c in layout.chunks:
				if c.role == "challenge":
					return [run_seed, node.id, c.id]
	return []


func _run() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.get_slice("=", 1)
	change_scene_to_file("res://scenes/main.tscn")
	await _wait(0.5)
	main = current_scene
	root.get_node("Net").host_game("Host")
	await _wait(0.3)
	main.challenge.elite_chance_override = 0.6
	var site := _find_site(1)
	main.run_seed = site[0]
	main.run_visited = [0]
	main.run_current = 0
	main._start_level(site[1])
	await _wait(0.6)
	var me = main.players.get_node("1")
	me.max_hp = 100000
	me.hp = 100000
	var i: int = site[2]
	me.global_position = main.arena.room_center(i) + Vector3(0, 0, 4)
	main.cam._snap(me.global_position)
	await _wait(3.5)
	await _shot("challenge_sealed_elites")
	# Clear every wave, then show the open room with the reward chest.
	for k in 80:
		for e in main.rooms.alive_in(i):
			e.apply_damage(1000000, 1)
		await _wait(0.5)
		if main.rooms.is_cleared(i):
			break
	await _wait(2.0)
	me.global_position = main.arena.room_center(i) + Vector3(0, 0, 2.5)
	main.cam._snap(me.global_position)
	await _wait(1.0)
	await _shot("challenge_cleared_chest")
	me.max_hp = 100
	me.hp = 1
	me.receive_damage.rpc_id(1, 50, me.global_position + Vector3(1, 0, 0), "")
	me.global_position += Vector3(-3, 0, 2)
	main.cam._snap(me.global_position)
	await _wait(2.5)
	await _shot("player_downed")
	quit()
