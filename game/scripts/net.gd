extends Node
## Prototype networking: ENet host/join by IP (docs/06-tech-plan.md).
## The host is also a player. Later this gets replaced by room codes or Steam lobbies.

signal status_changed(text: String)
signal session_started

const DEFAULT_PORT := 7777
var PORT := DEFAULT_PORT  # tests can pick another with `-- --port=N` so several can run at once
const MAX_CLIENTS := 4  # host + 4 friends = 5 players

var local_name := "Player"
var local_character := 0  # class index picked in the main menu (player.gd CLASSES)
var _quitting := false


func _ready() -> void:
	# Handle the native window's X and the menu's Quit through the same teardown.
	get_tree().auto_accept_quit = false
	get_tree().root.close_requested.connect(request_quit)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--port="):
			PORT = int(a.get_slice("=", 1))
	multiplayer.connected_to_server.connect(_on_connected)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)


func request_quit() -> void:
	if _quitting:
		return
	_quitting = true
	_finish_quit.call_deferred()


func _finish_quit() -> void:
	var tree := get_tree()
	tree.paused = true
	tree.multiplayer_poll = false
	tree.root.disable_3d = true

	# Stop ENet before removing its synchronizers and spawners with the rest of the game scene.
	var peer := multiplayer.multiplayer_peer
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	if peer is ENetMultiplayerPeer:
		peer.close()

	# Drain the scene's queued frees while the window and rendering server are still alive.
	if is_instance_valid(tree.current_scene):
		tree.current_scene.queue_free()
	await tree.process_frame
	await tree.process_frame
	tree.quit()


func host_game(player_name: String) -> Error:
	local_name = player_name
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(PORT, MAX_CLIENTS)
	if err != OK:
		status_changed.emit("Could not host on port %d (error %d)" % [PORT, err])
		return err
	multiplayer.multiplayer_peer = peer
	status_changed.emit("Hosting on port %d" % PORT)
	session_started.emit()
	return OK


func join_game(address: String, player_name: String) -> Error:
	local_name = player_name
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(address, PORT)
	if err != OK:
		status_changed.emit("Could not start connection (error %d)" % err)
		return err
	multiplayer.multiplayer_peer = peer
	status_changed.emit("Connecting to %s:%d ..." % [address, PORT])
	return OK


func _on_connected() -> void:
	status_changed.emit("Connected")
	session_started.emit()


func _on_connection_failed() -> void:
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	Progress.reset()
	status_changed.emit("Connection failed")


func _on_server_disconnected() -> void:
	if _quitting:
		return
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	Progress.reset()
	status_changed.emit("The host left the game")
	get_tree().reload_current_scene()
