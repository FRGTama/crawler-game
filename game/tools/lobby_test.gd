extends SceneTree
## Hero-select lobby: host here, a guest in a second process (`--join --pick=3`, it locks in on its own).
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


func _run() -> void:
	var net = root.get_node("Net")
	var mode := "campaign"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--mode="):
			mode = a.get_slice("=", 1)
	change_scene_to_file("res://scenes/main.tscn")
	await _wait(0.5)
	main = current_scene
	print("[lobby] mode ", mode)
	check(main.state == main.State.MENU and main._main_menu.visible, "starts on the main menu")
	main._main_menu.create_requested.emit(mode, "Tama")
	await _wait(0.3)
	check(main.state == main.State.LOBBY, "Create lobby opens the hero-select lobby")
	check(main.hero_select.is_open() and not main._main_menu.visible, "lobby UI shown, menu hidden")
	check(main.players.get_child_count() == 0, "no player nodes in the lobby")
	check(main.lobby_mode == mode, "lobby mode is " + mode)
	check(main.lobby.size() == 1 and main.lobby[1].cls == -1, "host listed with no hero")
	# Lock in needs a pick.
	main.request_lock_in.rpc_id(1, true)
	await _wait(0.2)
	check(not main.lobby[1].ready, "cannot lock in without a hero")
	main.hero_select.pick_requested.emit(1)
	await _wait(0.2)
	check(main.lobby[1].cls == 1, "host picked Barbarian")
	check(main.hero_select._hero_name.text == "Barbarian", "your-hero panel shows the pick")
	check(main.hero_select._slots[0].has("node"), "a model stands on the front pedestal")
	# Guest joins and locks in on its own.
	var port: int = net.PORT
	var args := ["--headless", "--path", ProjectSettings.globalize_path("res://"), "res://scenes/main.tscn",
		"--", "--join=127.0.0.1", "--pick=3", "--port=%d" % port]
	guest_pid = OS.create_process(OS.get_executable_path(), args)
	var joined := await _until(func() -> bool: return main.lobby.size() == 2, 10.0)
	check(joined, "guest joined the lobby")
	var gid := -1
	for id in main.lobby:
		if id != 1:
			gid = id
	var g_ready := await _until(func() -> bool: return gid >= 0 and main.lobby[gid].ready, 6.0)
	check(g_ready and main.lobby[gid].cls == 3, "guest picked Rogue and locked in")
	check(main.lobby_names.get(gid, "") == "Guest", "lobby_names follows the roster")
	check(main._countdown == 0, "no countdown while the host is still choosing")
	check(main.hero_select._phase_title.text == "Choose your hero", "phase: choose your hero")
	check(main.hero_select._party_count.text == "1 of 2 ready", "party panel: 1 of 2 ready")
	# Picking while locked in is refused.
	main.hero_select.ready_requested.emit(true)
	await _wait(0.3)
	check(main.lobby[1].ready, "host locked in")
	check(main._countdown > 0, "countdown started when everyone is ready")
	check(main.hero_select._phase_title.text.begins_with("Setting out in"), "phase: setting out in N")
	main.request_hero.rpc_id(1, 4)
	await _wait(0.2)
	check(main.lobby[1].cls == 1, "cannot change hero while locked in")
	# Unready cancels.
	main.hero_select.ready_requested.emit(false)
	await _wait(0.2)
	check(main._countdown == 0 and not main.lobby[1].ready, "stepping out cancels the countdown")
	await _wait(1.5)
	check(main.state == main.State.LOBBY, "still in the lobby after the cancelled countdown")
	main.request_hero.rpc_id(1, 2)
	main.request_lock_in.rpc_id(1, true)
	# Countdown -> loading -> run.
	var loading := await _until(func() -> bool: return main.hero_select.loading.visible, 5.0)
	check(loading, "loading screen after the countdown")
	if mode == "spy":
		check(main.spy_peer in [1, gid], "exactly one spy dealt among the party")
		check(main.my_role == ("spy" if main.spy_peer == 1 else "hero"), "host told only its own role")
		check(main.hero_select._load_title.text in ["The Demon King's Spy", "Hero of the Party"], "role card shown")
	else:
		check(main.my_role == "", "no roles outside spy mode")
		check(main.hero_select._load_title.text == ("To the training hall" if mode == "practice" else "Setting out"), "mode loading card shown")
	var want: int = main.State.PRACTICE if mode == "practice" else main.State.MAP
	var started := await _until(func() -> bool: return main.state == want, 8.0)
	check(started, "the run started (state %d)" % main.state)
	check(not main.hero_select.is_open() and not main.hero_select.loading.visible, "lobby and loading hidden in the run")
	var got := await _until(func() -> bool: return main.players.get_child_count() == 2, 4.0)
	check(got, "both players spawned")
	var hp = main.players.get_node_or_null("1")
	var gp = main.players.get_node_or_null(str(gid))
	var gchar := await _until(func() -> bool: return gp != null and gp.character == 3, 4.0)
	check(hp != null and hp.character == 2, "host plays the picked Mage")
	check(gchar, "guest plays the picked Rogue (replicated)")
	if mode != "practice":
		# Into a level to make sure the challenge-room systems still run after the new lobby.
		var map: Dictionary = main._map_ui.map
		var first: int = main.WORLD_MAP.reachable(map, 0, [0])[0]
		main._start_level(first)
		await _wait(1.0)
		check(main.state == main.State.LEVEL, "travelled into a level")
		check(main.rooms.has_method("host_tick") and main.arena.rooms_with_role("challenge") is Array, "level systems present")
	# Back to the lobby: ready reset, picks kept, no players.
	main._back_to_lobby()
	await _wait(0.5)
	check(main.state == main.State.LOBBY and main.hero_select.is_open(), "back in the hero-select lobby")
	check(main.players.get_child_count() == 0, "players removed in the lobby")
	check(not main.lobby[1].ready and main.lobby[1].cls == 2, "host ready reset, pick kept")
	check(main.lobby.has(gid) and main.lobby[gid].cls == 3 and not main.lobby[gid].ready, "guest ready reset, pick kept")
	# Guest leaves.
	OS.kill(guest_pid)
	guest_pid = -1
	var gone := await _until(func() -> bool: return main.lobby.size() == 1, 40.0)  # ENet notices a killed peer after its timeout
	check(gone, "a guest who quits leaves the roster")
	print("[lobby] %s mode: %d failures" % [mode, fails])
	quit(1 if fails > 0 else 0)
