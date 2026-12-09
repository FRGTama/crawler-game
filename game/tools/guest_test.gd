extends SceneTree
## Joins a host on 127.0.0.1 as the given class and uses the attack + ability on the nearest enemy.
## godot --headless -s res://tools/guest_test.gd -- --class=N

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
	print("[guest] state=%d players=%d enemies=%d me=%s" % [main.state, main.players.get_child_count(), main.enemies.get_child_count(), me != null])
	if me == null:
		quit()
		return
	var seen_proj := 0
	var dealt := 0
	for round in 4:
		var target = null
		for e in main.enemies.get_children():
			if not e.is_dying():
				target = e
				break
		if target == null:
			await _wait(1.0)
			continue
		me.global_position = target.global_position + Vector3(0, 0, -2.0)
		me.aim_override = target.global_position
		await _wait(0.1)
		var h0: int = target.hp
		me._attack()
		if c == 2:
			Input.action_press("ability")
			await _wait(1.15)
			print("[guest] charge fx=%d" % me.fx_state)
			Input.action_release("ability")
		else:
			await _wait(0.3)
			me._use_ability()
		for i in 10:
			seen_proj = maxi(seen_proj, main._projectiles.get_child_count())
			await _wait(0.1)
		dealt += h0 - target.hp
		print("[guest] round %d: target hp %d -> %d, my hp %d, mana %.0f" % [round, h0, target.hp, me.hp, me.mana])
		await _wait(1.5)
	print("[guest] class %d done: max projectiles seen %d, total dealt %d" % [c, seen_proj, dealt])
	quit()
