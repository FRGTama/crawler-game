extends SceneTree
## Revive system test (revive.gd, player.gd down_state). Runs the host here and starts a real guest process
## (this same script with --guest) that joins it; the two talk through a tiny RPC bridge node.
## godot --headless -s res://tools/revive_test.gd -- --port=7784
## Covers: downed instead of dead, enemies ignore downed players, rooms ignore them, hold-E revive (cancel,
## progress, invulnerability), a guest reviving the host, skeleton after the window, the sacrificial altar
## (HP-only cost, refusal at 0 HP, rising in front of the altar, shared cost, pulse on every peer), Phoenix
## Feather on a teammate (E on a skeleton, F on a downed one), solo feather auto-revive,
## party wipe -> retreat -> everyone back up, next level full HP, practice room still respawns.

const WORLD_MAP := preload("res://scripts/world_map.gd")
const LEVEL_GEN := preload("res://scripts/level_gen.gd")
const ALTAR := preload("res://scripts/altar.gd")
const BRIDGE_SRC := """extends Node
var handler: Callable
@rpc("any_peer", "call_remote", "reliable")
func cmd(c: String, args: Array) -> void:
	handler.call(c, args, multiplayer.get_remote_sender_id())
"""

var main: Node
var bridge: Node
var port := 7784
var fails := 0
var passes := 0
var replies := {}
var guest_id := 0
var guest_pid := -1
const REVIVE_HOLD_WAIT := 3.4  # a little over revive.gd REVIVE_HOLD


func _initialize() -> void:
	_run.call_deferred()


func _p(s: String) -> void:
	print("[revive] ", s)


func _check(ok: bool, what: String) -> void:
	if ok:
		passes += 1
		_p("PASS " + what)
	else:
		fails += 1
		_p("FAIL " + what)


func _wait(t: float) -> void:
	await create_timer(t).timeout


## Waits until cond() is true or `timeout` s pass. Returns cond().
func _until(cond: Callable, timeout: float) -> bool:
	var t := 0.0
	while t < timeout:
		if cond.call():
			return true
		await _wait(0.05)
		t += 0.05
	return cond.call()


func _make_bridge(handler: Callable) -> void:
	var gs := GDScript.new()
	gs.source_code = BRIDGE_SRC
	gs.reload()
	bridge = Node.new()
	bridge.set_script(gs)
	bridge.name = "ReviveTestBridge"
	bridge.set("handler", handler)
	root.add_child(bridge)


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	for a in args:
		if a.begins_with("--port="):
			port = int(a.get_slice("=", 1))
	if "--guest" in args:
		await _guest()
	else:
		await _host()


# ---------------------------------------------------------------- guest process

func _guest() -> void:
	_make_bridge(_guest_cmd)
	root.get_node("Net").local_character = 1
	change_scene_to_file("res://scenes/main.tscn")
	await _wait(0.5)
	main = current_scene
	root.get_node("Net").join_game("127.0.0.1", "Guest")
	await _wait(300.0)  # the host kills this process when done
	quit()


func _guest_me() -> Node3D:
	return main.players.get_node_or_null(str(main.multiplayer.get_unique_id()))


func _guest_cmd(c: String, args: Array, _from: int) -> void:
	main = current_scene
	var me := _guest_me()
	match c:
		"query":
			var who: Node3D = main.players.get_node_or_null(str(args[0])) if not args.is_empty() else me
			var d := {}
			if who != null:
				d = {"down_state": who.down_state, "hp": who.hp, "max_hp": who.max_hp, "mana": who.mana,
					"max_mana": who.max_mana, "pos": who.global_position, "tag": who._down_tag.text,
					"tag_visible": who._down_tag.visible, "bones": who._bones != null,
					"visual": who.get_node("Visual").visible, "state": main.state, "window": main.revive.revive_window,
					"pulses": main.revive.pulses}
			bridge.cmd.rpc_id(1, "query", [d])
		"revive_hold":
			var t: Node3D = main.players.get_node_or_null(str(args[0]))
			if me == null or t == null:
				bridge.cmd.rpc_id(1, "revive_hold", ["no player"])
				return
			me.global_position = t.global_position + Vector3(1.2, 0, 0)
			Input.action_press("interact")
			var prompt_seen := ""
			for i in 40:
				await _wait(0.1)
				if i == 15:
					prompt_seen = main._prompt.text
			Input.action_release("interact")
			bridge.cmd.rpc_id(1, "revive_hold", [prompt_seen])
		"quit":
			quit()


