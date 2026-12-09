extends SceneTree
## Renders the main menu, the hero-select lobby (host + a real guest + two fake roster rows) and the loading screens.
## xvfb-run -a godot -s res://tools/lobby_shots.gd -- --out=DIR --port=N  (needs a GPU or lavapipe)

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
	var net = root.get_node("Net")
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.get_slice("=", 1)
	DirAccess.make_dir_recursive_absolute(out)
	change_scene_to_file("res://scenes/main.tscn")
	await _wait(1.0)
	main = current_scene
	main._main_menu.name_edit.text = "Tama"
	await _wait(1.0)
	await _shot("01_menu_campaign")
	main._main_menu.choose("spy")
	main._main_menu._join_box.visible = true
	await _wait(0.5)
	await _shot("02_menu_spy_join")
	main._main_menu.create_requested.emit("spy", "Tama")
	await _wait(0.5)
	var guest := OS.create_process(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"),
		"res://scenes/main.tscn", "--", "--join=127.0.0.1", "--pick=3", "--port=%d" % net.PORT])
	var t := 0.0
	while main.lobby.size() < 2 and t < 15.0:
		await _wait(0.2)
		t += 0.2
	await _wait(1.5)
	# Two pretend friends so the party panel and pedestals are full.
	main.lobby[901] = {"name": "Mira", "cls": 4, "ready": true}
	main.lobby[902] = {"name": "Bram", "cls": -1, "ready": false}
	main._sync_lobby_all()
	await _wait(1.0)
	await _shot("03_lobby_choosing")
	main.request_hero.rpc_id(1, 0)
	await _wait(1.5)
	await _shot("04_lobby_picked")
	main.request_lock_in.rpc_id(1, true)
	await _wait(1.2)
	await _shot("05_lobby_waiting")
	main.lobby[902].cls = 1
	main.lobby[902].ready = true
	main._sync_lobby_all()
	main._check_all_ready()
	await _wait(1.3)
	await _shot("06_lobby_countdown")
	main._countdown_run += 1  # stop the countdown; render the loading cards by hand
	main._begin_loading("spy", "spy", 0)
	await _wait(1.5)
	await _shot("07_loading_spy")
	main._begin_loading("spy", "hero", 0)
	await _wait(0.8)
	await _shot("08_loading_hero")
	main._begin_loading("campaign", "", 0)
	await _wait(0.8)
	await _shot("09_loading_campaign")
	OS.kill(guest)
	quit()
