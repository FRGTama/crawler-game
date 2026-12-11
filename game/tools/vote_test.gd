extends SceneTree
## Run-away vote, turns and loot run memory (vote.gd, main.gd run_turn, loot.gd _memory). Runs the host here
## and starts two real guest processes (this script with --guest --name=Ana / Bo) that join it; host and
## guests talk through a tiny RPC bridge node. Prints "[vote] PASS/FAIL ..." lines.
##   godot --headless -s res://tools/vote_test.gd -- --port=7842
##   xvfb-run -a godot -s res://tools/vote_test.gd -- --port=7842 --shot=DIR   renders the vote window and map
## Covers: Esc never leaves a level, turn counting (map, levels, re-entry, non-combat sites), every vote
## resolution (all voted: fail / draw / pass; timeout with 2 and 1 non-voters: discarded / draw / pass),
## one vote per player, "already running", the cooldown, late join sync, disconnects shrinking the voter set,
## the vote clearing when the level is left, solo pass, opened chests staying opened after running away and
## coming back, and the run memory being wiped by a new run and the lobby.

const WORLD_MAP := preload("res://scripts/world_map.gd")
const LEVEL_GEN := preload("res://scripts/level_gen.gd")
const BRIDGE_SRC := """extends Node
var handler: Callable
@rpc("any_peer", "call_remote", "reliable")
func cmd(c: String, args: Array) -> void:
	handler.call(c, args, multiplayer.get_remote_sender_id())
"""

var main: Node
var bridge: Node
var port := 7842
var fails := 0
var passes := 0
var replies := {}
var ids := {}            # guest name -> peer id
var pids: Array = []
var my_name := "Guest"


func _initialize() -> void:
	_run.call_deferred()


func _p(s: String) -> void:
	print("[vote] ", s)


func _check(ok: bool, what: String) -> void:
	if ok:
		passes += 1
		_p("PASS " + what)
	else:
		fails += 1
		_p("FAIL " + what)


func _wait(t: float) -> void:
	await create_timer(t).timeout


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
	bridge.name = "VoteTestBridge"
	bridge.set("handler", handler)
	root.add_child(bridge)


func _press(key: Key) -> void:
	var ev := InputEventKey.new()
	ev.keycode = key
	ev.physical_keycode = key
	ev.pressed = true
	root.push_input(ev)
	var up := ev.duplicate()
	up.pressed = false
	root.push_input(up)


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var shot := ""
	for a in args:
		if a.begins_with("--port="):
			port = int(a.get_slice("=", 1))
		elif a.begins_with("--name="):
			my_name = a.get_slice("=", 1)
		elif a.begins_with("--shot="):
			shot = a.get_slice("=", 1)
	if "--guest" in args:
		await _guest()
	elif shot != "":
		await _shots(shot)
	else:
		await _host()


# ---------------------------------------------------------------- guest process

func _guest() -> void:
	_make_bridge(_guest_cmd)
	root.get_node("Net").local_character = 1
	change_scene_to_file("res://scenes/main.tscn")
	await _wait(0.5)
	main = current_scene
	root.get_node("Net").join_game("127.0.0.1", my_name)
	await _wait(400.0)  # the host tells us to quit
	quit()


func _guest_me() -> Node3D:
	return main.players.get_node_or_null(str(main.multiplayer.get_unique_id()))


func _reply(c: String, d: Variant) -> void:
	bridge.cmd.rpc_id(1, c, [d])


## Closes the connection at once (the host sees the disconnect) and reloads the scene like the menu does.
func _disconnect() -> void:
	var peer := main.multiplayer.multiplayer_peer
	if peer is ENetMultiplayerPeer:
		peer.close()
	main._leave()
	await _wait(0.6)
	main = current_scene