# ---------------------------------------------------------------- host

func _host_cmd(c: String, args: Array, from: int) -> void:
	replies[c] = args
	guest_id = from


## Asks the guest for its view of player `id` (its own player when id = 0).
func _query(id := 0) -> Dictionary:
	replies.erase("query")
	bridge.cmd.rpc_id(guest_id, "query", [] if id == 0 else [id])
	await _until(func() -> bool: return replies.has("query"), 5.0)
	return replies.get("query", [{}])[0]


func _host_player() -> Node3D:
	return main.players.get_node_or_null("1")


func _guest_player() -> Node3D:
	return main.players.get_node_or_null(str(guest_id))


## Host-sent lethal (or `amount`) hit, the same path as an enemy attack.
func _hit(p: Node3D, amount := 100000) -> void:
	p.receive_damage.rpc_id(p.name.to_int(), amount, p.global_position + Vector3(0, 0, 3), "")


func _set_window(w: float) -> void:
	main.revive.revive_window = w
	main.revive._set_window.rpc(w)


## A run seed whose first reachable combat site has a revive shrine room. Returns [seed, site id].
func _shrine_seed() -> Array:
	for s in range(1, 3000):
		var map: Dictionary = WORLD_MAP.generate(s)
		for id in WORLD_MAP.reachable(map, 0, [0]):
			var node: Dictionary = map.nodes[id]
			var kind := WORLD_MAP.level_kind(node.type)
			if kind < 0:
				continue
			var layout: Dictionary = LEVEL_GEN.generate(WORLD_MAP.site_seed(s, id), kind, node.region)
			if layout.chunks.any(func(c: Dictionary) -> bool: return c.role == "reviveshrine"):
				return [s, id]
	return [1, WORLD_MAP.reachable(WORLD_MAP.generate(1), 0, [0])[0]]


func _enter_level(pick: Array) -> void:
	main.run_seed = pick[0]
	main.run_visited = [0]
	main.run_current = 0
	main._open_map()
	await _wait(0.5)
	main._travel(pick[1])
	await _wait(1.5)
	for c in main.level_layout.chunks:
		main.rooms._triggered[c.id] = true  # no encounters unless a test wants one


func _host() -> void:
	_make_bridge(_host_cmd)
	var net = root.get_node("Net")
	net.local_character = 0
	change_scene_to_file("res://scenes/main.tscn")
	await _wait(0.5)
	main = current_scene
	net.host_game("Host")
	await _wait(0.3)
	guest_pid = OS.create_process(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"),
		"-s", "res://tools/revive_test.gd", "--", "--guest", "--port=%d" % port])
	_p("guest process %d" % guest_pid)
	# The hero-select lobby has no player nodes: wait for the guest on the roster.
	await _until(func() -> bool: return main.lobby.size() >= 2, 20.0)
	for id in main.lobby:
		if id != 1:
			guest_id = id
	if guest_id == 0:
		_check(false, "guest joined")
		_finish()
		return
	_p("guest %d joined" % guest_id)
	var pick := _shrine_seed()
	await _enter_level(pick)
	_check(main.state == main.State.LEVEL and main.players.get_child_count() == 2, "host + guest in a level (seed %d site %d)" % pick)
	_set_window(30.0)
	await _wait(0.3)
	await _test_downed()
	await _test_hold_revive()
	await _test_guest_revives_host()
	await _test_skeleton()
	await _test_shrine()
	await _test_feather()
	await _test_solo_feather()
	await _test_wipe()
	await _test_next_level()
	await _test_practice()
	_finish()


