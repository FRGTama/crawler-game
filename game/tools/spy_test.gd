extends SceneTree
## Three-level Spy route, generated layouts, role cameras, late join and a full combat run.
## godot --headless -s res://tools/spy_test.gd -- --port=7861
## Without --headless, --shot=DIR saves the map, both role views, and the final-level map.

const MAP := preload("res://scripts/world_map.gd")
const LEVEL := preload("res://scripts/level_gen.gd")
const BRIDGE := """extends Node
var handler: Callable
@rpc("any_peer", "call_remote", "reliable")
func cmd(key: String, args: Array) -> void:
	handler.call(key, args, multiplayer.get_remote_sender_id())
"""

var main
var bridge: Node
var port := 7861
var replies := {}
var processes: Array[int] = []
var passes := 0
var fails := 0


func _initialize() -> void:
	_run.call_deferred()


func _wait(t: float) -> void:
	await create_timer(t).timeout


func check(ok: bool, label: String) -> void:
	passes += int(ok)
	fails += int(not ok)
	print("[spy] %s %s" % ["PASS" if ok else "FAIL", label])


func _until(condition: Callable, timeout := 8.0) -> bool:
	var elapsed := 0.0
	while elapsed < timeout:
		if condition.call():
			return true
		await _wait(0.05)
		elapsed += 0.05
	return condition.call()


func _run() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--port="):
			port = int(a.get_slice("=", 1))
	var script := GDScript.new()
	script.source_code = BRIDGE
	script.reload()
	bridge = Node.new()
	bridge.set_script(script)
	bridge.name = "SpyTestBridge"
	bridge.set("handler", _command)
	root.add_child(bridge)
	change_scene_to_file("res://scenes/main.tscn")
	await _wait(0.5)
	main = current_scene
	if "--guest" in OS.get_cmdline_user_args():
		root.get_node("Net").join_game("127.0.0.1", "Guest")
		return
	if "--mechanics" in OS.get_cmdline_user_args():
		await _mechanics()
	else:
		_sweep()
		if not "--sweep-only" in OS.get_cmdline_user_args():
			await _host()
	for pid in processes:
		if OS.is_process_running(pid):
			OS.kill(pid)
	print("[spy] %d passed, %d failed" % [passes, fails])
	quit(1 if fails > 0 else 0)


func _sweep() -> void:
	var maps_ok := true
	var larger := true
	var short_final := true
	var stable := true
	var campaign := true
	for seed_value in 200:
		var map := MAP.generate_for_mode(seed_value, "spy")
		maps_ok = maps_ok and map.nodes.size() == 4 and map.edges.size() == 3
		for region in 3:
			var id := region + 1
			var sites: Array = map.nodes.filter(func(n: Dictionary) -> bool: return n.region == region and n.type != MAP.Site.START)
			maps_ok = maps_ok and sites.size() == 1 and MAP.reachable(map, id - 1, range(id)) == [id]
			var kind := MAP.level_kind(map.nodes[id].type)
			var site_seed := MAP.site_seed(seed_value, id)
			var layout := LEVEL.generate(site_seed, kind, region, "spy")
			stable = stable and layout == LEVEL.generate(site_seed, kind, region, "spy")
			if region < 2:
				var normal := LEVEL.generate(site_seed, LEVEL.Kind.LEVEL, region)
				if layout.chunks.size() != 13:
					print("[spy] size mismatch seed=%d region=%d chunks=%d" % [seed_value, region, layout.chunks.size()])
				larger = larger and layout.chunks.size() == 13 and layout.chunks.size() > normal.chunks.size()
			else:
				short_final = short_final and layout.chunks.map(func(c: Dictionary) -> String: return c.role) == ["entry", "reviveshrine", "arena", "finalboss"] and layout.links.size() == 3
		stable = stable and map == MAP.generate_for_mode(seed_value, "spy")
		campaign = campaign and MAP.generate_for_mode(seed_value) == MAP.generate(seed_value)
	check(maps_ok, "200 seeds: exactly one combat site per region, only start -> 1 -> 2 -> 3")
	check(larger, "200 seeds: both opening levels have 13 areas, bigger than normal campaign levels")
	check(short_final, "200 seeds: finale is entry -> altar -> combat -> boss without branches")
	check(stable, "same seed gives the same Spy map and layouts")
	check(campaign, "campaign map dispatch preserves original generated maps")
	var connected := true
	var shrine := true
	for s in 9:
		var region := s % 3
		var layout := LEVEL.generate(s * 199 + 13, LEVEL.Kind.FINAL_BOSS if region == 2 else LEVEL.Kind.LEVEL, region, "spy")
		main.arena.build_level(layout, s * 199 + 13)
		for c in layout.chunks:
			connected = connected and main.arena.path_tiles(0, c.id) >= 0
			if c.role == "reviveshrine":
				shrine = shrine and LEVEL.graph_distances(layout, LEVEL.end_chunk(layout))[c.id] == 2
	check(connected, "nine built Spy levels: every area is reachable on the walk grid")
	check(shrine, "sacrificial altar stays exactly two areas before the exit / boss")


