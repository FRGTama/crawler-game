extends SceneTree
## Event lab integration checks with a real guest and late joiner.
## godot --headless --path game -s res://tools/debug_test.gd -- --port=7851
## Add --no-debug-tools to check the disabled mode; --shot=DIR saves a rendered panel screenshot.

const BRIDGE := """extends Node
var handler: Callable
@rpc("any_peer", "call_remote", "reliable")
func cmd(key: String, args: Array) -> void:
	handler.call(key, args, multiplayer.get_remote_sender_id())
"""

var main
var bridge: Node
var fails := 0
var passes := 0
var replies := {}
var processes: Array[int] = []
var port := 7851


func _initialize() -> void:
	_run.call_deferred()


func _wait(t: float) -> void:
	await create_timer(t).timeout


func _until(condition: Callable, timeout := 8.0) -> bool:
	var elapsed := 0.0
	while elapsed < timeout:
		if condition.call():
			return true
		await _wait(0.05)
		elapsed += 0.05
	return condition.call()


func check(ok: bool, label: String) -> void:
	passes += int(ok)
	fails += int(not ok)
	print("[debug-test] %s %s" % ["PASS" if ok else "FAIL", label])


func _run() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--port="):
			port = int(a.get_slice("=", 1))
	var script := GDScript.new()
	script.source_code = BRIDGE
	script.reload()
	bridge = Node.new()
	bridge.set_script(script)
	bridge.name = "DebugTestBridge"
	bridge.set("handler", _command)
	root.add_child(bridge)
	change_scene_to_file("res://scenes/main.tscn")
	await _wait(0.5)
	main = current_scene
	if "--guest" in OS.get_cmdline_user_args():
		root.get_node("Net").join_game("127.0.0.1", "Guest")
		return
	await _host()
	for pid in processes:
		if OS.is_process_running(pid):
			OS.kill(pid)
	print("[debug-test] %d passed, %d failed" % [passes, fails])
	quit(1 if fails > 0 else 0)


func _spawn_guest() -> int:
	var args := ["--headless", "--path", ProjectSettings.globalize_path("res://"),
		"--log-file", OS.get_environment("TEMP").path_join("crawler-debug-guest-%d.log" % processes.size()),
		"-s", "res://tools/debug_test.gd", "--", "--guest", "--port=%d" % port]
	var pid := OS.create_process(OS.get_executable_path(), args)
	processes.append(pid)
	return pid


func _command(key: String, args: Array, sender: int) -> void:
	if main.multiplayer.is_server():
		replies[key] = args[0]
		return
	if sender != 1:
		return
	var p = main.players.get_node_or_null(str(main.multiplayer.get_unique_id()))
	var result := {}
	match key:
		"state":
			result = {"role": main.my_role, "hp": p.hp if p else -1, "down": p.down_state if p else -1,
				"pos": p.global_position if p else Vector3.ZERO, "level": root.get_node("Progress").level,
				"feather": root.get_node("Progress").has_revive_relic(), "button": main.debug_tools.toggle_button.visible}
		"forbidden":
			# Leave the host's RPC context before simulating a guest's own local calls.
			await process_frame
			var before: String = main.my_role
			var hp_before: int = p.hp
			var accepted: bool = main.debug_tools.execute("role_spy", main.multiplayer.get_unique_id())
			main.debug_tools._set_role("spy")
			main.debug_tools._apply_event(main.multiplayer.get_unique_id(), "damage", Vector3.ZERO)
			result = {"blocked": not accepted and main.my_role == before and p.hp == hp_before}
	bridge.cmd.rpc_id(1, key, [result])


func _ask(peer: int, key := "state") -> Dictionary:
	replies.erase(key)
	bridge.cmd.rpc_id(peer, key, [])
	await _until(func() -> bool: return replies.has(key))
	return replies.get(key, {})


func _key(code: Key) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.keycode = code
	event.pressed = true
	Input.parse_input_event(event)
	await process_frame
	event = InputEventKey.new()
	event.physical_keycode = code
	event.keycode = code
	Input.parse_input_event(event)
	await process_frame


