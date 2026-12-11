extends SceneTree
## Headless check of rooms.gd / arena.gd lights / minimap.gd.
## Host mode (default): hosts a campaign level and walks it tile by tile along the grid path through the
## openings: areas start dark, stepping onto an area's first tile (tile membership, not before) lights it and
## spawns, tiles of the next area near the opening are explored before entering it, an area clears only once
## its enemies are dead (also when a challenge-style finish_room comes early), the exit opens only after the
## exit area is cleared, the minimap draws (M opens the big view, Esc closes only that), and leaving the level
## restores the tavern lighting.
##   godot --headless -s res://tools/rooms_test.gd -- --port=7781
## Guest mode: joins a host already in a level (`godot --headless -- --host --level --port=N`) and checks
## the late-join sync (lit entry room, dark others) and that walking into a room lights it on the guest.
##   godot --headless -s res://tools/rooms_test.gd -- --guest --port=7781

const WORLD_MAP := preload("res://scripts/world_map.gd")

var main: Node
var rooms: Node
var fails := 0
var passes := 0
var cleared_events := {}   # chunk -> times room_cleared fired
var early_clears: Array = []  # chunks that emitted room_cleared with enemies still alive


func _initialize() -> void:
	_run.call_deferred()


func _p(s: String) -> void:
	print("[rooms] ", s)


func _check(ok: bool, what: String) -> void:
	if ok:
		passes += 1
		print("[rooms] PASS ", what)
	else:
		fails += 1
		print("[rooms] FAIL ", what)


func _wait(t: float) -> void:
	await create_timer(t).timeout


func _run() -> void:
	var guest := "--guest" in OS.get_cmdline_user_args()
	change_scene_to_file("res://scenes/main.tscn")
	await _wait(0.5)
	main = current_scene
	rooms = main.rooms
	if guest:
		await _guest()
	else:
		await _host()
	_p("done, %d passed, %d failures" % [passes, fails])
	quit(1 if fails > 0 else 0)


func _kill(list: Array) -> void:
	for e in list:
		if is_instance_valid(e) and not e.is_dying():
			e.apply_damage(1000000, 1)


func _tough(me: Node) -> void:
	me.max_hp = 1000000
	me.hp = 1000000