func _command(key: String, args: Array, sender: int) -> void:
	if main.multiplayer.is_server():
		replies[sender] = args[0]
	elif sender == 1 and key == "state":
		var me: Node = main.players.get_node_or_null(str(main.multiplayer.get_unique_id()))
		var progress := root.get_node("Progress")
		bridge.cmd.rpc_id(1, "state", [{"mode": main.lobby_mode, "role": main.my_role, "camera": main.cam.size,
			"fog": main.hero_vision.active,
			"result": main._role_reveal._title.text if main._role_reveal._root.visible else "",
			"world_rendering": not root.disable_3d, "arena_nodes": main.arena.get_child_count(),
			"map_hash": hash(main._map_ui.map), "layout_hash": hash(main.level_layout),
			"debug": main.debug_tools.enabled, "state": main.state,
			"hp": me.hp if me else 0, "armor": me._armor if me else 0.0, "relics": progress.relic_counts() if progress else {},
			"points": main.imposter.points, "blackout": main.imposter.lights_out(), "radius": main.hero_vision._radius,
			"demon": main.imposter.demon_peer, "form": me._demon_form if me else false,
			"vignette": main.hero_vision._demon_warning, "retreat_button": main._vote_btn.visible,
			"retreat_active": main.vote.is_active()}])
	elif sender == 1:
		var me: Node = main.players.get_node_or_null(str(main.multiplayer.get_unique_id()))
		match key:
			"position":
				me.global_position = args[0]
			"down":
				me.hp = 0
				me._die()
			"open":
				main.loot._request_open.rpc_id(1, args[0])
			"close_cards":
				_pick_pending_rewards()
			"action":
				main.imposter.request_action.rpc_id(1, args[0], args[1], args[2])
			"buy":
				await _buy_from_map(args[0], args[1], args[2])
			"retreat_vote":
				main.vote._request_call.rpc_id(1)
			"purify":
				root.get_node("Progress").apply_card({"type": "relic", "id": "purifying_heart"})
				var event := InputEventKey.new()
				event.physical_keycode = KEY_F
				event.pressed = true
				Input.parse_input_event(event)


func _test_chest(room: int) -> int:
	var id: int = main.loot.spawn_chest(main.arena.chest_spot(room), "loot", false, [], 0, room)
	return id


func _tap_key(code: Key) -> void:
	var key := InputEventKey.new()
	key.physical_keycode = code
	key.keycode = code
	key.pressed = true
	root.push_input(key, true)
	key = key.duplicate()
	key.pressed = false
	root.push_input(key, true)
	await process_frame


func _click(at: Vector2, which := MOUSE_BUTTON_LEFT) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = at
	motion.global_position = at
	root.push_input(motion, true)
	await process_frame
	var press := InputEventMouseButton.new()
	press.position = at
	press.global_position = at
	press.button_index = which
	press.button_mask = MOUSE_BUTTON_MASK_LEFT if which == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT
	press.pressed = true
	root.push_input(press, true)
	await process_frame
	var release := press.duplicate() as InputEventMouseButton
	release.button_mask = 0
	release.pressed = false
	root.push_input(release, true)
	await process_frame


func _buy_from_map(action: String, room: int, extra: int) -> bool:
	var options: Control
	if room >= 0:
		var map: Control = main.rooms.minimap
		await _tap_key(KEY_M)
		await _wait(0.08)
		if not map.big:
			return false
		var tiles: Array[Vector2i] = main.arena.room_tiles(room)
		var at: Vector2 = map._map_transform() * (Vector2(tiles[0]) + Vector2(0.5, 0.5))
		if map._room_at_map(at) != room:
			return false
		if DisplayServer.get_name() == "headless":
			map.show_trap_options(room, at)
		else:
			await _click(at + map.get_global_rect().position)
			check(map._hover_room == room, "hover highlights the actual border of the selected room")
		if map._selected_room != room:
			return false
		options = map._trap_options
		if action == "Curse":
			await _shot("unified-trap-map")
	else:
		var hud: Control = main._ability_hud
		if extra == 0:
			await _tap_key(KEY_Q if action == "Lights Out" else KEY_R)
			return await _until(func() -> bool: return main.imposter.action_active(action), 1.0)
		var slot: Control
		for candidate in hud._slots:
			if candidate._action == action:
				slot = candidate
				break
		if slot == null:
			return false
		var at := slot.get_global_rect().get_center()
		if DisplayServer.get_name() == "headless":
			slot.sabotage_requested.emit(action, true, at)
		else:
			await _click(at, MOUSE_BUTTON_RIGHT)
		options = hud._cast_options
		if options == null or not options.visible:
			return false
	await _wait(0.08)
	options._extra.value = extra
	options.refresh()
	var button: Button = options._buttons[action].button
	if button.disabled:
		return false
	if DisplayServer.get_name() == "headless":
		button.pressed.emit()
	else:
		await _click(button.get_global_rect().get_center())
	var accepted := await _until(func() -> bool: return not options.visible, 1.0)
	if room >= 0:
		var map: Control = main.rooms.minimap
		accepted = accepted and map.big and main.imposter.traps.has(room)
		map.close_trap_options()
		await _tap_key(KEY_M)
	return accepted