func _guest_cmd(c: String, args: Array, _from: int) -> void:
	main = current_scene
	var me := _guest_me()
	match c:
		"query":
			var v: Node = main.vote
			_reply(c, {"state": main.state, "turn": main.run_turn, "hud": main._hud_label.text,
				"map_turn": main._map_ui._turn.text, "toast": main._toast.text, "active": v.active,
				"visible": v.window() != null and v.window().visible, "text": v.window_text(), "yes": v.yes_count(),
				"no": v.no_count(), "left": v.time_left, "result": v.result_text, "refusals": v.refusals,
				"level_seed": main.level_seed, "site": main.site_id, "button": main._vote_btn.text,
				"button_visible": main._vote_btn.visible})
		"call":
			main.vote.call_vote()
			_reply(c, true)
		"key":
			_press(args[0])
			_reply(c, true)
		"click":
			var b: Button = main.vote.yes_button() if args[0] else main.vote.no_button()
			b.pressed.emit()
			_reply(c, true)
		"rawvote":  # skips the local "already voted" check: the host must refuse it
			main.vote._request_vote.rpc_id(1, args[0])
			_reply(c, true)
		"chest":
			var found: Dictionary = {}
			for id in main.loot._chests:
				if main.loot._chests[id].pos.distance_to(args[0]) < 0.1:
					found = main.loot._chests[id]
			var d := {"found": not found.is_empty()}
			if me != null and not found.is_empty():
				me.global_position = found.pos + Vector3(0, 0, 1.6)
				await _wait(0.3)
				d.merge({"prompt": main.loot.prompt(me), "opened": found.opened, "claimed": found.claimed})
			_reply(c, d)
		"rejoin":
			await _disconnect()
			await _wait(args[0])
			root.get_node("Net").join_game("127.0.0.1", my_name)
		"leave":
			await _disconnect()
		"quit":
			quit()


# ---------------------------------------------------------------- host helpers

func _host_cmd(c: String, args: Array, from: int) -> void:
	replies["%s:%d" % [c, from]] = args[0] if not args.is_empty() else null


func _ask(who: String, c: String, args := []) -> Variant:
	var id: int = ids.get(who, 0)
	var k := "%s:%d" % [c, id]
	replies.erase(k)
	bridge.cmd.rpc_id(id, c, args)
	await _until(func() -> bool: return replies.has(k), 6.0)
	return replies.get(k, {})


func _query(who: String) -> Dictionary:
	var d: Variant = await _ask(who, "query")
	return d if d is Dictionary else {}


func _send(who: String, c: String, args := []) -> void:
	bridge.cmd.rpc_id(ids.get(who, 0), c, args)


func _refresh_ids() -> void:
	ids.clear()
	for id in main.lobby:
		if id != 1:
			ids[main.lobby[id].name] = id


func _spawn_guest(guest_name: String) -> void:
	pids.append(OS.create_process(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"),
		"-s", "res://tools/vote_test.gd", "--", "--guest", "--name=" + guest_name, "--port=%d" % port]))


func _vote() -> Node:
	return main.vote


## Every peer's view settles after an RPC round trip.
func _settle() -> void:
	await _wait(0.4)


## A run seed whose start has a reachable combat site (and, if possible, a non-combat one). [seed, combat, other]
func _pick_seed() -> Array:
	var fallback := []
	for s in range(1, 400):
		var map: Dictionary = WORLD_MAP.generate(s)
		var combat := -1
		var other := -1
		for id in WORLD_MAP.reachable(map, 0, [0]):
			var t: int = map.nodes[id].type
			if WORLD_MAP.level_kind(t) >= 0 and t != WORLD_MAP.Site.MYSTERY:
				combat = id if combat < 0 else combat
			elif WORLD_MAP.level_kind(t) < 0:
				other = id
		if combat >= 0 and other >= 0:
			return [s, combat, other]
		if combat >= 0 and fallback.is_empty():
			fallback = [s, combat, -1]
	return fallback


func _travel(id: int) -> void:
	main._travel(id)
	await _wait(1.2)
	if main.state == main.State.LEVEL and "_triggered" in main.rooms:
		for c in main.level_layout.chunks:
			main.rooms._triggered[c.id] = true  # no encounters: the test is about voting
	await _until(func() -> bool: return main.players.get_child_count() == 1 + ids.size(), 3.0)


