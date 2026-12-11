extends SceneTree
## Headless check of challenge rooms and elites (challenge.gd, enemy.gd).
## Host only:   godot --headless -s res://tools/challenge_test.gd -- --port=7782
##   finds a level with a challenge area, walks in, checks gates (one piece per opening tile, one body per
##   opening, collision, pathing), participants (a player outside is not one), players nudged off the gate
##   line (inside stays inside, outside stays outside), leash, waves, forced elites and their stats,
##   completion (gates open, finish_room, chest call), the failure path, retreat reset, the turn-based
##   numbers (waves, elite chance, two-buff and normal-area elites from turn 4) and the elite roll helpers.
## Host+guest:  godot --headless -s res://tools/challenge_test.gd -- --serve --port=7782   (background)
##              godot --headless -s res://tools/challenge_test.gd -- --guest --port=7782
##   the host seals a challenge room with forced elites before the guest joins (late-join sync), then
##   clears the waves; the guest checks the gates, the elite glow and labels, then the gates opening.

const WORLD_MAP := preload("res://scripts/world_map.gd")
const LEVEL_GEN := preload("res://scripts/level_gen.gd")
const ENEMY := preload("res://scripts/enemy.gd")
const CHALLENGE := preload("res://scripts/challenge.gd")

var main: Node
var fails := 0
var tag := "[challenge]"


func _initialize() -> void:
	_run.call_deferred()


func _p(s: String) -> void:
	print(tag, " ", s)


func _check(ok: bool, what: String) -> void:
	if ok:
		print(tag, " PASS ", what)
	else:
		fails += 1
		print(tag, " FAIL ", what)


func _wait(t: float) -> void:
	await create_timer(t).timeout


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if "--guest" in args:
		tag = "[challenge-guest]"
		await _guest()
	elif "--serve" in args:
		tag = "[challenge-serve]"
		await _serve()
	else:
		await _host_test()
	_p("done, %d failures" % fails)
	quit(1 if fails > 0 else 0)


## [run seed, site id, challenge chunk id] of a level in `region` with a challenge room.
func _find_site(region: int) -> Array:
	for s in range(1, 400):
		var run_seed := s * 7919 + 101
		var map := WORLD_MAP.generate(run_seed)
		for node in map.nodes:
			var kind := WORLD_MAP.level_kind(node.type)
			if kind < 0 or node.region != region:
				continue
			var layout := LEVEL_GEN.generate(WORLD_MAP.site_seed(run_seed, node.id), kind, node.region)
			for c in layout.chunks:
				if c.role == "challenge":
					return [run_seed, node.id, c.id]
	return []


## Host: build the site's level for everyone; every other room counts as already entered (no spawns).
func _enter(site: Array) -> int:
	main.run_seed = site[0]
	main.run_visited = [0]
	main.run_current = 0
	main._start_level(site[1])
	await _wait(0.4)
	main.rooms._triggered = {}
	for c in main.level_layout.chunks:
		if c.id != site[2]:
			main.rooms._triggered[c.id] = true
	return site[2]


func _me() -> Node3D:
	return main.players.get_node_or_null(str(main.multiplayer.get_unique_id()))


func _alive_wave(i: int) -> Array:
	return main.challenge._runs[i].enemies.filter(func(e) -> bool:
		return is_instance_valid(e) and not e.is_dying()) if main.challenge._runs.has(i) else []


func _kill(enemies: Array) -> void:
	for e in enemies:
		if is_instance_valid(e) and not e.is_dying():
			e.apply_damage(100000, 1)


## A spot just outside the middle of one of area i's openings (and the matching spot just inside).
func _door_spots(i: int) -> Array:
	var arena: Node = main.arena
	var op: Dictionary = arena.room_openings(i)[0]
	var pair: Array = op.pairs[op.pairs.size() / 2]
	var out: Vector3 = arena.tile_pos(pair[0])
	var inn: Vector3 = arena.tile_pos(pair[1])
	return [out, inn]