func _mechanics() -> void:
	root.get_node("Net").host_game("Host")
	main.lobby_mode = "spy"
	main._start_campaign()
	await _wait(0.2)
	var guest := await _join()
	var other := await _join()
	check(guest > 1 and other > 1, "three connected players for mechanics checks")
	if guest <= 1 or other <= 1:
		return
	main._travel(1)
	await _wait(0.45)
	await _tap_key(KEY_V)
	bridge.cmd.rpc_id(guest, "retreat_vote", [])
	var vote_state := await _ask(guest)
	check(not main._vote_btn.visible and not main.vote.is_active() and not vote_state.get("retreat_button", true)
		and not vote_state.get("retreat_active", true) and main.state == main.State.LEVEL,
		"Spy hides the retreat vote for both peers and rejects the shortcut and a guest request")
	var spy: Node3D = main.players.get_node("1")
	var hero: Node3D = main.players.get_node(str(guest))
	var second: Node3D = main.players.get_node(str(other))
	var sys: Node = main.imposter
	var room := 0
	var center: Vector3 = main.arena.room_center(room)
	var entry: Dictionary = main.level_layout.chunks[room]
	check(main.rooms.difficulty.has(room) and main.loot._chests.values().any(func(c: Dictionary) -> bool:
		return c.room == room and c.difficulty == main.rooms.budget_for(entry)), "clear generates a chest with the area's snapshot budget")
	check(main.rooms.area_budget(24, 1, 3, 8) > main.rooms.area_budget(24, 1, 3, 1)
		and main.rooms.area_budget(24, 1, 3, 1) > main.rooms.area_budget(24, 1, 1, 1), "area budget grows with both entry level and party size")
	check(main._ability_hud._slots.size() == 2 and main.imposter.prompt(spy).is_empty(), "a hero has two ability slots without Dodge or Consume")
	main.debug_tools.execute("role_spy", 1)
	await _wait(0.1)
	check(main._ability_hud._slots.size() == 4 and main._ability_hud._slots[2]._action == "Lights Out"
		and main._ability_hud._slots[3]._action == "Demon Berserk", "Imposter has two additional active skill slots")
	await _shot("imposter-skill-bar")
	await _tap_key(KEY_M)
	check(main.rooms.minimap.big and main.ui_open, "M opens the shared dungeon and trap map")
	await _tap_key(KEY_ESCAPE)
	check(not main.rooms.minimap.big and not main.ui_open, "Esc closes the shared map and releases gameplay input")
	await _wait(0.1)
	for spec in [[0, 0, 1], [1, 1, 2]]:
		var e: Node3D = main.spawn_enemy(spec[0], spy.global_position + Vector3(0.55, 0, 0),
			func(n: Node3D) -> void: n.elite = spec[1])
		var previous: int = sys.points
		e.apply_damage(9999, 1)
		await _wait(1.65)
		check(is_instance_valid(e) and e.hp == 0 and not e.consumed, "dead mob persists as an intact corpse")
		check("[E]  Consume corpse" == main._prompt.text, "the Imposter is prompted to consume a nearby corpse")
		await _tap_key(KEY_E)
		await _wait(0.05)
		check(e.consumed and sys.points == previous + spec[2], "Consume awards %d EP and consumes remains once" % spec[2])
	sys.request_consume.rpc_id(1)
	check(sys.points == 3 and sys.prompt(spy).is_empty(), "spent corpses show no Consume prompt and award no more points")
	bridge.cmd.rpc_id(guest, "action", ["Lights Out", -1, 0])
	await _wait(0.1)
	check(sys.points == 3 and not sys.lights_out(), "Hero cannot spend the Imposter's points")
	var packet := await _ask(guest)
	var health: int = packet.hp
	main.combat_hit(hero, 100, 1)
	await _wait(0.25)
	packet = await _ask(guest)
	check(packet.hp == health - 10, "100 damage hits another player for 10 (%d -> %d, armor %s)" % [health, packet.hp, packet.armor])
	bridge.cmd.rpc_id(guest, "position", [spy.global_position + Vector3(0.8, 0, 0)])
	await _wait(0.2)
	main.debug_tools.execute("down", guest)
	await _wait(0.2)
	await _tap_key(KEY_E)
	await _wait(0.25)
	check(hero.is_skeleton() and sys.points == 5, "consuming a fallen player gives 2 EP and replicates their skeleton")
	main.debug_tools.execute("heal", guest)
	await _wait(0.2)
	main.debug_tools.execute("evil_points", 1)
	main.debug_tools.execute("evil_points", 1)
	main.debug_tools.execute("evil_points", 1)
	var cost_before: int = sys.points
	check(await _buy_from_map("Lights Out", -1, 1), "the Lights Out slot lets you buy an extended duration")
	await _wait(0.2)
	packet = await _ask(guest)
	check(sys.points == cost_before - 4 and sys.blackout_time > 13.0 and main.arena.room_light_energy(room) == 0.0,
		"Lights Out spends 3 + 1 EP, lasts 15 seconds and extinguishes room lights")
	check(packet.get("blackout") and is_equal_approx(packet.get("radius", 0.0), 2.5) and not spy.get_node("Lantern").visible,
		"Lights Out synchronizes the hero's 2.5 m vision and extinguishes carried lanterns")
	packet = await _ask(other)
	health = packet.hp
	main.combat_hit(second, 100, 1)
	await _wait(0.25)
	packet = await _ask(other)
	check(packet.hp == health - 15, "Lights Out gives the Imposter 50%% more PvP damage (%d -> %d)" % [health, packet.hp])
	sys.blackout_time = 0.01
	await _wait(0.2)
	check(not sys.lights_out() and main.arena.room_light_energy(room) > 0.0 and spy.get_node("Lantern").visible, "Lights Out expiry restores fixtures and lanterns")
	var probe: Node3D = main.spawn_enemy(main.ENEMY_SCRIPT.CHAMPION, spy.global_position + Vector3(0, 0, -0.45))
	probe.set_physics_process(false)
	var spy_health: int = spy.hp
	var human_speed: float = spy.run_speed()
	check(probe._nearest_player() == spy, "an enemy targets the Imposter in human form")
	probe._attack()
	cost_before = sys.points
	check(await _buy_from_map("Demon Berserk", -1, 1), "the Demon Berserk slot lets you buy an extended duration")
	await _wait(0.2)
	check(sys.is_berserk(1) and spy._demon_form and sys.points == cost_before - 11 and sys.demon_time > 38.0, "Berserk transforms the Imposter for 40 seconds at 11 EP")
	check(is_equal_approx(spy.run_speed(), human_speed * 1.2), "Demon running speed is 20 percent higher")
	var replacement: Node3D = probe._nearest_player()
	check(replacement == hero or replacement == second, "enemies switch to heroes while the Imposter is a demon")
	await _wait(0.24)
	check(spy.hp == spy_health, "a swing already in flight skips the transformed Imposter")
	var nearby := await _ask(guest)
	check(nearby.get("vignette", 0.0) > 0.2 and not main.hero_vision._vignette.visible,
		"a nearby hero sees the red vignette and the demon does not")
	var skull := spy.find_child("DemonSkull", true, false) as BoneAttachment3D
	check(skull != null and skull.bone_name == &"head" and skull.get_child_count() > 10, "demon skull is attached to the animated head rig")
	var claws := spy.find_child("RightClaws", true, false) as BoneAttachment3D
	var axe := spy.find_child("2H_Axe", true, false) as MeshInstance3D
	check(claws != null and claws.bone_name == &"hand.r" and axe != null and not axe.visible and spy._weapon == null,
		"demon uses rigged claws with the axe hidden")
	packet = await _ask(other)
	health = packet.hp
	main.combat_hit(second, 40, 1)
	await _wait(0.25)
	packet = await _ask(other)
	check(packet.hp == health - 40, "Berserk applies full PvP damage (%d -> %d)" % [health, packet.hp])
	bridge.cmd.rpc_id(other, "position", [spy.global_position + Vector3(0.8, 0, 0)])
	await _wait(0.18)
	var far_spot := _tail_test_spot(spy, room)
	check(far_spot.is_finite(), "test finds an unobstructed target beyond the old five-metre range")
	var distant: Node3D
	if far_spot.is_finite():
		distant = main.spawn_enemy(2, far_spot)
		distant.set_physics_process(false)
	var near_hp: int = probe.hp
	var distant_hp: int = distant.hp if distant else 0
	var claw_direction := (probe.global_position - spy.global_position).normalized()
	sys.request_demon_strike.rpc_id(1, false, claw_direction)
	await _wait(0.21)
	check(probe.hp == near_hp - 38 and (not distant or distant.hp == distant_hp), "Claw Sweep strikes a nearby target within its shorter range")
	health = second.hp
	spy._use_ability()
	await _wait(0.38)
	check(second.hp == maxi(0, health - 50), "Tail Whip damages a nearby hero")
	check(distant != null and distant.hp == distant_hp - 50, "Tail Whip reaches a target beyond five metres")
	if distant:
		distant.queue_free()
	sys.demon_time = 0.01
	await _wait(0.2)
	check(not spy._demon_form, "Berserk expiry restores the original form")
	await _wait(0.2)
	check(is_zero_approx((await _ask(guest)).get("vignette", 1.0)) and is_equal_approx(spy.run_speed(), human_speed),
		"Berserk expiry clears the warning and restores normal running speed")
	check(not probe.is_dying() and probe._nearest_player() == spy, "enemies can target the Imposter again after Berserk expires")
	probe.queue_free()
	main.debug_tools.execute("heal", guest)
	main.debug_tools.execute("heal", other)
	await _wait(0.2)
	var chest := _test_chest(room)
	check(await _buy_from_map("Curse", room, 1), "map room and Curse button arm its chest")
	bridge.cmd.rpc_id(guest, "position", [main.loot._chests[chest].pos])
	var guest_in_range := await _until(func() -> bool: return main.loot._refuse_reason(chest, guest).is_empty(), 1.5)
	check(guest_in_range, "hero is eligible to open the cursed chest (%s)" % main.loot._refuse_reason(chest, guest))
	bridge.cmd.rpc_id(guest, "open", [chest])
	await _wait(0.35)
	packet = await _ask(guest)
	var curse_count := 0
	for id in sys.CURSES:
		curse_count += int(packet.get("relics", {}).get(id, 0))
	check(curse_count == 2 and not sys.traps.has(room), "opening trapped chest consumes the trap and adds two cursed relics")
	bridge.cmd.rpc_id(guest, "close_cards", [])
	await _wait(0.1)
	bridge.cmd.rpc_id(guest, "purify", [])
	await _wait(0.2)
	packet = await _ask(guest)
	check(sys.CURSES.all(func(id: String) -> bool: return not packet.get("relics", {}).has(id))
		and not packet.get("relics", {}).has("purifying_heart"), "Purifying Heart removes every curse and is consumed")
	chest = _test_chest(room)
	bridge.cmd.rpc_id(other, "position", [main.loot._chests[chest].pos + Vector3(0.8, 0, 0)])
	await _wait(0.2)
	check(await _buy_from_map("Random TP", room, 1), "map room and Random TP button arm its chest")
	bridge.cmd.rpc_id(guest, "open", [chest])
	await _wait(0.45)
	var distances := LEVEL.graph_distances(main.level_layout, room)
	for target in [hero, second]:
		var at: int = main.arena.room_at(target.global_position)
		check(distances.get(at, -1) >= 2 and main.level_layout.chunks[at].role not in LEVEL.BOSS_ROLES,
			"Random TP moves %s at least two rooms away, outside boss rooms" % target.name)
	bridge.cmd.rpc_id(guest, "close_cards", [])
	chest = _test_chest(room)
	bridge.cmd.rpc_id(guest, "position", [main.loot._chests[chest].pos])
	await _wait(0.3)
	check(await _buy_from_map("Isolation", room, 1), "map room and Isolation button arm its chest")
	bridge.cmd.rpc_id(guest, "open", [chest])
	await _wait(0.35)
	check(main.challenge.is_sealed(room) and sys._isolations.get(room, 0.0) > 14.0
		and main.enemies.get_children().any(func(e: Node) -> bool: return e.leash_room == room and not e.is_dying()),
		"Isolation seals the room, spawns reinforcements and extends the lock to 15 seconds")
	if sys._isolations.has(room):
		sys._isolations[room] = 0.01
	await _wait(0.2)
	check(not main.challenge.is_sealed(room), "Isolation timeout reopens the gates")
	_pick_pending_rewards()
	await process_frame
	spy.global_position = main.arena.free_point_near(center + Vector3(3.5, 0, 0), 10, 0.9)
	await _wait(0.12)
	var debug_chest: int = main.loot._next_id
	main.debug_tools.execute("chest", 1)
	var debug_room: int = main.loot._chests[debug_chest].room
	check(debug_room >= 0, "debug chest inherits the area containing it")
	check(await _buy_from_map("Curse", debug_room, 0), "the debug room chest accepts an armed trap")
	await _until(func() -> bool: return main._prompt.visible and main._interact_owner == main.loot, 1.0)
	await _tap_key(KEY_E)
	var progress := root.get_node("Progress")
	check(progress.has_curses() and not sys.traps.has(debug_room) and main.loot._chests[debug_chest].opened,
		"E opens the nearby debug chest and lets the Imposter trigger their own trap")
	_pick_pending_rewards()
	main.debug_tools.execute("role_spy", guest)
	await _wait(0.2)
	packet = await _ask(guest)
	check(packet.get("role") == "spy" and packet.get("points") == sys.points, "remote Imposter receives the private Evil Points balance")
	bridge.cmd.rpc_id(guest, "close_cards", [])
	await _wait(0.12)
	bridge.cmd.rpc_id(guest, "buy", ["Lights Out", -1, 0])
	await _until(func() -> bool: return sys.lights_out(), 2.0)
	await process_frame
	check(sys.lights_out() and main.hero_vision.active, "remote Imposter can trigger host-validated Lights Out")
	var mask: ShaderMaterial = main.hero_vision.material
	check(mask.get_shader_parameter("blackout") == true, "hero mask switches to fully black shading only during Lights Out")
	if DisplayServer.get_name() != "headless" and "--check-blackout-render" in OS.get_cmdline_user_args():
		await _check_blackout_pixels(mask)
		await _shot("spy-lights-out")
	await _check_character_menu()
	var last_hero: Node3D = main.players.get_node("1")
	bridge.cmd.rpc_id(other, "down", [])
	var other_down := await _until(func() -> bool: return second.down_state != 0, 2.0)
	check(other_down and main.state == main.State.LEVEL and last_hero.down_state == 0, "another standing Hero keeps the match going")
	progress.apply_card({"type": "relic", "id": "phoenix_feather"})
	last_hero.hp = 0
	last_hero._die()
	check(last_hero.is_downed() and main.players.get_node(str(guest)).down_state == 0, "last Hero falls while the Imposter is still standing")
	var revived := await _until(func() -> bool: return last_hero.down_state == 0, 3.5)
	check(revived and not progress.has_revive_relic() and main.state == main.State.LEVEL,
		"the last Hero's feather can save them even while the Imposter is standing")
	last_hero.hp = 0
	last_hero._die()
	await _wait(main.revive.WIPE_DELAY + 0.2)
	check(main.state == main.State.LEVEL and main._spy_winner.is_empty(), "debug mode keeps the level running after every Hero falls")
	main.debug_tools.enabled = false
	await _expect_result(guest, "spy", "Defeat", "Victory")