func _take_chest(id: int, key: Key) -> void:
	var me: Node3D = main.players.get_node("1")
	me.global_position = main.loot.chest_info(id).pos + Vector3(0, 0, 1.6)
	await _wait(0.3)
	main.loot.interact(me)
	await _until(func() -> bool: return main.loot.is_ui_open(), 3.0)
	_press(key)
	await _wait(0.3)


func _cooldown_over() -> void:
	await _until(func() -> bool: return _vote()._cooldown <= 0.0, 15.0)
	await _wait(0.1)


# ---------------------------------------------------------------- host

func _host() -> void:
	_make_bridge(_host_cmd)
	var net = root.get_node("Net")
	net.local_character = 0
	change_scene_to_file("res://scenes/main.tscn")
	await _wait(0.5)
	main = current_scene
	net.host_game("Host")
	await _wait(0.3)
	var v := _vote()
	_check(v.VOTE_TIME == 180.0 and v.COOLDOWN == 10.0 and v.vote_time == 180.0, "defaults: 180 s vote, 10 s cooldown")
	_spawn_guest("Ana")
	_spawn_guest("Bo")
	var joined := await _until(func() -> bool: return main.lobby.size() >= 3, 25.0)
	_refresh_ids()
	_check(joined and ids.has("Ana") and ids.has("Bo"), "two guests joined the lobby (%s)" % str(ids))
	if not joined:
		await _finish()
		return
	var pick := _pick_seed()
	_p("run seed %d, combat site %d, other site %d" % pick)
	main._start_campaign()
	main.run_seed = pick[0]
	main._open_map()
	await _wait(1.0)
	var qa := await _query("Ana")
	_check(main.run_turn == 0 and qa.get("turn", -1) == 0 and qa.get("state", -1) == main.State.MAP, "new run: turn 0 on the map (host and guest)")
	_check(main._map_ui._turn.text == "Turn 0" and qa.get("map_turn", "") == "Turn 0"
		and main._map_ui._turn_note.text.contains("costs a turn"), "map shows 'Turn 0' and the turn note")
	await _test_level_basics(pick[1])
	await _test_fail_all_voted()
	await _test_cooldown()
	await _test_timeouts()
	await _test_reentry(pick[1])
	await _test_all_yes()
	await _test_late_join_disconnect(pick[1])
	await _test_clears_on_leave(pick[1])
	await _test_non_combat(pick[2])
	await _test_solo()
	await _test_new_run()
	await _finish()


func _finish() -> void:
	_p("%d passed, %d failed" % [passes, fails])
	for n in ids:
		_send(n, "quit")
	await _wait(0.5)
	for pid in pids:
		if OS.is_process_running(pid):
			OS.kill(pid)
	quit(1 if fails > 0 else 0)


# ---------------------------------------------------------------- tests

var _one := -1        # one-time chest id (first visit)
var _per := -1        # per-player chest id (first visit)
var _pos_one := Vector3.ZERO
var _pos_per := Vector3.ZERO
var _first_seed := 0


func _test_level_basics(site: int) -> void:
	await _travel(site)
	_first_seed = main.level_seed
	var qa := await _query("Ana")
	_check(main.state == main.State.LEVEL and main.run_turn == 1, "entered a level: turn 1 (host)")
	_check(qa.get("turn", -1) == 1 and str(qa.get("hud", "")).begins_with("Turn 1"), "guest: turn 1 in the HUD line '%s'" % qa.get("hud", ""))
	_check(main._hud_label.text.begins_with("Turn 1"), "host HUD line '%s'" % main._hud_label.text)
	_check(not main._back_btn.visible and main._vote_btn.visible and main._vote_btn.text == "Vote to run away (V)",
		"level HUD: no retreat button, 'Vote to run away (V)' button")
	_check(qa.get("button_visible", false), "guest sees the vote button")
	# Esc never leaves the level (host and guest).
	_press(KEY_ESCAPE)
	_send("Ana", "key", [KEY_ESCAPE])
	await _wait(0.6)
	_check(main.state == main.State.LEVEL and main.run_turn == 1, "Esc on the host does not leave the level")
	qa = await _query("Ana")
	_check(qa.get("state", -1) == main.State.LEVEL, "Esc on a guest does not leave the level")
	# Two chests for the re-entry check: the host opens the one-time chest and claims the per-player one.
	var arena: Node = main.arena
	var c0: Vector3 = arena.room_center(0)
	_pos_one = arena.free_point_near(c0 + Vector3(-3, 0, -3), 11, 1.2)
	_pos_per = arena.free_point_near(c0 + Vector3(3, 0, -3), 12, 1.2)
	_one = main.loot.spawn_chest(_pos_one, "loot")
	_per = main.loot.spawn_chest(_pos_per, "challenge", true, [])
	await _wait(0.3)
	await _take_chest(_one, KEY_1)
	await _take_chest(_per, KEY_2)
	_check(main.loot.chest_info(_one).opened and 1 in main.loot.chest_info(_per).claimed, "host opened the chest and claimed the per-player chest")
	var mem: Dictionary = main.loot.remembered(main.loot.chest_key(_pos_one, "loot"))
	_check(mem.get("opened", false) and mem.get("turn", -1) == 1, "run memory has the opened chest (%s)" % str(mem))


