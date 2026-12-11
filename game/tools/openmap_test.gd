extends SceneTree
## Headless check of the open maps (arena.gd build_level, level_gen.gd roles and turn scaling, rooms.gd triggers).
##   godot --headless -s res://tools/openmap_test.gd -- --port=7841 [--layouts=144]
## Layout sweep over every kind and region: no checkpoint role, exactly one revive shrine two areas before the
## end area, every area one connected blob, every tile in exactly one area, areas only touch where the layout
## links them and every link is one wide opening (2-4 tiles), every area reachable on the enemy pathing grid,
## cores / chest / altar / exit spots on clear floor. Then turn scaling (turn_mult, threat_budget), mob reroll
## determinism (same turn -> same mobs, next turn -> different), and area triggering by tile membership.

const LEVEL_GEN := preload("res://scripts/level_gen.gd")
const ROOMS := preload("res://scripts/rooms.gd")
const WORLD_MAP := preload("res://scripts/world_map.gd")

var main: Node
var fails := 0
var passes := 0


func _initialize() -> void:
	_run.call_deferred()


func _p(s: String) -> void:
	print("[openmap] ", s)


func _check(ok: bool, what: String) -> void:
	if ok:
		passes += 1
		print("[openmap] PASS ", what)
	else:
		fails += 1
		print("[openmap] FAIL ", what)


func _wait(t: float) -> void:
	await create_timer(t).timeout


func _run() -> void:
	var n := 144
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--layouts="):
			n = int(a.get_slice("=", 1))
	change_scene_to_file("res://scenes/main.tscn")
	await _wait(0.5)
	main = current_scene
	_sweep(n)
	_turns()
	root.get_node("Net").host_game("Host")
	await _wait(0.3)
	await _reroll()
	await _triggers()
	_p("done, %d passed, %d failures" % [passes, fails])
	quit(1 if fails > 0 else 0)


## Every layout kind x region, n layouts in all.
func _sweep(n: int) -> void:
	var arena: Node = main.arena
	var bad := {}  # check name -> first failing description
	var count := func(key: String, ok: bool, desc: String) -> void:
		if not ok and not bad.has(key):
			bad[key] = desc
	var sizes := {}       # role -> [total tiles, count]
	var widths := {}      # opening width -> count
	var shrine_d := {}    # distance -> count
	var kinds := {}
	var t0 := Time.get_ticks_msec()
	for s in n:
		var kind := s % 4
		var region := (s / 4) % 3
		var seed_value := s * 7919 + 17
		var layout := LEVEL_GEN.generate(seed_value, kind, region)
		kinds[kind] = kinds.get(kind, 0) + 1
		var tag := "layout %d (kind %d, region %d)" % [s, kind, region]
		var roles: Array = layout.chunks.map(func(c: Dictionary) -> String: return c.role)
		count.call("checkpoint", not ("checkpoint" in roles), tag)
		var shrines: Array = layout.chunks.filter(func(c: Dictionary) -> bool: return c.role == "reviveshrine")
		count.call("one shrine", shrines.size() == 1, "%s: %d shrines" % [tag, shrines.size()])
		var end := LEVEL_GEN.end_chunk(layout)
		count.call("end role", layout.chunks[end].role == layout.end_role, tag)
		if shrines.size() == 1:
			var d: int = LEVEL_GEN.graph_distances(layout, end).get(shrines[0].id, -1)
			shrine_d[d] = shrine_d.get(d, 0) + 1
			count.call("shrine distance", d == 2, "%s: shrine %d at distance %d" % [tag, shrines[0].id, d])
		count.call("deterministic", LEVEL_GEN.generate(seed_value, kind, region).chunks.map(func(c: Dictionary) -> String: return c.role) == roles, tag)
		arena.build_level(layout, seed_value)
		var linked := {}
		for l in layout.links:
			linked[Vector2i(mini(l[0], l[1]), maxi(l[0], l[1]))] = true
		var total := 0
		for c in layout.chunks:
			var i: int = c.id
			var tiles: Array = arena.room_tiles(i)
			total += tiles.size()
			if not sizes.has(c.role):
				sizes[c.role] = [0, 0]
			sizes[c.role][0] += tiles.size()
			sizes[c.role][1] += 1
			var r: Rect2i = arena.rooms[i]
			var inside := true
			for t: Vector2i in tiles:
				inside = inside and r.has_point(t) and arena._floor.get(t, -1) == i
			count.call("bounding rect", inside and tiles.size() > 0, "%s area %d" % [tag, i])
			count.call("connected", _connected(arena, i, false), "%s area %d (%s)" % [tag, i, c.role])
			count.call("free connected", _connected(arena, i, true), "%s area %d (%s) split by obstacles" % [tag, i, c.role])
			var ct: Vector2i = arena.tile_of(arena.room_center(i))
			count.call("centre clear", arena._floor.get(ct, -1) == i and not arena._solid.has(ct), "%s area %d" % [tag, i])
			count.call("reachable", arena.path_tiles(0, i) >= 0, "%s area %d (%s) unreachable" % [tag, i, c.role])
			# Openings: only towards linked areas, one per link, 2-4 tiles wide.
			var per_nb := {}
			for op in arena.room_openings(i):
				var nb: int = arena._floor[op.pairs[0][0]]
				var key := Vector2i(mini(i, nb), maxi(i, nb))
				count.call("touch only linked", linked.has(key), "%s areas %d and %d touch without a link" % [tag, i, nb])
				per_nb[nb] = per_nb.get(nb, 0) + 1
				if i < nb:
					widths[op.pairs.size()] = widths.get(op.pairs.size(), 0) + 1
				count.call("wide openings", op.pairs.size() >= arena.OPENING_MIN and op.pairs.size() <= arena.OPENING_MAX,
					"%s area %d -> %d opening %d tiles" % [tag, i, nb, op.pairs.size()])
			for nb in arena.room_neighbours(i):
				count.call("one opening per link", per_nb.get(nb, 0) == 1, "%s link %d-%d has %d openings" % [tag, i, nb, per_nb.get(nb, 0)])
			match c.role:
				"loot", "secret":
					var cs: Vector3 = arena.chest_spot(i)
					count.call("chest spot", arena.room_at(cs) == i and not arena._solid.has(arena.tile_of(cs)), "%s area %d" % [tag, i])
				"reviveshrine":
					count.call("altar clear", _altar_clear(arena, i), "%s area %d" % [tag, i])
		count.call("tile ownership", total == arena._floor.size(), "%s: %d area tiles vs %d floor tiles" % [tag, total, arena._floor.size()])
		if arena.exit_marker:
			count.call("exit in end area", arena.room_at(arena.exit_marker.position) == end, tag)
	var ms := float(Time.get_ticks_msec() - t0) / n
	for key in ["checkpoint", "one shrine", "end role", "shrine distance", "deterministic", "bounding rect", "connected",
			"free connected", "centre clear", "reachable", "touch only linked", "wide openings", "one opening per link",
			"chest spot", "altar clear", "tile ownership", "exit in end area"]:
		_check(not bad.has(key), "%s over %d layouts%s" % [key, n, (": " + bad[key]) if bad.has(key) else ""])
	var avg := {}
	for role in sizes:
		avg[role] = snappedf(float(sizes[role][0]) / sizes[role][1], 0.1)
	_p("kinds %s, %.1f ms per layout+build" % [kinds, ms])
	_p("average area tiles per role: %s" % avg)
	_p("opening widths (tiles -> count): %s, shrine distance -> count: %s" % [widths, shrine_d])
	_check(widths.size() >= 2, "opening widths vary (%s)" % [widths.keys()])