func _check_character_menu() -> void:
	var progress := root.get_node("Progress")
	for relic in ["whetstone", "whetstone", "rusty_buckler", "vampire_fang"]:
		progress.apply_card({"type": "relic", "id": relic})
	await _tap_key(KEY_TAB)
	await _wait(0.12)
	var menu: CanvasLayer = main._character_menu
	check(menu != null and menu.is_open() and main.ui_blockers.has("character_menu"), "Tab opens the local character menu")
	if menu == null:
		return
	check(menu._preview.follow_cursor and menu._preview._pivot.get_child_count() == 1 and menu._name.text == main.players.get_node("1").display_name,
		"character menu displays the player's cursor-tracking model")
	check(menu._relic_count.text == str(progress.relics.size()) and menu._values.armor.text == str(roundi(progress.stats().get("armor", 0.0)))
		and menu._relic_list.get_child_count() == progress.relic_counts().size(), "the menu lists local relic stacks, curses and current stats")
	await _shot("character-menu")
	await _tap_key(KEY_TAB)
	check(not menu.is_open() and not main.ui_blockers.has("character_menu"), "Tab closes the character menu and releases its input blocker")


func _tail_test_spot(spy: Node3D, room: int) -> Vector3:
	var eye := spy.global_position + Vector3.UP
	var space := spy.get_world_3d().direct_space_state
	for spot: Vector3 in main.arena.room_spawn_points(room, [], 0.0):
		var distance := spy.global_position.distance_to(spot)
		if distance > 5.15 and distance < 6.35:
			var ray := PhysicsRayQueryParameters3D.create(eye, spot + Vector3.UP, main.arena.VISION_BLOCKER_LAYER)
			if space.intersect_ray(ray).is_empty():
				return spot
	return Vector3.INF