func _test_fail_all_voted() -> void:
	var v := _vote()
	await _send("Ana", "call")
	var started := await _until(func() -> bool: return v._active, 3.0)
	_check(started and v._caller == ids.Ana and v._votes == {ids.Ana: true}, "Ana called a vote, counts as yes")
	await _settle()
	var qb := await _query("Bo")
	var text: String = qb.get("text", "")
	_p("Bo's window: " + text)
	_check(qb.get("active", false) and qb.get("visible", false), "Bo sees the vote window")
	_check(text.contains("Ana called a vote: run away from this level") and text.contains("F1  Yes  1") and text.contains("F2  No  0"),
		"window: caller, Yes 1 / No 0, keys")
	_check(text.contains("3:00") or text.contains("2:59") or text.contains("2:58"), "window shows the 180 s timer")
	_check(v.window().visible and v.window_text().contains("Ana called"), "host sees the window too")
	# One vote per player; a second call while running is refused.
	await _ask("Ana", "rawvote", [false])
	await _settle()
	_check(v._votes.size() == 1 and v._votes[ids.Ana] == true, "a second vote from Ana is refused by the host")
	await _ask("Bo", "call")
	await _settle()
	qb = await _query("Bo")
	_check(qb.get("refusals", 0) >= 1 and str(qb.get("toast", "")) == "A vote is already running", "calling during a vote: '%s'" % qb.get("toast", ""))
	# Host F2 (no), Bo clicks No: everyone voted, 1 yes / 2 no.
	_press(KEY_F2)
	await _settle()
	_check(v._votes.get(1, null) == false and v._active, "host pressed F2: voted no, still waiting for Bo")
	await _ask("Bo", "click", [false])
	var done := await _until(func() -> bool: return not v._active, 3.0)
	await _settle()
	qb = await _query("Bo")
	_check(done and v.last_outcome == "failed" and main.state == main.State.LEVEL, "everyone voted 1 yes / 2 no: failed at once, still in the level")
	_check(str(qb.get("result", "")).begins_with("Vote failed") and qb.get("visible", false) and str(qb.get("toast", "")).begins_with("Vote failed"),
		"Bo sees the result: '%s'" % qb.get("result", ""))


func _test_cooldown() -> void:
	var v := _vote()
	var t0 := Time.get_ticks_msec()
	await _ask("Bo", "call")
	await _settle()
	var qb := await _query("Bo")
	_check(not v._active and str(qb.get("toast", "")).begins_with("You can call another vote in"),
		"cooldown: Bo's call refused ('%s')" % qb.get("toast", ""))
	_check(str(qb.get("button", "")).contains(" s"), "cooldown shows on the HUD button: '%s'" % qb.get("button", ""))
	await _cooldown_over()
	var secs := (Time.get_ticks_msec() - t0) / 1000.0
	_check(secs >= 8.0 and secs <= 11.5, "cooldown lasted ~10 s (%.1f s after the refusal)" % secs)
	# Shorter windows for the rest of the test.
	v.vote_time = 3.0
	v.cooldown_time = 1.0