func _gate_bodies(i: int) -> Array:
	var root: Node = main.challenge._gates.get(i)
	if root == null or not is_instance_valid(root):
		return []
	return root.get_children().filter(func(n: Node) -> bool: return n is StaticBody3D and not n.is_queued_for_deletion())


## Number of openings (contiguous runs of opening tiles) = gate bodies.
func _openings(i: int) -> int:
	return main.arena.room_openings(i).size()


func _check_elite_stats(e: Node) -> bool:
	var b: int = e.elite
	var k: int = e.kind
	var ok: bool = e.is_elite() and k != ENEMY.CHAMPION
	ok = ok and e.max_hp == (int(round(ENEMY.KINDS[k][1] * 2.2)) if b & ENEMY.ELITE_HEALTH else ENEMY.KINDS[k][1])
	ok = ok and e.hp == e.max_hp
	ok = ok and e.attack_damage() == (int(round(ENEMY.KINDS[k][3] * 1.6)) if b & ENEMY.ELITE_DAMAGE else ENEMY.KINDS[k][3])
	ok = ok and is_equal_approx(e.attack_reach(), ENEMY.ATTACK_REACH * (ENEMY.ELITE_REACH_MULT if b & ENEMY.ELITE_REACH else 1.0))
	ok = ok and is_equal_approx(e.engage_range(), ENEMY.ENGAGE_RANGE * (ENEMY.ELITE_REACH_MULT if b & ENEMY.ELITE_REACH else 1.0))
	ok = ok and is_equal_approx(e.move_speed(), ENEMY.KINDS[k][2] * (1.45 if b & ENEMY.ELITE_SPEED else 1.0))
	ok = ok and is_equal_approx(e.attack_cooldown(), ENEMY.ATTACK_COOLDOWN * (ENEMY.ELITE_COOLDOWN_MULT if b & ENEMY.ELITE_SPEED else 1.0))
	ok = ok and e.xp_reward() == int(round(ENEMY.XP_REWARD[k] * 2.5))
	return ok and _glow_ok(e)


## Every peer: one ring + one light per buff, light colours match, "Elite" label, bigger model, zone radius = reach.
func _glow_ok(e: Node) -> bool:
	var fx: Node = e.get_node_or_null("EliteFx")
	if fx == null:
		return false
	var lights := fx.get_children().filter(func(n: Node) -> bool: return n is OmniLight3D)
	var rings := fx.get_children().filter(func(n: Node) -> bool: return n is MeshInstance3D and n.mesh is TorusMesh)
	var labels := fx.get_children().filter(func(n: Node) -> bool: return n is Label3D and n.text == "Elite")
	var want := 0
	var colors: Array = []
	for b: int in ENEMY.ELITE_BUFFS:
		if e.elite & b:
			want += 1
			colors.append(ENEMY.ELITE_COLORS[b])
	var ok: bool = lights.size() == want and rings.size() == want and labels.size() == 1
	for k in lights.size():
		ok = ok and lights[k].light_color.is_equal_approx(colors[k])
	ok = ok and labels[0].modulate.is_equal_approx(colors[0]) if labels.size() == 1 else false
	ok = ok and is_equal_approx(e._model.scale.x, ENEMY.ELITE_SCALE)
	var aabb: AABB = e._zone.mesh.get_aabb()
	ok = ok and absf(maxf(aabb.end.z, aabb.end.x) - e.attack_reach()) < 0.05
	return ok


# ---------------------------------------------------------------- host-only test