func _check_blackout_pixels(live_mask: ShaderMaterial) -> void:
	var sample := SubViewport.new()
	sample.disable_3d = true
	sample.size = Vector2i(128, 128)
	sample.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(sample)
	var white := ColorRect.new()
	white.size = Vector2(128, 128)
	white.color = Color.WHITE
	sample.add_child(white)
	var overlay := ColorRect.new()
	overlay.size = white.size
	var mask := live_mask.duplicate() as ShaderMaterial
	var horizon := Image.create(1, 1, false, Image.FORMAT_RF)
	horizon.set_pixel(0, 0, Color(-1.0, 0.0, 0.0))
	mask.set_shader_parameter("horizon", ImageTexture.create_from_image(horizon))
	mask.set_shader_parameter("viewport_size", white.size)
	mask.set_shader_parameter("origin", white.size * 0.5)
	mask.set_shader_parameter("world_x", Vector2(16, 0))
	mask.set_shader_parameter("world_z", Vector2(0, 16))
	overlay.material = mask
	sample.add_child(overlay)
	await process_frame
	await RenderingServer.frame_post_draw
	var pixels := sample.get_texture().get_image()
	var near := pixels.get_pixel(90, 64)
	var edge := pixels.get_pixel(101, 64)
	var outside := pixels.get_pixel(111, 64)
	check(near.is_equal_approx(Color.WHITE), "interior of the Lights Out circle stays clear")
	check(edge.r > 0.05 and edge.r < 0.95, "the edge of the Lights Out circle has a short gradient")
	check(outside.is_equal_approx(Color.BLACK), "outside the Lights Out circle renders pure opaque black")
	sample.queue_free()


