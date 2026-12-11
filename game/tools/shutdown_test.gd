extends SceneTree
## Start with -- --host --mode=spy --level, then close the native game window.
## --simulate-close emits the same Godot window signal for a headless test.

func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	root.close_requested.connect(func() -> void: print("[shutdown-test] Window close received"))
	if "--expect-host-close" in args:
		get_multiplayer().server_disconnected.connect(_on_host_closed)
	change_scene_to_file("res://scenes/main.tscn")
	await scene_changed
	var game := current_scene
	game.tree_exited.connect(func() -> void:
		var peer := get_multiplayer().multiplayer_peer
		var clean := paused and root.disable_3d and not peer is ENetMultiplayerPeer
		print("[shutdown-test] Game scene removed, prepared=%s" % clean))
	await process_frame
	await process_frame
	if "--wait-for-guest" in args:
		var deadline := Time.get_ticks_msec() + 10000
		while game.players.get_child_count() < 2 and Time.get_ticks_msec() < deadline:
			await process_frame
		if game.players.get_child_count() < 2:
			push_error("Test guest did not join")
			quit(1)
			return
	if "--downed-close" in args:
		game.debug_tools.execute("skeleton", 1)
		await process_frame
	var peer := get_multiplayer().multiplayer_peer
	print("[shutdown-test] Ready, state=%d, ENet=%s" % [game.state, peer is ENetMultiplayerPeer])
	peer = null
	if "--menu-quit" in args:
		for button in game._main_menu.find_children("*", "Button", true, false):
			if button.text.strip_edges() == "Quit":
				button.pressed.emit()
				return
		push_error("Test could not find the Quit button")
		quit(1)
		return
	if "--simulate-close" in args:
		root.close_requested.emit()
		root.close_requested.emit()


func _on_host_closed() -> void:
	await scene_changed
	print("[shutdown-test] Guest returned to the menu after the host closed")
	root.get_node("Net").request_quit()