func _host_test() -> void:
	change_scene_to_file("res://scenes/main.tscn")
	await _wait(0.5)
	main = current_scene
	root.get_node("Net").host_game("Host")
	await _wait(0.3)
	var ch: Node = main.challenge
	ch.elite_chance_override = 1.0
	ch.mythic_chance = 1.0

	# Static helpers.
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var normal0 := 0
	var normal1 := 0
	var two := 0
	var two3 := 0
	for k in 4000:
		normal0 += 1 if CHALLENGE.roll_elite(rng, 3) != 0 else 0
		normal1 += 1 if CHALLENGE.roll_elite(rng, 4) != 0 else 0
		var bits := CHALLENGE.elite_buffs(rng, 4)
		two += 1 if bits not in ENEMY.ELITE_BUFFS else 0
		two3 += 1 if CHALLENGE.elite_buffs(rng, 3) not in ENEMY.ELITE_BUFFS else 0
	_check(normal0 == 0, "roll_elite: no elites in normal areas before turn 4")
	_check(absf(normal1 / 4000.0 - CHALLENGE.ELITE_CHANCE_NORMAL) < 0.02, "roll_elite: turn 4 rate %.3f ~ ELITE_CHANCE_NORMAL" % (normal1 / 4000.0))
	_check(absf(two / 4000.0 - CHALLENGE.TWO_BUFF_CHANCE) < 0.03, "elite_buffs: two-buff rate %.3f ~ 0.25 from turn 4" % (two / 4000.0))
	_check(two3 == 0, "elite_buffs: always one buff before turn 4")
	_check(is_equal_approx(CHALLENGE.elite_chance(0), 0.08) and is_equal_approx(CHALLENGE.elite_chance(10), 0.33)
		and CHALLENGE.elite_chance(40) == 0.5, "challenge elite chance 8%% + 2.5%% per turn, max 50%% (turn 10: %.3f)" % CHALLENGE.elite_chance(10))
	_check([0, 3, 4, 7, 8, 30].map(func(t: int) -> int: return CHALLENGE.wave_count(t)) == [3, 3, 4, 4, 5, 5], "waves 3 + turn / 4, max 5")
	_check(CHALLENGE.wave_seed(5, 2, 1, 3) == CHALLENGE.wave_seed(5, 2, 1, 3) and CHALLENGE.wave_seed(5, 2, 1, 3) != CHALLENGE.wave_seed(5, 2, 1, 4),
		"wave seed: same turn same seed, next turn rerolls")

	var site := _find_site(0)
	_check(not site.is_empty(), "found a region-0 level with a challenge room")
	if site.is_empty():
		return
	main.run_turn = 0
	var i: int = await _enter(site)
	var arena: Node = main.arena
	var me := _me()
	_check(ch.handles(main.level_layout.chunks[i]) and not ch.handles(main.level_layout.chunks[0]), "handles(): only challenge chunks")

	# A second player waits in the neighbouring area just outside an opening when the host walks in.
	var spots := _door_spots(i)
	main._spawn_player(2)
	await _wait(0.1)
	var outsider: Node3D = main.players.get_node("2")
	outsider.global_position = spots[0]
	outsider.hp = 100
	me.global_position = arena.room_center(i) + Vector3(0, 0, 2.5)
	await _wait(0.3)
	_check(ch.is_sealed(i), "room sealed on entry")
	_check(ch.participants_of(i) == [1], "participants = [1] (the player outside is not one): %s" % [ch.participants_of(i)])
	main.players.remove_child(outsider)
	outsider.queue_free()
	var bodies := _gate_bodies(i)
	_check(bodies.size() == _openings(i) and bodies.size() > 0, "one gate collision body per opening (%d)" % bodies.size())
	_check(bodies.all(func(body: StaticBody3D) -> bool: return (body.collision_layer & arena.VISION_BLOCKER_LAYER) != 0),
		"sealed gates also block hero sight")
	var pieces := 0
	for n in ch._gates[i].get_children():
		if not (n is StaticBody3D or n is OmniLight3D):
			pieces += 1
	_check(pieces == arena.room_doorways(i).size(), "one wall_gated piece per opening tile (%d)" % pieces)
	var widths_ok := true
	var widths: Array = []
	for op in arena.room_openings(i):
		widths.append(op.pairs.size())
		widths_ok = widths_ok and op.pairs.size() >= 2
	var lengths_ok := true
	for b in bodies:
		var sz: Vector3 = b.get_child(0).shape.size
		lengths_ok = lengths_ok and maxf(sz.x, sz.z) in widths.map(func(w: int) -> float: return w * arena.TILE)
	_check(widths_ok and lengths_ok, "openings are wide (%s tiles) and each gate body spans its opening" % [widths])
	var solid := true
	for pair in arena.room_doorways(i):
		solid = solid and arena._astar.is_point_solid(pair[0])
	_check(solid, "doorway tiles solid for enemy pathing while sealed")
	# Physics: a player body can't cross the doorway either way.
	var blocked_out: bool = me.test_move(Transform3D(Basis(), spots[1] + Vector3(0, 0.05, 0)), spots[0] - spots[1])
	var blocked_in: bool = me.test_move(Transform3D(Basis(), spots[0] + Vector3(0, 0.05, 0)), spots[1] - spots[0])
	_check(blocked_out and blocked_in, "gate collision blocks leaving (%s) and entering (%s)" % [blocked_out, blocked_in])

	var run: Dictionary = ch._runs[i]
	_check(run.waves == 3, "turn 0: 3 waves (%d)" % run.waves)
	_check(run.wave == 1 and not _alive_wave(i).is_empty(), "wave 1 spawned (%d enemies)" % _alive_wave(i).size())
	var elites_ok := true
	for e in _alive_wave(i):
		elites_ok = elites_ok and _check_elite_stats(e) and e.leash_room == i and e in main.rooms._enemies.get(i, [])
	_check(elites_ok, "forced elites: buffed stats, glow, leash and tracked by the room")
	# Leash: with the host outside the opening, wave enemies have no target.
	var e0: Node = _alive_wave(i)[0]
	me.global_position = spots[0]
	var t_out = e0._nearest_player(1000.0, arena)
	me.global_position = arena.room_center(i) + Vector3(0, 0, 2.5)
	var t_in = e0._nearest_player(1000.0, arena)
	_check(t_out == null and t_in == me, "leash: targets only players inside the sealed room")

	# Clear the waves.
	var seen_waves := [run.wave]
	var guard := 0
	while ch._runs.has(i) and guard < 10:
		guard += 1
		_kill(_alive_wave(i))
		await _wait(CHALLENGE.WAVE_GAP + 0.6)
		if ch._runs.has(i):
			seen_waves.append(ch._runs[i].wave)
			if not ch.is_sealed(i):
				_check(false, "room stayed sealed between waves")
	_check(seen_waves == [1, 2, 3], "waves progress 1..3 as each dies: %s" % [seen_waves])
	_check(ch.elite_chests > 0, "elite deaths roll the elite chest (mythic_chance forced to 1): %d" % ch.elite_chests)
	_check(not ch.is_sealed(i) and ch.results.get(i) == "complete", "after the last wave: unsealed, complete")
	_check(main.rooms.is_cleared(i), "finish_room called (room cleared)")
	await _wait(1.0)
	_check(_gate_bodies(i).is_empty() and not ch._gates.has(i), "gates removed")
	solid = false
	for pair in arena.room_doorways(i):
		solid = solid or arena._astar.is_point_solid(pair[0])
	_check(not solid, "doorway tiles walkable again")
	_check(not me.test_move(Transform3D(Basis(), spots[1] + Vector3(0, 0.05, 0)), spots[0] - spots[1]), "player can walk out after the challenge")

	# Failure: the only participant goes down inside.
	i = await _enter(site)
	me = _me()
	me.global_position = arena.room_center(i)
	await _wait(0.3)
	_check(ch.is_sealed(i), "failure run: sealed again after re-entering the level")
	var wave_enemies := _alive_wave(i)
	me.hp = 0
	await _wait(1.5)
	_check(ch.is_sealed(i), "still sealed 1.5 s after the party went down")
	await _wait(2.0)
	var left := wave_enemies.filter(func(e) -> bool: return is_instance_valid(e) and e.is_inside_tree())
	_check(not ch.is_sealed(i) and ch.results.get(i) == "failed", "all participants down 3 s: failed and unsealed")
	_check(left.is_empty(), "failed: remaining wave enemies removed")
	_check(main.rooms.is_cleared(i), "failed: room finished (does not block the level)")
	me.hp = me.max_hp

	# A player standing on the gate line just outside when someone else seals the area is nudged outwards.
	main._retreat()
	await _wait(0.4)
	i = await _enter(site)
	me = _me()
	main._spawn_player(2)
	await _wait(0.1)
	var inner: Node3D = main.players.get_node("2")
	inner.hp = 100
	inner.max_hp = 1000000
	inner.hp = 1000000
	var odir: Vector3 = (spots[0] - spots[1]).normalized()
	me.global_position = (spots[0] + spots[1]) / 2.0 + odir * 0.3
	inner.global_position = arena.room_center(i)
	await _wait(0.4)
	var out_d: float = me.global_position.dot(odir) - ((spots[0] + spots[1]) / 2.0).dot(odir)
	_check(ch.is_sealed(i) and ch.participants_of(i) == [2], "sealed by the other player (participants %s)" % [ch.participants_of(i)])
	_check(arena.room_at(me.global_position) != i and out_d >= CHALLENGE.GATE_CLEAR - 0.05, "outsider on the gate line nudged outside (%.2f m off the edge)" % out_d)
	main.players.remove_child(inner)
	inner.queue_free()
	main._retreat()
	await _wait(0.4)

	# Retreat resets everything. This time the host stands right at a doorway's inner edge when the gates drop.
	i = await _enter(site)
	me = _me()
	var dir: Vector3 = (spots[0] - spots[1]).normalized()
	me.global_position = spots[1] + dir * 1.75
	await _wait(0.6)
	_check(ch.is_sealed(i) and ch.participants_of(i) == [1], "sealed with the host on the doorway edge")
	var edge_d: float = (spots[0] + spots[1]).dot(dir) / 2.0 - me.global_position.dot(dir)
	_check(arena.room_at(me.global_position) == i and edge_d > 0.4, "host pushed inside, clear of the gate (%.2f m from the edge)" % edge_d)
	main._retreat()
	await _wait(0.5)
	_check(ch._sealed.is_empty() and ch._runs.is_empty() and ch._gates.is_empty(), "retreat resets challenge state")

	# Later turns: more waves, two-buff elites (the region does not matter any more: same region-0 site).
	var site2 := _find_site(0)
	main.run_turn = 9
	i = await _enter(site2)
	me = _me()
	me.global_position = arena.room_center(i)
	await _wait(0.3)
	var region: int = main.run_turn
	_check(ch._runs.has(i) and ch._runs[i].waves == 5, "turn %d: 5 waves" % region)
	var twos := 0
	var total := 0
	var ok := true
	var budgets: Array = []
	guard = 0
	while ch._runs.has(i) and guard < 10:
		guard += 1
		var wave := _alive_wave(i)
		var spent := 0
		for e in wave:
			total += 1
			spent += ENEMY.cost(e.kind)
			ok = ok and _check_elite_stats(e)
			if e.elite not in ENEMY.ELITE_BUFFS:
				twos += 1
		budgets.append(spent)
		_kill(wave)
		await _wait(CHALLENGE.WAVE_GAP + 0.6)
	_check(ok, "turn %d elites: stats and glow ok (%d enemies)" % [region, total])
	_check(twos > 0, "turn %d: some elites have two buffs (%d of %d)" % [region, twos, total])
	_check(budgets[budgets.size() - 1] > budgets[0], "wave size grows: %s threat per wave" % [budgets])
	_check(ch.results.get(i) == "complete" and main.rooms.is_cleared(i), "turn %d challenge completed" % region)
	main.run_turn = 0


