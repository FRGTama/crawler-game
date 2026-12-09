extends SceneTree
## Renders screenshots of each class's ability. godot -s res://tools/shots.gd -- --class=N --out=DIR

var main
var me
var out := "/tmp/shots"


func _initialize() -> void:
	_run.call_deferred()


func _wait(t: float) -> void:
	await create_timer(t).timeout


func _shot(name: String) -> void:
	await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("%s/%s.png" % [out, name])
	print("[shot] %s trail=%d pos=%s rot=%.2f fx=%d proj=%d" % [name, me._trail_pts.size() if me else -1, me.global_position if me else Vector3.ZERO, me.rotation.y if me else 0.0, me.fx_state if me else 0, main._projectiles.get_child_count()])


func _run() -> void:
	var c := 0
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--class="):
			c = int(a.get_slice("=", 1))
		if a.begins_with("--out="):
			out = a.get_slice("=", 1)
	var net = root.get_node("Net")
	net.local_character = c
	change_scene_to_file("res://scenes/main.tscn")
	await _wait(0.5)
	main = current_scene
	if c == 9:
		main._pick_character(4)
		await _wait(0.6)
		await _shot("menu_archer")
		quit()
		return
	net.host_game("Host")
	await _wait(0.3)
	main._start_practice()
	await _wait(1.8)
	me = main.players.get_node("1")
	me.global_position = Vector3(0, 0, -3)
	me.rotation.y = 0.0
	var es: Array = main.enemies.get_children()
	for i in es.size():
		es[i].global_position = Vector3(-1.2 + 1.4 * (i % 3), 0, 0.2 + 1.5 * (i / 3))
		es[i]._lock_t = 30.0
		es[i].max_hp = 5000
		es[i].hp = 5000
	me.aim_override = Vector3(0, 0, 6)
	await _wait(0.6)
	Engine.time_scale = 0.08  # software rendering is slow: slow the game down so trails get enough frames
	Engine.physics_ticks_per_second = 60
	match c:
		0:
			Input.action_press("ability")
			await _wait(0.05)
			me.receive_damage.rpc_id(1, 10, es[0].global_position, String(es[0].name))
			await _wait(0.06)
			await _shot("knight_parry_flash")
			await _wait(0.7)
			await _shot("knight_stunned")
			Input.action_release("ability")
		1:
			me._attack()
			await _wait(0.45)
			await _shot("barb_1_sweep")
			await _wait(0.4)
			me._attack()
			await _wait(0.7)
			await _shot("barb_2_chop")
			await _wait(0.4)
			me._attack()
			await _wait(0.85)
			await _shot("barb_3_spin")
			await _wait(1.0)
			me._use_ability()
			await _wait(0.6)
			await _shot("barb_whirlwind")
		2:
			me._attack()
			await _wait(0.2)
			await _shot("mage_missile")
			await _wait(1.0)
			Input.action_press("ability")
			await _wait(0.5)
			await _shot("mage_charging")
			await _wait(0.6)
			await _shot("mage_charged_flash")
			Input.action_release("ability")
			await _wait(0.16)
			await _shot("mage_big_missile")
		3:
			me.global_position = Vector3(0, 0, -4)
			me._use_ability()
			await _wait(0.16)
			await _shot("rogue_dash")
			await _wait(0.5)
			me._attack()
			await _wait(0.17)
			await _shot("rogue_slash")
		4:
			me._use_ability()
			await _wait(0.2)
			await _shot("archer_volley")
			await _wait(1.2)
			me._attack()
			await _wait(0.16)
			await _shot("archer_arrow")
	quit()