func _ask(peer: int) -> Dictionary:
	replies.erase(peer)
	bridge.cmd.rpc_id(peer, "state", [])
	await _until(func() -> bool: return replies.has(peer))
	return replies.get(peer, {})


func _join(disable_debug := false) -> int:
	var before: Array = main.players.get_children().map(func(p) -> int: return p.name.to_int())
	var args := ["--headless", "--path", ProjectSettings.globalize_path("res://"),
		"--log-file", OS.get_environment("TEMP").path_join("crawler-spy-guest-%d-%d.log" % [port, processes.size()]),
		"-s", "res://tools/spy_test.gd", "--", "--guest", "--port=%d" % port]
	if disable_debug:
		args.append("--no-debug-tools")
	processes.append(OS.create_process(OS.get_executable_path(), args))
	await _until(func() -> bool: return main.players.get_child_count() > before.size())
	await _wait(0.3)
	for p in main.players.get_children():
		if p.name.to_int() not in before:
			return p.name.to_int()
	return -1


func _shot(name: String) -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--shot="):
			await _wait(0.2)
			await RenderingServer.frame_post_draw
			root.get_texture().get_image().save_png(a.trim_prefix("--shot=").path_join(name + ".png"))


func _host() -> void:
	root.get_node("Net").host_game("Host")
	main.lobby_mode = "spy"
	main._start_campaign()
	await _wait(0.3)
	check(main._map_ui.map.nodes.size() == 4 and main._map_ui.game_mode == "spy", "Spy run starts on the three-level map")
	check(main._map_ui.site_description(1).contains("13 areas") and main._map_ui.site_description(3).contains("4 areas"), "map previews match the mode-specific level sizes")
	check(main.cam.size == 24.0, "map backdrop keeps normal camera framing")
	await _shot("spy-map")
	var guest := await _join()
	check(guest > 1, "guest joins on the map")
	if guest < 0:
		return
	var packet := await _ask(guest)
	check(packet.get("mode") == "spy" and packet.get("map_hash") == hash(main._map_ui.map), "late map join builds the Spy route before lobby sync")
	main._travel(1)
	await _wait(0.3)
	packet = await _ask(guest)
	check(main.level_layout.chunks.size() == 13 and packet.get("layout_hash") == hash(main.level_layout), "host and guest build the same larger first level")
	check(main.cam.size == 16.0 and packet.get("camera") == 16.0, "both heroes have the tighter camera")
	check(main.hero_vision.active and packet.get("fog", false), "both heroes have their own local fog mask")
	check(main.hero_vision.layer < main.ui_layer.layer and main.hero_vision.mask.mouse_filter == Control.MOUSE_FILTER_IGNORE, "fog stays below HUD and does not consume input")
	main.cam._snap(main.players.get_node("1").global_position)
	await _shot("spy-hero-view")
	main.debug_tools.execute("role_spy", 1)
	await _wait(0.1)
	packet = await _ask(guest)
	check(main.cam.size == 24.0 and packet.get("camera") == 16.0, "host Imposter keeps normal view while guest Hero stays zoomed in")
	check(not main.hero_vision.active and packet.get("fog", false), "Imposter has no fog while Hero still does")
	await _shot("spy-imposter-view")
	main.debug_tools.execute("role_spy", guest)
	await _wait(0.1)
	packet = await _ask(guest)
	check(main.cam.size == 16.0 and packet.get("camera") == 24.0, "Debug role reassignment updates both local cameras")
	check(main.hero_vision.active and not packet.get("fog", true), "role reassignment also swaps fog ownership")
	await _fog_checks(guest)
	var late := await _join(true)
	check(late > 1, "second guest joins the active level with debug tools disabled")
	if late > 1:
		packet = await _ask(late)
		check(packet.get("mode") == "spy" and packet.get("role") == "hero" and packet.get("camera") == 16.0 and not packet.get("debug", true), "late Hero receives correct mode, private role and camera without debug tools")
		check(packet.get("layout_hash") == hash(main.level_layout), "late level join reconstructs the same enlarged layout")
		check(packet.get("fog", false), "late Hero has fog even with debug tools disabled")
	for id in [1, 2, 3]:
		if id > 1:
			main._travel(id)
			await _wait(0.2)
		check(main.state == main.State.LEVEL and main.site_id == id, "route enters level %d in order" % id)
		if id == 3:
			await _altar_sight_check()
			main.rooms.minimap.toggle_big()
			await _shot("spy-finale-layout")
			main.rooms.minimap.toggle_big()
			await _defeat_final_boss(guest)
			break
		await _clear_level()
		check(main.exit_open, "level %d opens exit after real room / challenge / boss enemies die" % id)
		await _use_portal(id, guest)
		await _wait(0.2)
	check(main.state == main.State.LOBBY and main.run_visited == [0, 1, 2, 3], "exactly three completed levels finish the Spy run")
	check(main.cam.size == 24.0, "return to lobby restores normal framing")
	check(not main.hero_vision.active, "leaving Spy levels removes hero fog")
	main.lobby_mode = "campaign"
	main._start_campaign()
	var first_id: int = MAP.reachable(main._map_ui.map, 0, [0])[0]
	var first_site: Dictionary = main._map_ui.map.nodes[first_id]
	var normal_layout := LEVEL.generate(MAP.site_seed(main.run_seed, first_id), MAP.level_kind(first_site.type), first_site.region)
	main._travel(first_id)
	await _wait(0.2)
	check(main.level_layout == normal_layout and main.cam.size == 24.0, "regular Campaign keeps normal layouts and camera")
	check(not main.hero_vision.active, "regular Campaign has no Spy visibility mask")
	var seed_value: int = main.run_seed
	main._map_ui.show_run(seed_value, [0], 0, true, 1, "spy")
	check(main._map_ui.map.nodes.size() == 4, "map cache refreshes on mode change with the same seed")
	main._map_ui.show_run(seed_value, [0], 0, true, 1, "campaign")
	check(main._map_ui.map.nodes.size() > 4, "switching back restores full Campaign map for the same seed")
	main._retreat()
	check(root.disable_3d, "retreat returns to the 2D map")
	main._leave()
	await process_frame
	await process_frame
	check(current_scene != null and not root.disable_3d, "reloading Main from the map restores 3D rendering")