func _test_timeouts() -> void:
	var v := _vote()
	# 2 non-voters: discarded.
	_press(KEY_V)
	await _until(func() -> bool: return v._active, 2.0)
	_check(v._active and v._caller == 1, "host pressed V: vote called")
	await _until(func() -> bool: return not v._active, 5.0)
	var qa := await _query("Ana")
	_check(v.last_outcome == "discarded" and main.state == main.State.LEVEL, "time up with 2 non-voters: discarded")
	_check(str(qa.get("result", "")).contains("2 players did not vote"), "Ana sees '%s'" % qa.get("result", ""))
	await _cooldown_over()
	# 1 non-voter, 1 yes / 1 no: draw, discarded.
	main._vote_btn.pressed.emit()
	await _until(func() -> bool: return v._active, 2.0)
	_check(v._active and v._caller == 1, "HUD button calls a vote")
	await _ask("Ana", "key", [KEY_F2])
	await _settle()
	_check(v._active and v._votes.get(ids.Ana, null) == false, "Ana pressed F2; Bo silent, vote still open")
	await _until(func() -> bool: return not v._active, 5.0)
	_check(v.last_outcome == "draw" and main.state == main.State.LEVEL, "time up with 1 non-voter, 1 / 1: draw discarded")
	await _cooldown_over()
	# 1 non-voter, 2 yes: passes at timeout -> back to the map, site not cleared.
	var site: int = main.site_id
	await _ask("Bo", "call")
	await _until(func() -> bool: return v._active, 2.0)
	await _ask("Ana", "key", [KEY_F1])
	await _settle()
	_check(v._active and v._votes.size() == 2, "Bo called, Ana F1: 2 yes, host silent")
	var t0 := Time.get_ticks_msec()
	await _until(func() -> bool: return main.state == main.State.MAP, 5.0)
	_check(main.state == main.State.MAP and v.last_outcome == "passed", "time up with 1 non-voter, 2 yes / 0 no: passed (%.1f s)" % ((Time.get_ticks_msec() - t0) / 1000.0))
	_check(main.run_current == 0 and not (site in main.run_visited) and main.run_turn == 1, "ran away: site not cleared, turn still 1")
	_check(main._toast.text.begins_with("Vote passed"), "toast '%s'" % main._toast.text)
	await _settle()
	var qb := await _query("Bo")
	_check(qb.get("state", -1) == main.State.MAP and not qb.get("visible", true) and qb.get("map_turn", "") == "Turn 1", "Bo is on the map, window gone, 'Turn 1'")


func _test_reentry(site: int) -> void:
	await _travel(site)
	_check(main.state == main.State.LEVEL and main.run_turn == 2 and main.level_seed == _first_seed, "re-entered the level: turn 2, same site seed")
	var qa := await _query("Ana")
	_check(qa.get("turn", -1) == 2 and str(qa.get("hud", "")).begins_with("Turn 2"), "Ana: turn 2")
	_p("chests after re-entry before respawning ours: %d" % main.loot.chest_count())
	var one: int = main.loot.spawn_chest(_pos_one, "loot")
	var per: int = main.loot.spawn_chest(_pos_per, "challenge", true, [])
	await _wait(0.4)
	var me: Node3D = main.players.get_node("1")
	me.global_position = _pos_one + Vector3(0, 0, 1.6)
	await _wait(0.2)
	_check(main.loot.chest_info(one).opened and main.loot.prompt(me) == "" and main.loot.chest_info(one).lid.rotation.x < -1.0,
		"the opened chest spawns opened again (no prompt, lid open)")
	me.global_position = _pos_per + Vector3(0, 0, 1.6)
	await _wait(0.2)
	_check(main.loot.prompt(me) == "You already claimed this", "per-player chest: host already claimed ('%s')" % main.loot.prompt(me))
	var offers: int = main.loot.offers_received
	main.loot._request_open.rpc_id(1, per)
	await _wait(0.3)
	_check(main.loot.offers_received == offers, "host cannot claim it again")
	var ca: Variant = await _ask("Ana", "chest", [_pos_one])
	var cp: Variant = await _ask("Ana", "chest", [_pos_per])
	_check(ca is Dictionary and ca.get("opened", false) and ca.get("prompt", "x") == "", "Ana sees the chest opened")
	_check(cp is Dictionary and cp.get("prompt", "") == "[E]  Claim your reward" and 1 in cp.get("claimed", []),
		"Ana can still claim the per-player chest ('%s')" % (cp.get("prompt", "") if cp is Dictionary else ""))
	# A chest that was not opened before spawns closed.
	var fresh: int = main.loot.spawn_chest(main.arena.free_point_near(main.arena.room_center(0) + Vector3(0, 0, 4), 13, 1.2), "secret")
	await _wait(0.2)
	_check(not main.loot.chest_info(fresh).opened, "a chest never opened spawns closed")