func _finish() -> void:
	_p("%d passed, %d failed" % [passes, fails])
	if guest_id != 0:
		bridge.cmd.rpc_id(guest_id, "quit", [])
	await _wait(0.5)
	if guest_pid > 0 and OS.is_process_running(guest_pid):
		OS.kill(guest_pid)
	quit()


# ---------------------------------------------------------------- tests

func _test_downed() -> void:
	var g := _guest_player()
	var h := _host_player()
	_hit(g)
	var ok := await _until(func() -> bool: return g.down_state == 1, 3.0)
	_check(ok and g.hp == 0, "guest at 0 HP is downed, not dead (down_state %d, hp %d)" % [g.down_state, g.hp])
	_check(g.is_dead() and g.collision_layer == 0, "downed guest: is_dead() on the host, no collision")
	_check(g._down_tag.visible and g._down_tag.text.begins_with("DOWNED") and g._down_ring.visible,
		"host sees the DOWNED marker and ring (%s)" % g._down_tag.text)
	await _wait(3.6)  # longer than the practice respawn
	var q := await _query()
	_check(q.get("down_state", -1) == 1 and q.get("hp", -1) == 0 and q.get("tag_visible", false),
		"still down after 3.6 s on the guest (no respawn), guest tag '%s'" % q.get("tag", ""))
	_check(g.down_left > 0 and g.down_left <= 27, "countdown runs (%d s left of 30)" % g.down_left)
	var hq := await _query(1)
	_check(hq.get("down_state", -1) == 0 and not hq.get("tag_visible", true), "guest sees the host up, no marker")
	# Enemies ignore the downed guest: the host stands far away, an enemy spawns on the body.
	var far := 0
	for c in main.level_layout.chunks:
		if main.arena.room_center(c.id).distance_to(g.global_position) > main.arena.room_center(far).distance_to(g.global_position):
			far = c.id
	h.global_position = main.arena.room_center(far)
	var e: Node3D = main.spawn_enemy(0, main.arena.free_point_near(g.global_position + Vector3(1.0, 0, 0), 3, 0.6))
	await _wait(2.5)
	var dist: float = h.global_position.distance_to(e.global_position)
	_check(e.attack_seq == 0 and g.hp == 0 and g.down_state == 1,
		"enemy next to the downed guest does not attack it (attacks %d, host %.0f m away)" % [e.attack_seq, dist])
	_check(e._nearest_player(e.AGGRO_RANGE) == null or e._nearest_player(e.AGGRO_RANGE) == h, "enemy never targets the downed player")
	e.apply_damage(100000, 1)
	await _wait(0.3)