## Area i's tiles (or its free tiles) form one 4-connected piece.
func _connected(arena: Node, i: int, free_only: bool) -> bool:
	var tiles: Array = arena.room_tiles(i).filter(func(t: Vector2i) -> bool: return not free_only or not arena._solid.has(t))
	if tiles.is_empty():
		return false
	var seen := {tiles[0]: true}
	var todo: Array = [tiles[0]]
	while not todo.is_empty():
		var t: Vector2i = todo.pop_back()
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var o: Vector2i = t + d
			if not seen.has(o) and arena._floor.get(o, -1) == i and (not free_only or not arena._solid.has(o)):
				seen[o] = true
				todo.append(o)
	return seen.size() == tiles.size()


## The altar (2.2 x 1.6 m at shrine_pos) and the spot in front of it (+z) lie on clear floor of the area.
func _altar_clear(arena: Node, i: int) -> bool:
	var a: Vector3 = arena.shrine_pos(i)
	for off in [Vector3(-1.4, 0, -1.2), Vector3(1.4, 0, -1.2), Vector3(-1.4, 0, 2.6), Vector3(1.4, 0, 2.6)]:
		var t: Vector2i = arena.tile_of(a + off)
		if arena._floor.get(t, -1) != i or arena._solid.has(t):
			return false
	return arena.is_free(a + Vector3(0, 0, 1.6), 0.6) and arena.is_free(a + Vector3(0, 0, 2.4), 0.6)