# ---------------------------------------------------------------- host + guest

func _serve() -> void:
	change_scene_to_file("res://scenes/main.tscn")
	await _wait(0.5)
	main = current_scene
	root.get_node("Net").host_game("Host")
	await _wait(0.3)
	var ch: Node = main.challenge
	ch.elite_chance_override = 1.0
	main.run_turn = 5
	var site := _find_site(1)
	var i: int = await _enter(site)
	var me := _me()
	me.global_position = main.arena.room_center(i)
	await _wait(0.4)
	_check(ch.is_sealed(i), "host sealed the room before the guest joined")
	var t := 0.0
	while main.players.get_child_count() < 2 and t < 30.0:
		me.hp = me.max_hp  # the elites must not down the host while the guest is still connecting
		await _wait(0.25)
		t += 0.25
	_check(main.players.get_child_count() == 2, "guest joined")
	for e in _alive_wave(i):  # the elites would down the host while the guest looks
		e.stun(30.0)
	await _wait(4.0)  # guest checks the sealed room
	# Keep the host alive and inside while clearing.
	var guard := 0
	while ch._runs.has(i) and guard < 10:
		guard += 1
		me.hp = me.max_hp
		me.global_position = main.arena.room_center(i)
		_kill(_alive_wave(i))
		await _wait(CHALLENGE.WAVE_GAP + 0.6)
	_check(ch.results.get(i) == "complete", "host completed the challenge (%s)" % ch.results)
	await _wait(5.0)  # guest checks the open gates


