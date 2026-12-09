extends SceneTree
## Joins a host that is in a campaign level (`godot --headless -- --host --level`), checks the level was
## rebuilt identically from the seed, walks into the rooms to wake enemies and hits them from the guest.
## godot --headless -s res://tools/guest_level_test.gd -- --class=N

func _initialize() -> void:
	_run.call_deferred()


func _wait(t: float) -> void:
	await create_timer(t).timeout


func _run() -> void:
	var c := 0
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--class="):
			c = int(a.get_slice("=", 1))
	var net = root.get_node("Net")
	net.local_character = c
	change_scene_to_file("res://scenes/main.tscn")
	await _wait(0.5)
	var main = current_scene
	net.join_game("127.0.0.1", "Guest")
	await _wait(3.0)
	var me = main.players.get_node_or_null(str(main.multiplayer.get_unique_id()))
	print("[guest-level] state=%d (4 = level) site=%d rooms=%d floor tiles=%d players=%d me=%s in room %d" % [
		main.state, main.site_id, main.arena.rooms.size(), main.arena._floor.size(), main.players.get_child_count(),
		me != null, main.arena.room_at(me.global_position) if me else -2])
	if me == null:
		quit()
		return
	var dealt := 0
	var woke := 0
	for room in range(1, main.arena.rooms.size()):
		me.global_position = main.arena.room_center(room)
		await _wait(0.6)
		woke = maxi(woke, main.enemies.get_child_count())
		var target = null
		for e in main.enemies.get_children():
			if not e.is_dying():
				target = e
				break
		if target == null:
			continue
		me.global_position = target.global_position + Vector3(0, 0, -2.0)
		me.aim_override = target.global_position
		await _wait(0.1)
		var h0: int = target.hp
		me._attack()
		await _wait(1.0)
		if is_instance_valid(target):
			dealt += h0 - target.hp
		if dealt > 0:
			break
	print("[guest-level] enemies seen %d, damage dealt from the guest %d, my hp %d" % [woke, dealt, me.hp])
	quit()