func _test_all_yes() -> void:
	var v := _vote()
	await _cooldown_over()
	await _ask("Ana", "call")
	await _until(func() -> bool: return v._active, 2.0)
	v.yes_button().pressed.emit()  # click
	await _settle()
	_check(v._active and v._votes.get(1, null) == true, "host clicked Yes")
	await _ask("Bo", "key", [KEY_F1])
	var ok := await _until(func() -> bool: return main.state == main.State.MAP, 3.0)
	_check(ok and v.last_outcome == "passed" and main.run_turn == 2, "everyone voted yes: passed at once, back on the map (turn 2)")


func _test_late_join_disconnect(site: int) -> void:
	var v := _vote()
	v.vote_time = 60.0  # Bo needs a few seconds to come back
	await _travel(site)
	_check(main.run_turn == 3, "third visit: turn 3")
	var old_bo: int = ids.Bo
	_send("Bo", "rejoin", [4.0])
	var gone := await _until(func() -> bool: return not main.lobby.has(old_bo) and main.players.get_node_or_null(str(old_bo)) == null, 6.0)
	_check(gone, "Bo disconnected")
	ids.erase("Bo")
	await _ask("Ana", "call")
	await _until(func() -> bool: return v._active, 2.0)
	_check(v._active and v.voters().size() == 2, "Ana called with 2 voters")
	var back := await _until(func() -> bool:
		for id in main.lobby:
			if main.lobby[id].name == "Bo" and main.players.get_node_or_null(str(id)) != null:
				return true
		return false, 15.0)
	_refresh_ids()
	_check(back and ids.has("Bo") and ids.Bo != old_bo, "Bo rejoined mid-vote as peer %d" % ids.get("Bo", 0))
	await _wait(1.0)
	var qb := await _query("Bo")
	_check(qb.get("active", false) and qb.get("visible", false) and str(qb.get("text", "")).contains("Ana called a vote")
		and qb.get("yes", 0) == 1 and str(qb.get("text", "")).contains("1 of 3 voted"), "late joiner sees the running vote: %s" % qb.get("text", ""))
	_check(v.voters().size() == 3, "the late joiner is a voter")
	_press(KEY_F1)
	await _settle()
	_check(v._active and v._votes.size() == 2, "host F1: 2 of 3 voted, still open")
	_send("Bo", "leave")
	var ok := await _until(func() -> bool: return main.state == main.State.MAP, 6.0)
	_check(ok and v.last_outcome == "passed", "Bo disconnected: the voter set shrank, everyone left voted yes: passed")
	ids.erase("Bo")
	v.vote_time = 3.0


func _test_clears_on_leave(site: int) -> void:
	var v := _vote()
	await _cooldown_over()
	await _travel(site)
	_check(main.run_turn == 4 and main.state == main.State.LEVEL, "fourth visit: turn 4")
	await _ask("Ana", "call")
	await _until(func() -> bool: return v._active, 2.0)
	main._retreat()  # e.g. a party wipe
	await _until(func() -> bool: return main.state == main.State.MAP, 2.0)
	await _settle()
	var qa := await _query("Ana")
	_check(not v._active and not v.active and not v.window().visible, "leaving the level clears the vote (host)")
	_check(not qa.get("active", true) and not qa.get("visible", true), "leaving the level clears the vote (Ana)")


