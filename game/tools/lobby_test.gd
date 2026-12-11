extends SceneTree
## Tavern lobby: host here, a guest in a second process (`--join --pick=3`, it readies on its own).
## Checks picks, lock-in rules, countdown cancel, the launch into the map with each peer's hero,
## spy dealing, and the way back to the lobby after a run.
## godot --headless -s res://tools/lobby_test.gd -- --port=N [--mode=spy]

var fails := 0
var main
var guest_pid := -1


func _initialize() -> void:
	_run.call_deferred()


func _wait(t: float) -> void:
	await create_timer(t).timeout


func check(ok: bool, what: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + what)
	if not ok:
		fails += 1


func _until(cond: Callable, timeout: float) -> bool:
	var t := 0.0
	while t < timeout:
		if cond.call():
			return true
		await _wait(0.1)
		t += 0.1
	return cond.call()


func _tap_key(code: Key) -> void:
	var viewport: Viewport = main.hero_select.ui if main.hero_select.is_open() else root
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.pressed = true
	if viewport is Window and viewport != root:
		viewport.window_input.emit(event)
	viewport.push_input(event, true)
	event = event.duplicate()
	event.pressed = false
	viewport.push_input(event, true)
	await process_frame


func _click_button(button: Button) -> void:
	if button.get_viewport() != root:
		button.pressed.emit()
		await process_frame
		return
	await _click(button.get_global_rect().get_center(), button.get_viewport())


func _click(at: Vector2, viewport: Viewport = root) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = at
	motion.global_position = at
	viewport.push_input(motion, true)
	await process_frame
	var click := InputEventMouseButton.new()
	click.position = at
	click.global_position = at
	click.button_index = MOUSE_BUTTON_LEFT
	click.button_mask = MOUSE_BUTTON_MASK_LEFT
	click.pressed = true
	viewport.push_input(click, true)
	await process_frame
	click = click.duplicate()
	click.button_mask = 0
	click.pressed = false
	viewport.push_input(click, true)
	await process_frame


func _tavern_shot(name: String) -> void:
	if DisplayServer.get_name() == "headless" or not "--tavern-shots" in OS.get_cmdline_user_args():
		return
	await RenderingServer.frame_post_draw
	var viewport: Viewport = main.hero_select.ui if main.hero_select.is_open() else root
	viewport.get_texture().get_image().save_png(ProjectSettings.globalize_path("res://.godot/%s.png" % name))


func _header_visible() -> bool:
	return main._lobby_info.is_visible_in_tree() and main._copy_address.is_visible_in_tree() and main._leave_lobby_button.is_visible_in_tree()