func _host() -> void:
	var debug = main.debug_tools
	check(not debug.toggle_button.visible, "no debug button on the main menu")
	root.get_node("Net").host_game("Host")
	main._start_campaign()
	await _wait(0.3)
	if "--no-debug-tools" in OS.get_cmdline_user_args():
		check(not debug.enabled and not debug.available(), "explicit flag disables debug tools")
		debug.set_open(true)
		check(not debug.is_open() and not debug.toggle_button.visible, "disabled lab cannot be opened")
		check(not debug.execute("role_spy", 1) and main.spy_peer == -1, "disabled commands leave role unchanged")
		debug._apply_event(1, "xp", Vector3.ZERO)
		check(root.get_node("Progress").level == 1, "disabled owner RPC cannot change progression")
		return
	check(debug.enabled and debug.toggle_button.visible, "debug build exposes host button on the map")
	check(debug.execute("test_level", 1), "map shortcut enters a reachable combat site")
	await _wait(0.4)
	check(main.state == main.State.LEVEL and main.run_turn == 1, "test site uses normal campaign travel and turn cost")
	var host = main.players.get_node("1")
	await _key(KEY_F3)
	check(debug.is_open() and main.ui_blockers.has("debug") and main.ui_open, "F3 opens modal lab")
	var before: Vector3 = host.global_position
	Input.action_press("move_up")
	Input.action_press("attack")
	Input.action_press("ability")
	await _wait(0.2)
	Input.action_release("move_up")
	check(host.global_position.distance_to(before) > 0.2, "walking continues while the lab is open")
	check(host._attack_cd <= 0.0 and not host._blocking, "the lab blocks attack and ability input")
	await _key(KEY_ESCAPE)
	check(not debug.is_open() and not main.ui_blockers.has("debug") and main.state == main.State.LEVEL, "Esc closes lab without leaving the level")
	await _wait(0.1)
	check(host._attack_cd <= 0.0 and not host._blocking, "held menu presses stay blocked after closing")
	Input.action_release("attack")
	Input.action_release("ability")
	await process_frame
	await _menu_click_check(host)
	await _key(KEY_M)
	before = host.global_position
	Input.action_press("move_down")
	await _wait(0.2)
	Input.action_release("move_down")
	check(main.rooms.minimap.big and main.rooms.minimap.visible and host.global_position.distance_to(before) > 0.2,
		"walking continues with the expanded dungeon map")
	await _key(KEY_M)
	check(not debug.execute("damage", 999999), "disconnected target is refused")
	check(not debug.execute("missing-event", 1), "unknown event is refused")
	check(not debug.execute("area", 1, -1), "invalid destination is refused")
	_spawn_guest()
	var joined := await _until(func() -> bool: return main.players.get_child_count() == 2)
	check(joined, "real guest joins the current level")
	if not joined:
		return
	await _wait(0.5)
	var guest := -1
	for p in main.players.get_children():
		if p.name != "1":
			guest = p.name.to_int()
	var state := await _ask(guest)
	check(not state.is_empty() and not state.get("button", true), "guest has no debug controls")
	var denied := await _ask(guest, "forbidden")
	check(denied.get("blocked", false), "guest cannot execute events or call owner handlers directly")
	debug.execute("role_spy", guest)
	state = await _ask(guest)
	check(main.spy_peer == guest and main.my_role == "hero" and state.get("role") == "spy", "host can make the guest Imposter")
	debug.execute("role_spy", 1)
	state = await _ask(guest)
	check(main.spy_peer == 1 and main.my_role == "spy" and state.get("role") == "hero", "new Imposter demotes the previous one")
	debug.execute("role_hero", 1)
	check(main.spy_peer == -1 and main.my_role == "hero", "host can return to Hero even in campaign mode")
	debug.execute("role_spy", guest)
	var original_host: Vector3 = host.global_position
	var guest_start: Vector3 = main.players.get_node(str(guest)).global_position
	debug.execute("teleport", guest)
	await _wait(0.3)
	state = await _ask(guest)
	var target_pos: Vector3 = state.get("pos", Vector3.ZERO)
	check(target_pos.distance_to(guest_start) > 4.0 and host.global_position.distance_to(original_host) < 0.1, "teleport affects only selected guest")
	check(main.arena.room_at(target_pos) >= 0 and main.arena.is_free(target_pos, 0.9), "teleport lands on clear level floor")
	debug.execute("area", guest, 0)
	await _wait(0.2)
	debug.execute("heal", guest)
	await _wait(0.1)
	state = await _ask(guest)
	var full_hp: int = state.get("hp", -1)
	debug.execute("damage", guest)
	await _wait(0.1)
	state = await _ask(guest)
	check(state.get("hp") == full_hp - 25 and host.hp == host.max_hp, "raw damage simulation changes selected guest HP only")
	debug.execute("heal", guest)
	debug.execute("down", guest)
	await _wait(0.1)
	state = await _ask(guest)
	check(state.get("down") == 1 and state.get("hp") == 0, "host can knock down guest")
	debug.execute("skeleton", guest)
	await _wait(0.1)
	state = await _ask(guest)
	check(state.get("down") == 2, "host can advance guest to skeleton")
	check(not debug.execute("teleport", guest), "fallen targets must be restored before teleport")
	debug.execute("heal", guest)
	await _wait(0.1)
	state = await _ask(guest)
	check(state.get("down") == 0 and state.get("hp") == full_hp, "restore revives guest at full health")
	debug.execute("xp", guest)
	debug.execute("feather", guest)
	state = await _ask(guest)
	check(state.get("level") == 2 and state.get("feather", false) and root.get_node("Progress").level == 1, "level and feather are granted only to selected owner")
	var chests: int = main.loot.chest_count()
	debug.execute("chest", 1)
	debug.execute("elite_chest", 1)
	check(main.loot.chest_count() == chests + 2, "normal and elite reward chests spawn")
	debug.execute("elite", 1)
	check(main.enemies.get_children().any(func(e) -> bool: return e.elite == 3), "elite enemy spawns with two buffs")
	debug.execute("clear", 1)
	check(main.enemies.get_children().filter(func(e) -> bool: return main.arena.room_at(e.global_position) == 0).all(func(e) -> bool: return e.is_dying()), "clear command defeats enemies in selected area")
	_spawn_guest()
	joined = await _until(func() -> bool: return main.players.get_child_count() == 3)
	check(joined, "late joiner connects after role overrides")
	if joined:
		await _wait(0.4)
		for p in main.players.get_children():
			var id: int = p.name.to_int()
			if id not in [1, guest]:
				state = await _ask(id)
				check(state.get("role") == "hero", "late joiner receives Hero while existing Imposter is kept")
	debug.set_open(true)
	await _wait(0.2)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--shot="):
			var path := a.trim_prefix("--shot=").path_join("debug-lab.png")
			await RenderingServer.frame_post_draw
			root.get_texture().get_image().save_png(path)
			print("[debug-test] screenshot ", path)
			root.size = Vector2i(1000, 650)
			await _wait(0.3)
			await RenderingServer.frame_post_draw
			root.get_texture().get_image().save_png(a.trim_prefix("--shot=").path_join("debug-lab-small.png"))
	main._back_to_lobby()
	await _wait(0.2)
	check(not debug.is_open() and not main.ui_blockers.has("debug") and main.my_role == "" and main.spy_peer == -1, "return to lobby clears role overrides and modal blocker")