func _test_non_combat(site: int) -> void:
	if site < 0:  # none next to the start: stand on a site that has one next to it
		var map: Dictionary = main._map_ui.map
		for n in map.nodes:
			for id in WORLD_MAP.reachable(map, n.id, [0, n.id]):
				if site < 0 and WORLD_MAP.level_kind(map.nodes[id].type) < 0:
					site = id
					main.run_current = n.id
					main.run_visited = [0, n.id]
	if site < 0:
		_p("no non-combat site on the map, skipped")
		return
	var t: int = main.run_turn
	main._travel(site)
	await _wait(1.0)
	var qa := await _query("Ana")
	_check(main.state == main.State.MAP and main.run_turn == t + 1 and main.run_current == site, "non-combat site costs a turn too (turn %d)" % main.run_turn)
	_check(qa.get("map_turn", "") == "Turn %d" % (t + 1), "Ana's map shows '%s'" % qa.get("map_turn", ""))


func _test_solo() -> void:
	var v := _vote()
	_send("Ana", "leave")
	var gone := await _until(func() -> bool: return main.lobby.size() == 1, 6.0)
	ids.clear()
	_check(gone, "Ana left: solo")
	var next: Array = WORLD_MAP.reachable(main._map_ui.map, main.run_current, main.run_visited)
	var site := -1
	for id in next:
		var tp: int = main._map_ui.map.nodes[id].type
		if WORLD_MAP.level_kind(tp) >= 0 and tp != WORLD_MAP.Site.MYSTERY:
			site = id
	if site < 0:
		_p("no combat site for the solo test, skipped")
		return
	await _cooldown_over()
	await _travel(site)
	var turn: int = main.run_turn
	_check(main.state == main.State.LEVEL, "solo in a level (turn %d)" % turn)
	_press(KEY_V)
	var ok := await _until(func() -> bool: return main.state == main.State.MAP, 2.0)
	_check(ok and v.last_outcome == "passed" and main.run_turn == turn, "solo: calling the vote passes at once")


func _test_new_run() -> void:
	_check(not main.loot._memory.is_empty(), "run memory kept across levels and the map")
	main._start_campaign()
	await _wait(0.5)
	_check(main.run_turn == 0 and main.loot._memory.is_empty(), "a new run: turn 0, run memory wiped")
	main.loot._memory["x"] = {"opened": true, "claimed": [], "turn": 0}
	main._back_to_lobby()
	await _wait(0.5)
	_check(main.state == main.State.LOBBY and main.loot._memory.is_empty(), "the lobby wipes the run memory")


# ---------------------------------------------------------------- screenshots

func _shots(out: String) -> void:
	DirAccess.make_dir_recursive_absolute(out)
	change_scene_to_file("res://scenes/main.tscn")
	await _wait(0.5)
	main = current_scene
	root.get_node("Net").host_game("Host")
	await _wait(0.3)
	var pick := _pick_seed()
	main._start_campaign()
	main.run_seed = pick[0]
	main._open_map()
	await _wait(0.3)
	main._travel(pick[1])
	await _wait(0.6)
	main.run_turn = 3
	var me: Node3D = main.players.get_node("1")
	main.cam._snap(me.global_position)
	await _wait(2.0)
	# A running vote as a 4-player party would see it (names are placeholders, injected on this peer only).
	main.lobby_names = {1: "Host"}
	main.vote._sync({"active": true, "caller": "Ana", "votes": {1: true, 2: true, 3: false}, "left": 161.0,
		"voters": 4, "cooldown": 0.0, "result": ""})
	await _wait(0.5)
	await _shot(out, "vote_window")
	main.vote._sync({"active": false, "caller": "", "votes": {1: true, 2: true, 3: false, 4: false}, "left": 0.0,
		"voters": 4, "cooldown": 10.0, "result": "Vote tied (Yes 2 · No 2): discarded"})
	await _wait(0.3)
	await _shot(out, "vote_result")
	main.vote.reset()
	main._retreat()
	await _wait(1.0)
	await _shot(out, "map_turn")
	quit()


func _shot(out: String, name: String) -> void:
	await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("%s/%s.png" % [out, name])
	_p("shot %s/%s.png" % [out, name])