func _run() -> void:
	if DisplayServer.get_name() == "headless":
		root.size = Vector2i(960, 540)
	var net = root.get_node("Net")
	var mode := "campaign"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--mode="):
			mode = a.get_slice("=", 1)
	change_scene_to_file("res://scenes/main.tscn")
	await _wait(0.5)
	main = current_scene
	if "--client" in OS.get_cmdline_user_args():
		var spawned := await _until(func() -> bool: return main.players.has_node(str(main.multiplayer.get_unique_id())), 8.0)
		if not spawned:
			return
		var me: Node = main.players.get_node(str(main.multiplayer.get_unique_id()))
		var old_id := me.get_instance_id()
		me.hp = 35
		me.mana = 12
		me._ability_cd = 100.0
		main.request_hero.rpc_id(1, 3)
		var reset := await _until(func() -> bool:
			var current: Node = main.players.get_node_or_null(str(main.multiplayer.get_unique_id()))
			return current != null and current.get_instance_id() != old_id and current.character == 3, 4.0)
		if reset:
			me = main.players.get_node(str(main.multiplayer.get_unique_id()))
			if me.hp == me.max_hp and me.mana == me.max_mana and me._ability_cd <= 0.0:
				print("[lobby-guest] reset verified")
		main.request_lock_in.rpc_id(1, true)
		if mode == "spy":
			Engine.time_scale = 0.5
			var revealed := await _until(func() -> bool: return main._role_reveal._root.visible, 14.0)
			if revealed:
				var want_title := "The Demon King's Spy" if main.my_role == "spy" else "Hero of the Party"
				if main._role_reveal._title.text == want_title and not main.hero_select.loading.visible:
					print("[lobby-guest] verified ", main.my_role)
		return
	print("[lobby] mode ", mode)
	check(main.state == main.State.MENU and main._main_menu.visible, "starts on the main menu")
	main._main_menu.create_requested.emit(mode, "Tama")
	await _wait(0.3)
	check(main.state == main.State.LOBBY, "Create lobby opens the tavern")
	check(not main.hero_select.is_open() and not main._main_menu.visible, "tavern starts without a menu over it")
	check(main.players.get_child_count() == 1, "the host has a playable avatar in the tavern")
	check(main.lobby_mode == mode, "lobby mode is " + mode)
	check(main.lobby.size() == 1 and main.lobby[1].cls == -1, "host listed with no hero")
	check(_header_visible() and main._lobby_info.text.contains("port %d  ·  1/5 players" % net.PORT),
		"lobby address, port, player count, Copy Address and Leave Lobby are visible in the tavern")
	var avatar: Node3D = main.players.get_node("1")
	main.cam._snap(avatar.global_position)
	await _tavern_shot("tavern-interior")
	check(main._change_character.visible, "Change Character is visible while waiting in the tavern")
	await _click_button(main._change_character)
	check(main.hero_select.is_open() and main.ui_blockers.has("hero_picker"), "the lobby button opens the picker away from the table")
	check(main.hero_select.ui is Window and not main.hero_select.ui.find_children("*", "Button", true, false).any(
		func(button: Button) -> bool: return button.text == "Ready"), "character selection is a window with no Ready button")
	check(_header_visible(), "the same lobby header stays visible in the character picker")
	await _tavern_shot("tavern-character-picker")
	await _tap_key(KEY_ESCAPE)
	check(not main.hero_select.is_open() and not main.ui_blockers.has("hero_picker"), "Esc closes the character picker")
	await _tap_key(KEY_E)
	check(not main._map_ui.visible, "the table can only be opened nearby")
	avatar.global_position = Vector3(8.0, 0, 2.0)
	Input.action_press("move_right")
	Input.action_press("move_down")
	var outdoors := await _until(func() -> bool: return avatar.global_position.x > 12.1, 1.7)
	Input.action_release("move_right")
	Input.action_release("move_down")
	check(outdoors and avatar.global_position.y > -0.2, "movement takes the player through the doorway onto the yard floor")
	var dummy: Node3D = main.arena.practice_dummy
	avatar.global_position = dummy.global_position - Vector3(1.8, 0, 0)
	main.cam._snap(avatar.global_position)
	main.request_melee.rpc_id(1, avatar.global_position, Vector3.RIGHT, 33)
	var swept := await _until(func() -> bool: return dummy.last_damage == 33, 1.0)
	check(swept and dummy._number.visible, "a real melee sweep shows damage on the dummy")
	await _tavern_shot("tavern-yard")
	avatar.global_position = dummy.global_position - Vector3(4.0, 0, 0)
	main.request_projectile.rpc_id(1, 0, avatar.global_position + Vector3.UP, Vector3.RIGHT, 44)
	check(await _until(func() -> bool: return dummy.last_damage == 44, 1.0), "a projectile also hits the dummy")
	check(root.get_node("Progress").level == 1, "the dummy does not award levels")
	avatar.global_position = main.arena.war_table_pos + Vector3(0, 0, 2.0)
	await process_frame
	await _tap_key(KEY_E)
	var seed_value: int = main.lobby_seed
	check(main._map_ui.visible and main._map_ui.run_seed == seed_value and main.ui_blockers.has("war_table"),
		"E at the war table opens the next run's map")
	var bounds: Rect2 = main._map_ui.get_global_rect()
	var viewport := root.get_visible_rect()
	check(bounds.size.x < viewport.size.x and bounds.size.y < viewport.size.y
		and bounds.get_center().distance_to(viewport.get_center()) <= 1.0 and not root.disable_3d,
		"the map is a centered popup over the live tavern")
	check(not main._map_ui._panel.visible and main._map_ui._lobby_ready.visible, "the popup displays the map and Ready without the travel sidebar")
	check(_header_visible() and bounds.position.y >= main._lobby_header.get_global_rect().end.y,
		"the War Table popup leaves lobby info and Leave Lobby visible above it")
	await _tavern_shot("tavern-war-table")
	check(main._map_ui._lobby_close.visible and main._map_ui._lobby_close.get_global_rect().position.x > main._map_ui._lobby_ready.get_global_rect().position.x,
		"Close sits beside Ready on the lobby map")
	await _click_button(main._map_ui._lobby_close)
	check(not main._map_ui.visible and not main.ui_blockers.has("war_table"), "the map Close button dismisses the popup")
	await _tap_key(KEY_E)
	await _tap_key(KEY_ESCAPE)
	check(not main._map_ui.visible, "Esc also closes the popup")
	await process_frame
	await _click_button(main._change_character)
	check(main.hero_select.is_open(), "Change Character is available after closing the map")
	# Lock in needs a pick.
	main.request_lock_in.rpc_id(1, true)
	await _wait(0.2)
	check(not main.lobby[1].ready, "cannot lock in without a hero")
	var previous_id := avatar.get_instance_id()
	avatar.hp = 35
	avatar.mana = 12
	avatar._ability_cd = 100.0
	avatar._attack_cd = 100.0
	avatar._combo = 2
	avatar.global_position = main.arena.practice_dummy.global_position + Vector3(0, 0, 2)
	root.get_node("Progress").apply_card({"type": "relic", "id": "whetstone"})
	await _click_button(main.hero_select._cards[1])
	await _wait(0.2)
	avatar = main.players.get_node("1")
	check(main.lobby[1].cls == 1, "host picked Barbarian")
	check(main.hero_select._hero_name.text == "Barbarian", "your-hero panel shows the pick")
	check(avatar.character == 1 and avatar.get_instance_id() != previous_id, "changing character replaces the lobby avatar")
	check(avatar.hp == avatar.max_hp and avatar.mana == avatar.max_mana and avatar._ability_cd <= 0.0
		and avatar._attack_cd <= 0.0 and avatar._combo == 0 and root.get_node("Progress").relics.is_empty(),
		"the new character starts with full resources, fresh cooldowns and cleared progression")
	check(avatar.global_position.distance_to(avatar.spawn_point) < 0.1, "the new character returns to the tavern spawn")
	# Return to the table before the later Ready interaction.
	avatar.global_position = main.arena.war_table_pos + Vector3(0, 0, 2)
	# Guest joins and locks in on its own.
	var port: int = net.PORT
	var guest_log := OS.get_environment("TEMP").path_join("crawler-lobby-guest-%d.log" % port)
	var args := ["--headless", "--path", ProjectSettings.globalize_path("res://"), "--log-file", guest_log,
		"-s", "res://tools/lobby_test.gd", "--", "--client", "--join=127.0.0.1", "--port=%d" % port, "--mode=" + mode]
	guest_pid = OS.create_process(OS.get_executable_path(), args)
	var joined := await _until(func() -> bool: return main.lobby.size() == 2, 10.0)
	check(joined, "guest joined the lobby")
	var gid := -1
	for id in main.lobby:
		if id != 1:
			gid = id
	var g_ready := await _until(func() -> bool: return gid >= 0 and main.lobby[gid].ready, 6.0)
	check(g_ready and main.lobby[gid].cls == 3, "guest picked Rogue and locked in")
	check("[lobby-guest] reset verified" in FileAccess.get_file_as_string(guest_log), "the guest also respawns with full resources and fresh cooldowns")
	check(main._lobby_info.text.contains("2/5 players"), "the header reflects guests joining")
	check(main.lobby_names.get(gid, "") == "Guest", "lobby_names follows the roster")
	check(main.players.get_node_or_null(str(gid)) != null and not main.combat_targets(1).has(main.players.get_node(str(gid))),
		"the guest spawns in the tavern and is excluded from practice hits")
	check(main._countdown == 0, "no countdown while the host is still choosing")
	# Picking while locked in is refused.
	await _tap_key(KEY_ESCAPE)
	await _tap_key(KEY_E)
	await _click_button(main._map_ui._lobby_ready)
	await _wait(0.3)
	check(main.lobby[1].ready, "host locked in")
	check(main._countdown > 0, "countdown started when everyone is ready")
	check(main._map_ui._lobby_ready.text.begins_with("Cancel ready"), "the map shows the ready countdown")
	main.request_hero.rpc_id(1, 4)
	await _wait(0.2)
	check(main.lobby[1].cls == 1, "cannot change hero while locked in")
	# Unready cancels.
	await _click_button(main._map_ui._lobby_ready)
	await _wait(0.2)
	check(main._countdown == 0 and not main.lobby[1].ready, "stepping out cancels the countdown")
	await _wait(1.5)
	check(main.state == main.State.LOBBY, "still in the lobby after the cancelled countdown")
	main.request_hero.rpc_id(1, 2)
	await _wait(0.2)
	main.players.get_node("1").global_position = main.arena.war_table_pos + Vector3(0, 0, 2)
	await _tap_key(KEY_ESCAPE)
	await _tap_key(KEY_E)
	await _click_button(main._map_ui._lobby_ready)
	# Countdown -> loading -> run.
	var loading := await _until(func() -> bool: return main.hero_select.loading.visible, 5.0)
	check(loading, "loading screen after the countdown")
	if mode == "spy":
		check(main.spy_peer in [1, gid], "exactly one spy dealt among the party")
		check(main.my_role == ("spy" if main.spy_peer == 1 else "hero"), "host told only its own role")
		check(main.hero_select._load_title.text == "Entering the dungeon", "the loading card keeps roles private")
		await _wait(0.70)
		check(not main._role_reveal._root.visible and not main._ability_hud._spy
			and main._intro_waiting.has(gid) and main.players.get_child_count() == 0,
			"the host holds the reveal while the slower guest finishes loading")
		var shown := await _until(func() -> bool: return main._role_reveal._root.visible, 4.0)
		var own_title := "The Demon King's Spy" if main.spy_peer == 1 else "Hero of the Party"
		check(shown and main._role_reveal._title.text == own_title and main.players.get_child_count() == 0,
			"the private cinematic reveals the local role before anyone spawns")
		for arg in OS.get_cmdline_user_args():
			if arg.begins_with("--shot=") and shown and DisplayServer.get_name() != "headless":
				await _wait(0.5)
				await RenderingServer.frame_post_draw
				root.get_texture().get_image().save_png(arg.trim_prefix("--shot="))
	else:
		check(main.my_role == "", "no roles outside spy mode")
		check(main.hero_select._load_title.text == ("To the training hall" if mode == "practice" else "Setting out"), "mode loading card shown")
	var want: int = main.State.PRACTICE if mode == "practice" else (main.State.LEVEL if mode == "spy" else main.State.MAP)
	var started := await _until(func() -> bool: return main.state == want and main._intro_token == 0, 8.0)
	check(started, "the run started (state %d)" % main.state)
	check(mode == "practice" or main.run_seed == seed_value, "the launched route matches the war table")
	check(not main.hero_select.is_open() and not main.hero_select.loading.visible and not main._lobby_header.visible,
		"lobby controls and loading are hidden in the run")
	var got := await _until(func() -> bool: return main.players.get_child_count() == 2, 4.0)
	check(got, "both players spawned")
	var hp = main.players.get_node_or_null("1")
	var gp = main.players.get_node_or_null(str(gid))
	var gchar := await _until(func() -> bool: return gp != null and gp.character == 3, 4.0)
	check(hp != null and hp.character == 2, "host plays the picked Mage")
	check(gchar, "guest plays the picked Rogue (replicated)")
	if mode == "spy":
		var remote_role := "hero" if main.spy_peer == 1 else "spy"
		check(("[lobby-guest] verified " + remote_role) in FileAccess.get_file_as_string(guest_log),
			"the guest sees its own distinct role")
		var faded := await _until(func() -> bool: return not main._role_reveal._root.visible, 2.0)
		check(faded and main.site_id == 1 and not main.ui_blockers.has("role_reveal"), "the reveal fades into the first playable level")
	elif mode != "practice":
		check(main._map_ui.size.is_equal_approx(viewport.size), "campaign travel still uses the full-screen map")
		# Into a level to make sure the challenge-room systems still run after the new lobby.
		var map: Dictionary = main._map_ui.map
		var first: int = main.WORLD_MAP.reachable(map, 0, [0])[0]
		main._start_level(first)
		await _wait(1.0)
		check(main.state == main.State.LEVEL, "travelled into a level")
		check(main.rooms.has_method("host_tick") and main.arena.rooms_with_role("challenge") is Array, "level systems present")
	# Back to the tavern: ready reset, picks kept, avatars respawned.
	main._back_to_lobby()
	await _wait(0.5)
	check(main.state == main.State.LOBBY and not main.hero_select.is_open() and main._change_character.visible,
		"back in the walkable tavern with Change Character available")
	check(main.players.get_child_count() == 2 and is_instance_valid(main.arena.practice_dummy), "players respawn with a fresh training dummy")
	check(not main.lobby[1].ready and main.lobby[1].cls == 2, "host ready reset, pick kept")
	check(main.lobby.has(gid) and main.lobby[gid].cls == 3 and not main.lobby[gid].ready, "guest ready reset, pick kept")
	# Guest leaves.
	OS.kill(guest_pid)
	guest_pid = -1
	var gone := await _until(func() -> bool: return main.lobby.size() == 1, 40.0)  # ENet notices a killed peer after its timeout
	check(gone, "a guest who quits leaves the roster")
	check(main._lobby_info.text.contains("1/5 players"), "the header updates after the guest leaves")
	main.players.get_node("1").global_position = main.arena.war_table_pos + Vector3(0, 0, 2)
	await _tap_key(KEY_E)
	check(main._map_ui.visible and _header_visible(), "Leave Lobby is accessible from an open map popup")
	await _click_button(main._leave_lobby_button)
	await _wait(0.2)
	main = current_scene
	check(main.state == main.State.MENU and not main._lobby_header.visible, "clicking Leave Lobby returns to the main menu")
	print("[lobby] %s mode: %d failures" % [mode, fails])
	quit(1 if fails > 0 else 0)