func _test_hold_revive() -> void:
	var g := _guest_player()
	var h := _host_player()
	var rv: Node = main.revive
	h.global_position = g.global_position + Vector3(1.2, 0, 0)
	await _wait(0.2)
	_check(rv.prompt(h).begins_with("[Hold E]  Revive"), "prompt near a downed teammate: '%s'" % rv.prompt(h))
	Input.action_press("interact")
	await _wait(1.2)
	_check(rv.prompt(h).begins_with("Reviving") and g._revive_disc.visible and rv.hold_progress(g) > 0.3,
		"holding E: '%s', ring fills" % rv.prompt(h))
	# Walking away cancels.
	h.global_position = g.global_position + Vector3(5.0, 0, 0)
	await _wait(0.15)
	_check(rv.hold_progress(g) == 0.0 and not g._revive_disc.visible and g.down_state == 1, "moving away cancels the hold")
	# Taking damage restarts it.
	h.global_position = g.global_position + Vector3(1.2, 0, 0)
	await _wait(1.0)
	var before: float = rv.hold_progress(g)
	_hit(h, 5)
	await _wait(0.1)
	_check(before > 0.25 and rv.hold_progress(g) < 0.1, "taking damage restarts the hold (%.2f -> %.2f)" % [before, rv.hold_progress(g)])
	# Release cancels.
	Input.action_release("interact")
	await _wait(0.1)
	_check(rv.hold_progress(g) == 0.0, "releasing E cancels")
	Input.action_press("interact")
	await _wait(REVIVE_HOLD_WAIT)
	Input.action_release("interact")
	var ok := await _until(func() -> bool: return g.down_state == 0, 3.0)
	var q := await _query()
	var want := roundi(q.get("max_hp", 100) * rv.REVIVE_HP)
	_check(ok and q.get("hp", -1) == want and g.hp == want, "held E 3 s: guest revived with %d/%d HP (want %d)" % [g.hp, q.get("max_hp", 0), want])
	_check(not g._down_tag.visible and not g.is_dead() and g.collision_layer == 2, "revived guest: marker gone, alive on the host")
	# Short invulnerability.
	_hit(g, 20)
	await _wait(0.4)
	_check(g.hp == want, "invulnerable right after the revive (hp %d)" % g.hp)
	await _wait(1.4)
	_hit(g, 20)
	await _until(func() -> bool: return g.hp < want, 1.5)
	_check(g.hp < want and g.down_state == 0, "takes damage again after %.1f s (hp %d)" % [g.REVIVE_INVULN, g.hp])


func _test_guest_revives_host() -> void:
	var h := _host_player()
	var g := _guest_player()
	# Downed in an untriggered room: is_dead() keeps it from waking the room.
	var room := -1
	for c in main.level_layout.chunks:
		if c.role in ["corridor", "ambush", "loot", "arena", "exit"] and c.id != main.arena.room_at(g.global_position):
			room = c.id
			break
	main.rooms._triggered.erase(room)
	_hit(h)
	await _until(func() -> bool: return h.down_state == 1, 2.0)
	h.global_position = main.arena.room_center(room)  # the body lies in the untriggered room
	await _wait(0.4)
	_check(h.down_state == 1 and not main.rooms.is_triggered(room), "a downed player does not trigger room %d" % room)
	main.rooms._triggered[room] = true
	_check(main.revive.prompt(h).begins_with("Downed"), "downed prompt: '%s'" % main.revive.prompt(h))
	replies.erase("revive_hold")
	bridge.cmd.rpc_id(guest_id, "revive_hold", [1])
	await _until(func() -> bool: return replies.has("revive_hold"), 8.0)
	var seen: String = replies.get("revive_hold", [""])[0]
	var ok := await _until(func() -> bool: return h.down_state == 0, 2.0)
	_check(ok and h.hp == roundi(h.max_hp * main.revive.REVIVE_HP), "guest held E: host revived with %d HP (guest prompt '%s')" % [h.hp, seen])
	_check(seen.begins_with("Reviving"), "guest saw the revive progress in its prompt")
	await _wait(1.6)


func _test_skeleton() -> void:
	var g := _guest_player()
	var h := _host_player()
	_set_window(3.0)
	await _wait(0.2)
	var q0 := await _query()
	_check(q0.get("window", 0.0) == 3.0, "revive window synced to the guest (%.0f s)" % q0.get("window", 0.0))
	_hit(g)
	await _until(func() -> bool: return g.down_state == 1, 2.0)
	var ok := await _until(func() -> bool: return g.down_state == 2, 5.0)
	_check(ok and g._bones != null and not g.get_node("Visual").visible and g._down_tag.text == "Skeleton",
		"after the window the body is a skeleton on the host (tag '%s')" % g._down_tag.text)
	var q := await _query()
	_check(q.get("down_state", -1) == 2 and q.get("bones", false) and not q.get("visual", true), "guest sees itself as a skeleton")
	h.global_position = g.global_position + Vector3(1.2, 0, 0)
	main.revive.test_hold = true
	await _wait(3.5)
	main.revive.test_hold = false
	_check(g.down_state == 2, "holding E does not revive a skeleton")
	_check(main.revive.prompt(h).contains("skeleton"), "skeleton prompt: '%s'" % main.revive.prompt(h))