func _host() -> void:
	root.get_node("Net").host_game("Host")
	await _wait(0.3)
	var env: Environment = main.get_node("WorldEnvironment").environment
	var sun: DirectionalLight3D = main.get_node("Sun")
	var ambient0 := env.ambient_light_energy
	var sun0 := sun.light_energy
	main.run_seed = 4242
	main.run_visited = [0]
	main.run_current = 0
	main._open_map()
	await _wait(0.3)
	_check(not rooms.minimap.visible, "minimap hidden on the map / in the tavern")
	var site := -1
	for id in WORLD_MAP.reachable(main._map_ui.map, 0, [0]):
		if WORLD_MAP.level_kind(main._map_ui.map.nodes[id].type) == 0:
			site = id
			break
	if site < 0:
		site = WORLD_MAP.reachable(main._map_ui.map, 0, [0])[0]
	rooms.room_cleared.connect(func(c: Dictionary) -> void:
		cleared_events[c.id] = cleared_events.get(c.id, 0) + 1
		if not rooms.alive_in(c.id).is_empty():
			early_clears.append(c.id))
	main._travel(site)
	await _wait(0.1)
	var arena: Node = main.arena
	var layout: Dictionary = main.level_layout
	var me: Node3D = main.players.get_node("1")
	_tough(me)
	_p("level: %s, %d rooms (%s)" % [main.LEVEL_GEN.KIND_NAMES[layout.kind], layout.chunks.size(),
		", ".join(layout.chunks.map(func(c: Dictionary) -> String: return "%d:%s" % [c.id, c.role]))])

	# Darkness, lanterns, fixtures start unlit.
	await _wait(0.2)
	_check(is_equal_approx(env.ambient_light_energy, rooms.DARK_AMBIENT) and is_equal_approx(sun.light_energy, rooms.DARK_SUN),
		"level is dark (ambient %.2f, sun %.2f; tavern %.2f / %.2f)" % [env.ambient_light_energy, sun.light_energy, ambient0, sun0])
	var lantern := me.get_node_or_null("Lantern") as OmniLight3D
	_check(lantern != null and lantern.visible and lantern.omni_range >= 5.0, "player carries a lantern")
	var all_have_lights := true
	var dark_others := true
	for c in layout.chunks:
		if arena.room_lights.get(c.id, []).size() < 2:
			all_have_lights = false
		if c.id != 0 and (arena.room_light_energy(c.id) > 0.0 or arena.is_room_lit(c.id) or rooms.is_lit(c.id)):
			dark_others = false
	_check(all_have_lights, "every room has light fixtures (%s)" % ", ".join(layout.chunks.map(func(c: Dictionary) -> String:
		return str(arena.room_lights.get(c.id, []).size()))))
	_check(dark_others, "every room but the entry starts unlit (energy 0)")
	_check(rooms.is_lit(0) and rooms.is_cleared(0), "entry room lit and cleared at once")
	await _wait(0.3)
	var mid: float = arena.room_light_energy(0)
	await _wait(1.2)
	var full: float = arena.room_light_energy(0)
	_check(full > 0.0 and mid < full * 0.999, "entry lights fade in one after another (%.2f at 0.5 s, %.2f at 1.7 s)" % [mid, full])
	_check(rooms.minimap.visible, "minimap visible in the level")
	var d0: int = rooms.minimap.draw_count
	await _wait(0.2)
	_check(rooms.minimap.draw_count > d0, "minimap redraws (%d draws)" % rooms.minimap.draw_count)
	var explored0: int = rooms.explored.size()

	# Challenge-style early finish_room: the room must wait for its tracked enemies.
	var side := -1
	for c in layout.chunks:
		if not c.main:
			side = c.id
	var exit_id := -1
	for c in layout.chunks:
		if c.main and c.role == layout.end_role:
			exit_id = c.id

	# Walk the main path in order (tile by tile through the openings), then the side areas.
	var order: Array = []
	for c in layout.chunks:
		if c.id != 0 and c.main:
			order.append(c)
	for c in layout.chunks:
		if not c.main and c.id != side:
			order.append(c)
	var prev := 0
	var peeked := 0
	for c in order:
		var i: int = c.id
		var link_from := prev
		for l in layout.links:
			if l[1] == i:
				link_from = l[0]
		var a: Vector3 = arena.room_center(link_from)
		var b: Vector3 = arena.room_center(i)
		# Walk the grid path; on every tile outside area i it must stay untriggered, the first tile of i triggers it.
		var early := false
		var entered_at := Vector2i(1 << 20, 0)
		var seen := 0
		var dark := false
		for t: Vector2i in arena.tile_path(a, b):
			if arena._floor.get(t, -1) == i:
				for u: Vector2i in arena.room_tiles(i):
					seen += 1 if rooms.explored.has(u) else 0
				dark = not rooms.is_lit(i) and arena.room_light_energy(i) == 0.0
				entered_at = t
				me.global_position = arena.tile_pos(t)
				break
			me.global_position = arena.tile_pos(t)
			await _wait(0.1)
			early = early or rooms.is_triggered(i)
		peeked += seen
		if i == exit_id:
			_check(not main.exit_open, "exit closed before the exit area is cleared")
		_check(not early and dark, "area %d (%s) dark and untriggered until its first tile (%d tiles peeked through the opening)" % [i, c.role, seen])
		_check(entered_at.x != 1 << 20 and arena.room_at(me.global_position) == i, "tile path from area %d reaches area %d" % [link_from, i])
		await _wait(0.1)
		var spawned: Array = rooms.alive_in(i)
		_check(rooms.is_triggered(i) and rooms.is_lit(i), "area %d (%s) lit on its first tile %s, %d enemies spawned" % [i, c.role, entered_at, spawned.size()])
		me.global_position = b
		await _wait(0.05)
		await _wait(1.3)
		_check(arena.room_light_energy(i) > 0.0, "room %d light energy %.2f > 0" % [i, arena.room_light_energy(i)])
		if spawned.size() > 0:
			_check(not rooms.is_cleared(i), "room %d not cleared while %d enemies live" % [i, spawned.size()])
			if spawned.size() > 1:
				_kill(spawned.slice(0, spawned.size() - 1))
				await _wait(0.2)
				_check(not rooms.is_cleared(i), "room %d not cleared with one enemy left" % i)
				if i == exit_id:
					_check(not main.exit_open, "exit still closed with an enemy left in the exit room")
			_kill(spawned)
			await _wait(0.2)
			# Challenge rooms (challenge.gd) keep sending waves until the last one is dead.
			var t := 0.0
			while c.role == "challenge" and not rooms.is_cleared(i) and t < 40.0:
				_kill(rooms.alive_in(i))
				await _wait(0.5)
				t += 0.5
		_check(rooms.is_cleared(i) and rooms.cleared.has(i), "room %d cleared after its enemies died" % i)
		if i == exit_id:
			_check(main.exit_open, "exit open once the exit room is cleared")
		_tough(me)
		prev = i
	_check(peeked > 0, "tiles of the next area explored through the openings before entering (%d)" % peeked)

	# Side room driven like a challenge room: deferred, finish_room() before its enemies are dead.
	if side >= 0:
		var c: Dictionary = layout.chunks[side]
		rooms.room_entered.connect(func(cc: Dictionary, _in: Array) -> void:
			if cc.id == side:
				rooms.defer_clear(side), CONNECT_ONE_SHOT)
		me.global_position = arena.room_center(side)
		await _wait(0.15)
		var e: Node3D = main.spawn_enemy(0, arena.free_point_near(arena.room_center(side) + Vector3(3, 0, 3), 1, 0.9))
		rooms.track(side, e)
		rooms.finish_room(side)
		await _wait(0.2)
		_check(not rooms.is_cleared(side), "side room %d (%s): finish_room with a live enemy waits" % [side, c.role])
		_kill(rooms.alive_in(side))
		await _wait(0.2)
		_check(rooms.is_cleared(side), "side room %d cleared once that enemy died" % side)

	var once := true
	for c in layout.chunks:
		if cleared_events.get(c.id, 0) != 1:
			once = false
	_check(once, "room_cleared fired exactly once per room %s" % str(cleared_events))
	_check(early_clears.is_empty(), "room_cleared never fired with enemies alive %s" % str(early_clears))
	var lit_tiles := 0
	for i in rooms.lit:
		lit_tiles += arena.room_tiles(i).size()
	_check(rooms.explored.size() > explored0 and rooms.explored.size() >= lit_tiles, "explored tiles grew %d -> %d (lit areas cover %d)" % [
		explored0, rooms.explored.size(), lit_tiles])
	var no_hall := true
	for t in arena._floor:
		no_hall = no_hall and arena._floor[t] >= 0
	_check(no_hall, "open map: every floor tile belongs to an area (no hallways)")

	# Minimap large view and the sealed outline hook.
	while main.loot.is_ui_open():
		main.loot.card_ui().pick(0)
	await _wait(0.05)
	var d1: int = rooms.minimap.draw_count
	var key := InputEventKey.new()
	key.physical_keycode = KEY_M
	key.pressed = true
	root.push_input(key)
	await _wait(0.1)
	_check(rooms.minimap.big and rooms.minimap.draw_count > d1, "M opens the large map")
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.physical_keycode = KEY_ESCAPE
	esc.pressed = true
	root.push_input(esc)
	await _wait(0.2)
	_check(not rooms.minimap.big and main.state == main.State.LEVEL, "Esc closes only the large map (still in the level)")
	await _wait(0.1)

	main._retreat()
	await _wait(0.4)
	_check(is_equal_approx(env.ambient_light_energy, ambient0) and is_equal_approx(sun.light_energy, sun0),
		"lighting restored outside the level")
	_check(not rooms.minimap.visible and rooms.explored.is_empty() and rooms.lit.is_empty(), "minimap hidden and state reset after retreat")
	var lanterns := 0
	for p in main.players.get_children():
		var l = p.get_node_or_null("Lantern")
		if l != null and l.visible:
			lanterns += 1
	_check(lanterns == 0, "no lanterns outside levels")


