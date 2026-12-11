extends SceneTree
## Renders the sacrificial revive altar in a level's shrine area: dark (before anyone walks in), lit, a
## close-up, and right after a sacrifice pulse.
## xvfb-run -a godot -s res://tools/altar_shots.gd -- --out=DIR --port=N  (needs a GPU or lavapipe)

const WORLD_MAP := preload("res://scripts/world_map.gd")
const LEVEL_GEN := preload("res://scripts/level_gen.gd")
const ALTAR := preload("res://scripts/altar.gd")

var main
var out := "/home/user/work/shots/altar"


func _initialize() -> void:
	_run.call_deferred()


func _wait(t: float) -> void:
	await create_timer(t).timeout


func _shot(name: String) -> void:
	await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("%s/%s.png" % [out, name])
	print("[shot] ", name)


## [run seed, site id, shrine chunk id] of a level in `region` with a revive shrine area.
func _find_site(region: int) -> Array:
	for s in range(1, 2000):
		var run_seed := s * 7919 + 101
		var map := WORLD_MAP.generate(run_seed)
		for node in map.nodes:
			var kind := WORLD_MAP.level_kind(node.type)
			if kind < 0 or node.region != region:
				continue
			var layout := LEVEL_GEN.generate(WORLD_MAP.site_seed(run_seed, node.id), kind, node.region)
			for c in layout.chunks:
				if c.role == "reviveshrine":
					return [run_seed, node.id, c.id]
	return []


func _run() -> void:
	var region := 0
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.get_slice("=", 1)
		elif a.begins_with("--region="):
			region = int(a.get_slice("=", 1))
	DirAccess.make_dir_recursive_absolute(out)
	change_scene_to_file("res://scenes/main.tscn")
	await _wait(0.5)
	main = current_scene
	root.get_node("Net").host_game("Host")
	await _wait(0.3)
	var site := _find_site(region)
	if site.is_empty():
		print("[shot] no shrine site found")
		quit()
		return
	main.run_seed = site[0]
	main.run_visited = [0]
	main.run_current = 0
	main._start_level(site[1])
	await _wait(0.8)
	var me = main.players.get_node("1")
	me.max_hp = 100000
	me.hp = 100000
	var i: int = site[2]
	var altar_pos: Vector3 = main.arena.shrine_pos(i)
	var altar: Node3D = ALTAR.nearest(self, altar_pos)
	print("[shot] site %s, altar node %s" % [str(site), altar])
	# Dark: the player waits in another area, the camera looks at the altar.
	main.cam.follow_speed = 0.0  # the camera stays where _snap puts it
	me.global_position = main.arena.room_center(0)
	main.cam._snap(altar_pos)
	await _wait(1.5)
	await _shot("1_dark_wide")
	main.cam.size = 10.0
	await _shot("2_dark_close")
	# Lit: walk in, the area lights up.
	me.global_position = altar_pos + Vector3(-2.6, 0, 1.2)
	main.cam.size = 24.0
	await _wait(2.5)
	main.cam._snap(altar_pos)
	await _shot("3_lit_wide")
	main.cam.size = 10.0
	await _shot("4_lit_close")
	ALTAR.pulse(altar)
	await _wait(0.12)
	await _shot("5_pulse_close_start")
	await _wait(0.3)
	await _shot("6_pulse_close_mid")
	main.cam.size = 24.0
	await _wait(1.6)
	await _shot("7_after_pulse_wide")
	# Front view at a low angle (how the model reads up close).
	main.cam.size = 5.0
	await _shot("8_detail")
	quit()