func _test_shrine() -> void:
	var g := _guest_player()
	var h := _host_player()
	var rv: Node = main.revive
	var shrines: Array = main.arena.rooms_with_role("reviveshrine")
	_check(not shrines.is_empty(), "level has a revive shrine")
	if shrines.is_empty():
		return
	var altar: Vector3 = main.arena.shrine_pos(shrines[0])
	var altar_node: Node3D = ALTAR.nearest(self, altar)
	_check(altar_node != null and altar_node.global_position.distance_to(altar) < 0.1 and altar_node.has_method("play_pulse"),
		"the shrine area has the sacrificial altar node")
	h.global_position = altar
	h.hp = h.max_hp
	h.mana = 37.0
	await _wait(0.1)
	var cost: int = rv.shrine_cost(h)
	_check(cost == roundi(h.max_hp * rv.SHRINE_HP_COST), "the sacrifice costs %d%% of max HP (%d)" % [int(rv.SHRINE_HP_COST * 100), cost])
	_check(rv.prompt(h).begins_with("[E]  Sacrificial altar: sacrifice 40% HP"), "altar prompt: '%s'" % rv.prompt(h))
	# Refused when it would take the reviver to 0 HP.
	h.hp = cost
	_check(not rv.shrine_raise(h, guest_id) and rv.last_refusal.contains("would kill you"), "would drop to 0 HP: refused ('%s')" % rv.last_refusal)
	_check(rv.prompt(h).contains("would kill you"), "the prompt says why: '%s'" % rv.prompt(h))
	rv.interact(h)
	_check(rv.is_shrine_open() and main.ui_blockers.has(rv.SHRINE_UI), "E at the altar opens the picker")
	await _wait(0.3)
	var btn := _shrine_button()
	_check(btn != null and btn.disabled and rv._shrine_info.text.contains("would kill you"), "picker: button disabled, reason shown")
	h.hp = h.max_hp
	await _wait(0.35)
	btn = _shrine_button()
	_check(btn != null and not btn.disabled and btn.text.begins_with("Sacrifice 40% HP to raise") and btn.text.contains("skeleton"),
		"picker lists the skeleton guest: '%s'" % (btn.text if btn else ""))
	var far: float = g.global_position.distance_to(altar)
	var pulses0: int = rv.pulses
	var q0 := await _query()
	var t0 := Time.get_ticks_msec()
	if btn:
		btn.pressed.emit()
	var ok := await _until(func() -> bool: return g.down_state == 0, 3.0)
	await _wait(0.2)
	var q := await _query()
	_check(ok and q.get("hp", -1) == roundi(q.get("max_hp", 100) * rv.SHRINE_HP), "the altar raised the guest with %d HP" % g.hp)
	var pos := Vector3(q.get("pos", Vector3.ZERO))
	_check(far > 4.0 and pos.distance_to(altar + rv.SHRINE_RAISE_OFFSET) < 1.5 and pos.z > altar.z + 0.6,
		"raised in front of the altar, not where it fell (%.0f m away before)" % far)
	_check(h.hp == h.max_hp - cost and h.mana >= 37.0, "host sacrificed %d HP (%d/%d), no mana (%.0f)" % [cost, h.hp, h.max_hp, h.mana])
	_check(not rv.is_shrine_open() and not main.ui_blockers.has(rv.SHRINE_UI), "picker closed")
	_check(rv.pulses == pulses0 + 1 and q.get("pulses", 0) == q0.get("pulses", 0) + 1 and altar_node._pulse_t >= 0.0,
		"the altar pulsed on the host and the guest")
	# Longer invulnerability than a hold revive.
	await _until(func() -> bool: return (Time.get_ticks_msec() - t0) / 1000.0 > g.REVIVE_INVULN + 0.4, 3.0)
	var hp0: int = g.hp
	_hit(g, 20)
	await _wait(0.4)
	_check(g.hp == hp0, "still invulnerable %.1f s after rising at the altar (hp %d)" % [(Time.get_ticks_msec() - t0) / 1000.0, g.hp])
	await _wait(rv.SHRINE_INVULN)
	# Exactly affordable: down to 1 HP. A downed (not yet skeleton) teammate works too.
	_hit(g)
	await _until(func() -> bool: return g.down_state == 1, 2.0)
	h.hp = cost + 1
	_check(rv.shrine_raise(h, guest_id), "the altar raises a downed teammate")
	ok = await _until(func() -> bool: return g.down_state == 0, 3.0)
	_check(ok and h.hp == 1, "a sacrifice that leaves exactly 1 HP is allowed (hp %d)" % h.hp)
	# Sharing: a weak reviver with a living teammate in the circle splits the cost.
	await _wait(0.5)
	# (the guest still stands where it rose, inside the circle)
	h.hp = 30  # can't give 40 alone, can give 20
	var gq := await _query()
	gq = await _query()
	var plan: Dictionary = rv.sacrifice_plan(h, altar)
	_check(plan.ok and plan.payers.size() == 2 and is_equal_approx(plan.share, rv.SHRINE_HP_COST / 2.0) and rv._cost_text(plan) == "sacrifice 20% HP each (2 at the altar)",
		"too weak alone + a teammate in the circle: shared, '%s' %s" % [rv._cost_text(plan), plan.why])
	_check(rv.max_hps.get(guest_id, 0) == gq.get("max_hp", -1) and rv.shrine_cost(g, plan.share) == roundi(gq.get("max_hp", 0) * plan.share),
		"guest's share uses its own max HP (%d)" % rv.max_hps.get(guest_id, 0))
	h.hp = 10
	plan = rv.sacrifice_plan(h, altar)
	_check(not plan.ok and plan.why.contains("Not enough blood between you"), "both too weak: refused ('%s')" % plan.why)
	h.hp = h.max_hp
	await _wait(rv.SHRINE_INVULN)  # the guest's invulnerability from the last raise runs out