func _guest() -> void:
	change_scene_to_file("res://scenes/main.tscn")
	await _wait(0.5)
	main = current_scene
	root.get_node("Net").join_game("127.0.0.1", "Guest")
	await _wait(3.0)
	var ch: Node = main.challenge
	var sealed: Array = ch._sealed.keys()
	_check(main.state == main.State.LEVEL, "guest is in the level")
	_check(sealed.size() == 1, "late joiner sees the sealed challenge room")
	if sealed.is_empty():
		return
	var i: int = sealed[0]
	_check(_gate_bodies(i).size() == _openings(i) and _openings(i) > 0, "guest has gate collision on every opening")
	var me := _me()
	_check(main.arena.room_at(me.global_position) != i, "guest spawned outside the room")
	_check(ch.participants_of(i) == [1], "guest knows the participants (%s)" % [ch.participants_of(i)])
	var spots := _door_spots(i)
	_check(me.test_move(Transform3D(Basis(), spots[0] + Vector3(0, 0.05, 0)), spots[1] - spots[0]), "guest can't walk in through the gate")
	var elites := 0
	var ok := true
	for e in main.enemies.get_children():
		if e.is_dying():
			continue
		elites += 1 if e.is_elite() else 0
		ok = ok and _glow_ok(e) and e.max_hp == ENEMY._max_hp_for(e.kind, e.elite) and e.hp == e.max_hp
	_check(elites > 0 and ok, "guest sees %d elites with glow rings, lights, label and buffed max hp" % elites)
	_check(ch._label != null and ch._label.visible and ch._label.text.contains("wave"), "guest HUD: '%s'" % (ch._label.text if ch._label else ""))
	var t := 0.0
	while ch.is_sealed(i) and t < 40.0:
		await _wait(0.5)
		t += 0.5
	_check(not ch.is_sealed(i), "guest sees the room unsealed after the last wave")
	await _wait(1.0)
	_check(_gate_bodies(i).is_empty() and not ch._gates.has(i), "guest's gates removed")
	_check(not me.test_move(Transform3D(Basis(), spots[0] + Vector3(0, 0.05, 0)), spots[1] - spots[0]), "guest can walk in now")
	_check(not ch._label.visible, "guest HUD line hidden")