func _clear_level() -> void:
	var player = main.players.get_node("1")
	player._invuln_t = 10000.0
	for c in main.level_layout.chunks:
		player.global_position = main.arena.room_center(c.id)
		await _wait(0.05)
		var elapsed := 0.0
		while not main.rooms.is_cleared(c.id) and elapsed < 8.0:
			for e in main.enemies.get_children():
				if not e.is_dying():
					e.apply_damage(100000, 1)
			# Skip idle time between waves, but keep all actual waves and completion logic.
			if main.challenge._runs.has(c.id):
				main.challenge._runs[c.id].next_t = 0.0
			await _wait(0.05)
			elapsed += 0.05
		check(main.rooms.is_cleared(c.id), "level %d area %d (%s) clears" % [main.site_id, c.id, c.role])


func _defeat_final_boss(guest: int) -> void:
	var room: int = LEVEL.end_chunk(main.level_layout)
	var hero: Node3D = main.players.get_node("1")
	hero.global_position = main.arena.room_center(room)
	await _wait(0.2)
	var boss: Node3D
	for enemy in main.enemies.get_children():
		if enemy.kind == main.ENEMY_SCRIPT.CHAMPION and main.rooms.tracks_enemy(room, enemy):
			boss = enemy
			break
	check(boss != null and not main.exit_open, "the throne room spawns the live final boss")
	if boss != null:
		main.finish_spy_match("hero")
		check(main.state == main.State.LEVEL and main._spy_winner.is_empty(), "debug mode suppresses a hero victory")
		main.debug_tools.enabled = false
		boss.apply_damage(100000, 1)
		await _expect_result(guest, "hero", "Victory", "Defeat")


func _expect_result(guest: int, winner: String, own_title: String, guest_title: String) -> void:
	var results := await _until(func() -> bool: return main.state == main.State.RESULTS, 5.0)
	check(results and main._spy_winner == winner and main._role_reveal._root.visible
		and main._role_reveal._title.text == own_title, "%s win resolves into the host's %s screen" % [winner, own_title])
	var packet := await _ask(guest)
	check(packet.get("state") == main.State.RESULTS and packet.get("result") == guest_title,
		"the other team sees %s before returning to the lobby" % guest_title)
	await _shot("spy-%s-result" % winner)
	var returned := await _until(func() -> bool: return main.state == main.State.LOBBY and not root.disable_3d, 6.0)
	packet = await _ask(guest)
	check(returned and main.arena.mode == main.arena.Mode.TAVERN and not main._role_reveal._root.visible
		and packet.get("state") == main.State.LOBBY and packet.get("world_rendering", false), "everyone returns to the tavern after the result")