func _turns() -> void:
	var m := [0, 1, 2, 10, 19, 60].map(func(t: int) -> float: return LEVEL_GEN.turn_mult(t))
	_check(is_equal_approx(m[0], 1.0) and is_equal_approx(m[1], 1.0) and is_equal_approx(m[2], 1.07)
		and absf(m[3] - 1.63) < 0.001 and is_equal_approx(m[4], 2.2) and is_equal_approx(m[5], 2.2),
		"turn_mult: 1.0 at turns 0-1, +0.07 per turn, 1.63 at turn 10, capped 2.2 (%s)" % [m])
	var b: Array = [1, 5, 10, 20].map(func(t: int) -> int: return LEVEL_GEN.threat_budget(6, t, 2))
	_check(b[0] < b[1] and b[1] < b[2] and b[2] < b[3], "threat_budget grows with the turn (arena area, 2 players: %s)" % [b])
	_check(LEVEL_GEN.threat_budget(6, 4, 2) == LEVEL_GEN.threat_budget(6, 4, 2) and LEVEL_GEN.threat_budget(6, 4, 3) > LEVEL_GEN.threat_budget(6, 4, 1),
		"threat_budget still scales with the party")
	_check(ROOMS.spawn_seed(9, 3, 2) == ROOMS.spawn_seed(9, 3, 2) and ROOMS.spawn_seed(9, 3, 2) != ROOMS.spawn_seed(9, 3, 3),
		"area spawn seed mixes in the turn")


## Host: a site's level; spawning an area at the same turn twice gives the same mobs, a later turn other ones.
func _reroll() -> void:
	main.run_seed = 4242
	main.run_visited = [0]
	main.run_current = 0
	var site := -1
	var map := WORLD_MAP.generate(main.run_seed)
	for node in map.nodes:
		if WORLD_MAP.level_kind(node.type) == 0 and node.id != 0:
			site = node.id
			break
	main._start_level(site)
	await _wait(0.4)
	for c in main.level_layout.chunks:
		main.rooms._triggered[c.id] = true  # nothing spawns on its own
	var area: Dictionary = {}
	for c in main.level_layout.chunks:
		if c.threat >= 4 and c.role != "challenge":
			area = c
			break
	_check(not area.is_empty(), "found a combat area (%s)" % area.get("role", "?"))
	if area.is_empty():
		return
	var sig := func(turn: int) -> Array:
		main.run_turn = turn
		for e in main.enemies.get_children():
			main.enemies.remove_child(e)
			e.free()
		main.rooms._enemies.clear()
		main.rooms.spawn_chunk(area, [])
		var out: Array = []
		for e in main.rooms._enemies.get(area.id, []):
			out.append([e.kind, e.elite, snappedf(e.position.x, 0.01), snappedf(e.position.z, 0.01)])
		return out
	var a1: Array = sig.call(5)
	var a2: Array = sig.call(5)
	var b1: Array = sig.call(6)
	var hi: Array = sig.call(15)
	_check(not a1.is_empty() and a1 == a2, "same turn: same mobs (%d)" % a1.size())
	_check(a1 != b1, "next turn: mobs rerolled")
	_check(hi.size() > sig.call(1).size(), "later turn spawns more mobs (turn 15: %d, turn 1: %d)" % [hi.size(), main.rooms._enemies.get(area.id, []).size()])
	for e in main.enemies.get_children():
		main.enemies.remove_child(e)
		e.free()
	main.rooms._enemies.clear()
	main.run_turn = 0


## Host: an area triggers when a living player stands on one of its tiles, not before (open openings).
func _triggers() -> void:
	main._start_level(main.site_id)
	await _wait(0.4)
	var arena: Node = main.arena
	var me: Node3D = main.players.get_node("1")
	me.max_hp = 1000000
	me.hp = 1000000
	var layout: Dictionary = main.level_layout
	var link: Array = layout.links[0]
	var a: int = link[0]
	var b: int = link[1]
	for c in layout.chunks:
		if c.id != b:
			main.rooms._triggered[c.id] = true
	# The opening tile pair between a and b, and a spot 0.1 m short of the edge on a's side.
	var pair: Array = []
	for op in arena.room_openings(a):
		if arena._floor[op.pairs[0][0]] == b:
			pair = op.pairs[op.pairs.size() / 2]
	_check(not pair.is_empty(), "link %d-%d has an opening" % [a, b])
	if pair.is_empty():
		return
	var out: Vector3 = arena.tile_pos(pair[0])
	var inn: Vector3 = arena.tile_pos(pair[1])
	var edge := (out + inn) / 2.0
	me.global_position = edge + (inn - edge).normalized() * 0.1
	await _wait(0.3)
	_check(arena.room_at(me.global_position) == a and not main.rooms.is_triggered(b),
		"0.1 m short of the opening edge (still area %d): area %d not triggered" % [a, b])
	me.global_position = edge + (out - edge).normalized() * 0.1
	await _wait(0.2)
	_check(arena.room_at(me.global_position) == b and main.rooms.is_triggered(b) and main.rooms.is_lit(b),
		"0.1 m past the edge (first tile of area %d): triggered and lit" % b)
	# room_at agrees with tile ownership everywhere.
	var agree := true
	for t: Vector2i in arena._floor:
		agree = agree and arena.room_at(arena.tile_pos(t) + Vector3(1.9, 0, -1.9)) == arena._floor[t]
	_check(agree, "room_at = tile membership on every floor tile")
	main._retreat()
	await _wait(0.3)