func _guest() -> void:
	root.get_node("Net").join_game("127.0.0.1", "Guest")
	await _wait(3.0)
	var arena: Node = main.arena
	var me: Node3D = main.players.get_node_or_null(str(main.multiplayer.get_unique_id()))
	_check(main.state == main.State.LEVEL and me != null, "guest joined a level")
	if me == null:
		return
	_tough(me)
	await _wait(1.5)
	_check(rooms.is_lit(0) and arena.room_light_energy(0) > 0.0, "late joiner sees the entry room lit (energy %.2f)" % arena.room_light_energy(0))
	var dark := true
	for i in range(1, arena.rooms.size()):
		if not rooms.is_lit(i) and arena.room_light_energy(i) > 0.0:
			dark = false
	_check(dark, "unlit rooms dark on the guest")
	_check(rooms.cleared.has(0), "guest knows the entry room is cleared")
	_check(me.get_node_or_null("Lantern") != null, "guest player has a lantern")
	var host_p: Node = main.players.get_node_or_null("1")
	_check(host_p != null and host_p.get_node_or_null("Lantern") != null, "host player has a lantern on the guest")
	var target := 1
	me.global_position = arena.room_center(target)
	await _wait(0.5)
	_check(rooms.is_lit(target), "guest walking into room %d lights it (RPC from host)" % target)
	await _wait(1.2)
	_check(arena.room_light_energy(target) > 0.0, "room %d energy on the guest %.2f" % [target, arena.room_light_energy(target)])
	_check(rooms.minimap.visible and rooms.minimap.draw_count > 0 and rooms.explored.size() > 0,
		"guest minimap draws (%d explored tiles)" % rooms.explored.size())