func _shrine_button() -> Button:
	var btn: Button = null
	for b in main.revive._shrine_list.get_children():
		if not b.is_queued_for_deletion():
			btn = b
	return btn


func _test_feather() -> void:
	var g := _guest_player()
	var h := _host_player()
	var rv: Node = main.revive
	var prog := root.get_node("Progress")
	prog.relics.append("phoenix_feather")
	prog.changed.emit()
	await _wait(0.2)
	_hit(g)
	await _until(func() -> bool: return g.down_state == 2, 6.0)
	h.global_position = g.global_position + Vector3(1.2, 0, 0)
	await _wait(0.1)
	_check(rv.prompt(h).contains("Phoenix Feather"), "feather prompt on a skeleton: '%s'" % rv.prompt(h))
	rv.interact(h)
	var ok := await _until(func() -> bool: return g.down_state == 0, 3.0)
	await _wait(0.2)
	_check(ok and g.hp == roundi(g.max_hp * rv.FEATHER_HP) and not prog.has_revive_relic(),
		"E with a feather raised the skeleton guest (%d HP), feather used up" % g.hp)
	# F on a downed teammate.
	await _wait(1.6)
	prog.relics.append("phoenix_feather")
	prog.changed.emit()
	_hit(g)
	await _until(func() -> bool: return g.down_state == 1, 2.0)
	_check(rv.prompt(h).contains("[F] Phoenix Feather"), "hold prompt offers F: '%s'" % rv.prompt(h))
	var ev := InputEventKey.new()
	ev.physical_keycode = KEY_F
	ev.pressed = true
	Input.parse_input_event(ev)
	ok = await _until(func() -> bool: return g.down_state == 0, 3.0)
	_check(ok and not prog.has_revive_relic(), "F with a feather revived the downed guest instantly")
	var up := ev.duplicate()
	up.pressed = false
	Input.parse_input_event(up)
	await _wait(1.6)