func _use_portal(id: int, guest: int) -> void:
	var player: Node3D = main.players.get_node("1")
	_pick_pending_rewards()
	player.global_position = main.arena.exit_pos()
	await process_frame
	await process_frame
	check(main._prompt.visible and main._prompt.text.contains("Leave the level"), "level %d shows the portal interaction" % id)
	var key := InputEventKey.new()
	key.physical_keycode = KEY_E
	key.pressed = true
	var before := Time.get_ticks_msec()
	Input.parse_input_event(key)
	Input.parse_input_event(key.duplicate())  # A second press during the transition must not advance twice.
	await process_frame
	var next_state: int = main.State.MAP
	var arrived := await _until(func() -> bool: return main.state == next_state, 2.0)
	check(arrived and main.run_visited.count(id) == 1, "portal E completes level %d once in %d ms" % [id, Time.get_ticks_msec() - before])
	key = InputEventKey.new()
	key.physical_keycode = KEY_E
	Input.parse_input_event(key)
	await process_frame
	await process_frame
	var packet := await _ask(guest)
	check(packet.get("state") == next_state, "guest arrives at the same screen after portal %d" % id)
	check(root.disable_3d and main.arena.get_child_count() == 0 and not packet.get("world_rendering", true)
		and packet.get("arena_nodes") == 0, "map displays without dungeon or tavern geometry on either peer")


func _pick_pending_rewards() -> void:
	while main.loot.is_ui_open():
		main.loot.card_ui().pick(0)


func _fog_checks(guest: int) -> void:
	var player = main.players.get_node("1")
	var vision = main.hero_vision
	player.global_position = main.arena.room_center(0)
	await physics_frame
	var pos: Vector3 = player.global_position
	var chest_pos := pos + Vector3.RIGHT * 6.5
	main.loot.spawn_chest(chest_pos, "loot")
	await physics_frame
	await physics_frame
	check(vision.can_see(chest_pos) and main.loot.chest_positions(true).has(chest_pos), "clear sight extends beyond the old circle and reveals the chest")
	var arena: Node3D = main.arena
	arena._box(Vector3(2.2, 2.0, 2.2), pos + Vector3(2.0, 1.0, 0.0))  # barrel/table collider
	var prop := arena.get_child(arena.get_child_count() - 1) as StaticBody3D
	await physics_frame
	await physics_frame
	var eye: Vector3 = Vector3.UP * vision.EYE_HEIGHT
	var movement_ray := PhysicsRayQueryParameters3D.create(pos + eye, chest_pos + eye, 1)
	var hit := arena.get_world_3d().direct_space_state.intersect_ray(movement_ray)
	var shadow_start: float = vision._image.get_pixel(0, 0).r  # The +X ray runs through the prop.
	check(hit.get("collider") == prop and vision.can_see(chest_pos) and main.loot.chest_positions(true).has(chest_pos)
		and (shadow_start < 0.0 or shadow_start > pos.distance_to(chest_pos)), "furniture keeps its collision and casts no sight shadow")
	prop.queue_free()
	var wall := StaticBody3D.new()
	wall.collision_layer = 1 | arena.VISION_BLOCKER_LAYER
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.3, 3.0, 4.0)
	shape.shape = box
	wall.add_child(shape)
	var wall_mesh := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = box.size
	wall_mesh.mesh = mesh
	wall.add_child(wall_mesh)
	main.add_child(wall)
	wall.global_position = pos + Vector3(2.0, 1.2, 0)
	await physics_frame
	await physics_frame
	check(vision.can_see(pos + Vector3.RIGHT) and not vision.can_see(chest_pos), "a wall blocks sight behind it without hiding the near side")
	check(main.loot.chest_positions().has(chest_pos) and not main.loot.chest_positions(true).has(chest_pos), "chest behind a wall is hidden in the world and on the Hero's map")
	main.cam._snap(pos)
	await _shot("spy-wall-shadow")
	player.global_position = pos + Vector3(1.0, 0.0, 3.0)
	await physics_frame
	await physics_frame
	check(vision.can_see(chest_pos), "stepping past the wall's corner reveals the chest")
	wall.queue_free()
	player.global_position = pos
	await physics_frame
	await physics_frame
	check(vision.can_see(chest_pos) and main.loot.chest_positions(true).has(chest_pos), "unobstructed chest is visible in the world and on the map")
	main.debug_tools.execute("area", guest, 7)
	await _wait(0.3)
	var remote = main.players.get_node(str(guest))
	check(remote.visible == vision.can_see(remote.global_position), "remote player and name tag follow line of sight")
	main.debug_tools.execute("role_spy", 1)
	check(remote.visible and not vision.active, "becoming Imposter restores masked actors immediately")
	main.debug_tools.execute("role_spy", guest)
	main.debug_tools.execute("area", guest, 0)
	await _wait(0.1)


func _altar_sight_check() -> void:
	var arena: Node3D = main.arena
	var player: Node3D = main.players.get_node("1")
	var spawn := player.global_position
	var altar: Vector3 = arena.shrine_pos(arena.rooms_with_role("reviveshrine")[0])
	var centre := altar + Vector3(0.0, 0.0, -0.2)
	player.global_position = centre - Vector3.RIGHT * 3.0
	var target := centre + Vector3.RIGHT * 3.0
	await physics_frame
	await physics_frame
	var eye := Vector3.UP * 1.2
	var query := PhysicsRayQueryParameters3D.create(player.global_position + eye, target + eye, 1)
	var hit := arena.get_world_3d().direct_space_state.intersect_ray(query)
	check(not hit.is_empty() and absf(hit.position.x - (centre.x - 1.1)) < 0.05 and main.hero_vision.can_see(target),
		"the generated sacrificial altar still collides and heroes can see across it")
	player.global_position = spawn