func _menu_click_check(host: Node3D) -> void:
	var layer := CanvasLayer.new()
	layer.layer = 101
	root.add_child(layer)
	var button := Button.new()
	button.position = Vector2(2, 2)
	button.size = Vector2(28, 28)
	layer.add_child(button)
	var clicked := [false]
	button.pressed.connect(func() -> void: clicked[0] = true)
	await process_frame
	var cursor := InputEventMouseMotion.new()
	cursor.position = button.get_global_rect().get_center()
	cursor.global_position = cursor.position
	root.push_input(cursor, true)
	await process_frame
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.button_mask = MOUSE_BUTTON_MASK_LEFT
	click.position = cursor.position
	click.global_position = click.position
	click.pressed = true
	Input.action_press("attack")
	root.push_input(click, true)
	await _wait(0.12)
	check(host._attack_cd <= 0.0, "clicking a non-modal UI button does not also attack")
	click = click.duplicate()
	click.pressed = false
	click.button_mask = 0
	Input.action_release("attack")
	root.push_input(click, true)
	await process_frame
	check(clicked[0], "the menu button received its click")
	layer.queue_free()
	await process_frame
	var attack_key := InputEventKey.new()
	attack_key.physical_keycode = KEY_J
	attack_key.pressed = true
	Input.action_press("attack")
	root.push_input(attack_key, true)
	await _wait(0.1)
	Input.action_release("attack")
	check(host._attack_cd > 0.0, "a fresh combat press outside the menu starts an attack")