func _test_solo_feather() -> void:
	var g := _guest_player()
	var h := _host_player()
	var prog := root.get_node("Progress")
	_set_window(30.0)
	prog.relics.append("phoenix_feather")
	prog.changed.emit()
	_hit(g)
	await _until(func() -> bool: return g.down_state == 1, 2.0)
	h.global_position = main.arena.room_center(0) + Vector3(6, 0, 0)
	await _wait(0.1)
	_hit(h)
	var t0 := Time.get_ticks_msec()
	await _until(func() -> bool: return h.down_state == 1, 1.0)
	var ok := await _until(func() -> bool: return h.down_state == 0, 4.0)
	var secs := (Time.get_ticks_msec() - t0) / 1000.0
	_check(ok and secs >= 1.8 and h.hp == roundi(h.max_hp * main.revive.FEATHER_HP) and not prog.has_revive_relic(),
		"whole party down: my feather raised me after %.1f s with %d HP" % [secs, h.hp])
	await _wait(2.0)
	_check(main.state == main.State.LEVEL, "no party wipe while the feather was pending")


func _test_wipe() -> void:
	var g := _guest_player()
	var h := _host_player()
	_check(g.down_state == 1, "guest still down")
	_hit(h)
	await _until(func() -> bool: return h.down_state == 1, 2.0)
	var t0 := Time.get_ticks_msec()
	await _wait(2.0)
	_check(main.state == main.State.LEVEL, "party down: still in the level after 2 s")
	var ok := await _until(func() -> bool: return main.state == main.State.MAP, 3.0)
	_check(ok, "party wipe: back on the map after %.1f s, toast '%s'" % [(Time.get_ticks_msec() - t0) / 1000.0, main._toast.text])
	_check(main._toast.text == "The party has fallen", "announced 'The party has fallen'")
	await _wait(1.0)
	h = _host_player()
	g = _guest_player()
	var q := await _query()
	_check(h != null and h.down_state == 0 and h.hp == h.max_hp and g != null and g.down_state == 0
		and q.get("hp", -1) == q.get("max_hp", 0) and q.get("down_state", -1) == 0,
		"on the map everyone is back up at full HP (host %d, guest %d/%d)" % [h.hp if h else -1, q.get("hp", -1), q.get("max_hp", 0)])


func _test_next_level() -> void:
	var map: Dictionary = main._map_ui.map
	var next: Array = WORLD_MAP.reachable(map, main.run_current, main.run_visited)
	var id := -1
	for n in next:
		if WORLD_MAP.level_kind(map.nodes[n].type) >= 0:
			id = n
			break
	if id < 0:
		_p("no combat site to test the next level, skipped")
		return
	main._travel(id)
	await _wait(1.5)
	var h := _host_player()
	var q := await _query()
	_check(main.state == main.State.LEVEL and h.down_state == 0 and h.hp == h.max_hp and q.get("down_state", -1) == 0
		and q.get("hp", -1) == q.get("max_hp", 0) and q.get("tag_visible", true) == false,
		"next level: everyone alive at full HP")


func _test_practice() -> void:
	main._start_practice()
	await _wait(1.0)
	var h := _host_player()
	_hit(h)
	await _wait(0.3)
	_check(h.down_state == 0 and h.hp == 0, "practice room: a death is not a down")
	await _wait(3.2)
	_check(h.hp > 0 and not h.is_dead(), "practice room: respawned after 3 s (hp %d)" % h.hp)
