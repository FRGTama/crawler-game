extends SceneTree
## Loot checks (chests, reward cards, relics). Prints "[loot] PASS/FAIL ..." lines.
##   godot --headless -s res://tools/loot_test.gd -- --port=N            roll distributions + host-only chest test
##   godot --headless -s res://tools/loot_test.gd -- --serve --port=N    host a level with chests for a guest
##   godot --headless -s res://tools/loot_test.gd -- --guest --port=N    join it, claim chests from the guest
##   xvfb-run godot -s res://tools/loot_test.gd -- --port=N --shots=/tmp/loot_shots   also save screenshots
## (The --serve host spawns two chests before the guest joins, so the guest also checks the late-join sync.)

const R := preload("res://scripts/rewards.gd")
const WORLD_MAP := preload("res://scripts/world_map.gd")

var main: Node
var loot: Node
var fails := 0
var passes := 0
var shots := ""


func _shot(name: String) -> void:
	if shots == "" or DisplayServer.get_name() == "headless":
		return
	await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("%s/%s.png" % [shots, name])
	_p("shot %s/%s.png" % [shots, name])


func _initialize() -> void:
	_run.call_deferred()


func _p(s: String) -> void:
	print("[loot] ", s)


func _check(ok: bool, what: String) -> void:
	if ok:
		passes += 1
		print("[loot] PASS ", what)
	else:
		fails += 1
		print("[loot] FAIL ", what)


func _wait(t: float) -> void:
	await create_timer(t).timeout


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	for a in args:
		if a.begins_with("--shots="):
			shots = a.get_slice("=", 1)
			DirAccess.make_dir_recursive_absolute(shots)
	if "--serve" in args:
		await _serve()
	elif "--guest" in args:
		await _guest()
	else:
		_distribution(4000)
		await _host_test()
	_p("done, %d passed, %d failures" % [passes, fails])
	quit(1 if fails > 0 else 0)


# ---------------------------------------------------------------- roll tables

func _distribution(n: int) -> void:
	var counts := {}
	for t in R.Tier.values():
		counts[t] = R.relics_of_tier(t).size()
	_p("relics per tier: C %d, R %d, U %d, M %d, L %d" % [counts[0], counts[1], counts[2], counts[3], counts[4]])
	_check(counts[0] >= 4 and counts[1] >= 4 and counts[2] >= 2 and counts[3] >= 2 and counts[4] == 1, "relic counts per tier")
	_check(R.RELICS.has("phoenix_feather") and R.RELICS.phoenix_feather.tier == R.Tier.UNIQUE
		and R.RELICS.phoenix_feather.get("revive", false), "phoenix_feather is a Unique revive relic")
	_check(R.RELICS.crown_of_valdren.tier == R.Tier.LEGENDARY, "crown_of_valdren is the Legendary")
	for source in R.SOURCES:
		var types := {}
		var tiers := [0, 0, 0, 0, 0]
		var ranks := [0, 0, 0, 0]
		var relic_ids := {}
		var dupes := 0
		var short := 0
		var missing_guarantee := 0
		for i in n:
			var rng := RandomNumberGenerator.new()
			rng.seed = hash([source, i])
			var cards := R.roll(rng, source, i % 3)
			if cards.size() != 3:
				short += 1
			var seen := {}
			var has_tier := {}
			for c in cards:
				var key: String = c.type + ":" + c.id
				if seen.has(key):
					dupes += 1
				seen[key] = true
				types[c.type] = types.get(c.type, 0) + 1
				if c.type == "relic":
					var t: int = R.RELICS[c.id].tier
					tiers[t] += 1
					has_tier[t] = true
					relic_ids[c.id] = true
				elif c.type == "stat":
					ranks[c.amount] += 1
			if R.SOURCES[source].has("guarantee") and not has_tier.has(R.SOURCES[source].guarantee):
				missing_guarantee += 1
		var relics := maxi(1, tiers.reduce(func(a, b): return a + b, 0))
		_p("%-9s types gold %d xp %d stat %d relic %d | relic tiers C %.1f%% R %.1f%% U %.1f%% M %.1f%% L %.1f%% | stat ranks I %d II %d III %d | %d different relics" % [
			source, types.get("gold", 0), types.get("xp", 0), types.get("stat", 0), types.get("relic", 0),
			100.0 * tiers[0] / relics, 100.0 * tiers[1] / relics, 100.0 * tiers[2] / relics, 100.0 * tiers[3] / relics,
			100.0 * tiers[4] / relics, ranks[1], ranks[2], ranks[3], relic_ids.size()])
		_check(dupes == 0 and short == 0, "%s: always 3 different cards" % source)
		_check(missing_guarantee == 0, "%s: guaranteed relic tier always offered" % source)
		if source != "boss":
			_check(tiers[R.Tier.LEGENDARY] == 0, "%s: no Legendary" % source)
		if not (source in ["miniboss", "elite", "boss"]):
			_check(tiers[R.Tier.MYTHICAL] == 0, "%s: no Mythical" % source)
		if source == "elite":
			_check(tiers[R.Tier.MYTHICAL] > 0 and tiers[R.Tier.MYTHICAL] < relics * 0.05, "elite: Mythical is rare (%d of %d relic cards)" % [tiers[R.Tier.MYTHICAL], relics])
	# Random relic within the tier, deterministic from the rng.
	var a := RandomNumberGenerator.new()
	a.seed = 1234
	var b := RandomNumberGenerator.new()
	b.seed = 1234
	_check(str(R.roll(a, "secret", 1)) == str(R.roll(b, "secret", 1)), "same seed, same offer")
	var commons := {}
	for i in 200:
		var r := RandomNumberGenerator.new()
		r.seed = i
		commons[R._relic_of_tier(r, R.Tier.COMMON)] = true
	_check(commons.size() == R.relics_of_tier(R.Tier.COMMON).size(), "relic picks spread over the whole tier")


# ---------------------------------------------------------------- host-only chest test

func _start_level(host_name := "Host") -> void:
	change_scene_to_file("res://scenes/main.tscn")
	await _wait(0.5)
	main = current_scene
	loot = main.loot
	root.get_node("Progress").reset()
	root.get_node("Net").host_game(host_name)
	await _wait(0.3)
	main._start_campaign()
	main._travel(WORLD_MAP.reachable(main._map_ui.map, 0, [0])[0])
	await _wait(1.0)


func _me() -> Node3D:
	return main.players.get_node_or_null(str(main.multiplayer.get_unique_id()))


func _stand_at(chest_id: int) -> void:
	var me := _me()
	me.global_position = loot.chest_info(chest_id).pos + Vector3(0, 0, 1.6)
	await _wait(0.3)


func _press(key: Key) -> void:
	var ev := InputEventKey.new()
	ev.keycode = key
	ev.physical_keycode = key
	ev.pressed = true
	root.push_input(ev)
	var up := ev.duplicate()
	up.pressed = false
	root.push_input(up)


func _progress_snapshot() -> Dictionary:
	var P = root.get_node("Progress")
	return {"gold": P.gold, "xp": P.xp + 1000 * P.level, "stats": P.stat_cards.size(), "relics": P.relics.size()}


## Open (or claim) chest `id` through the real interact path, pick card `key`, check Progress changed.
func _open_and_pick(id: int, key: Key, label: String) -> void:
	await _stand_at(id)
	var me := _me()
	var offers0: int = loot.offers_received
	var before := _progress_snapshot()
	loot.interact(me)
	for i in 30:
		await _wait(0.1)
		if loot.is_ui_open():
			break
	_check(loot.offers_received == offers0 + 1, "%s: host sent 3 cards" % label)
	_check(loot.is_ui_open() and main.ui_blockers.has("cards") and main.ui_open, "%s: card picker registers its input context" % label)
	var cards: Array = loot.card_ui().cards.duplicate() if loot.card_ui() else []
	await _shot(label.replace(" ", "_") + "_cards")
	_check(cards.size() == 3, "%s: picker shows 3 cards %s" % [label, cards.map(func(c): return R.card_title(c))])
	if label == "one-time chest":
		var ui: Control = loot.card_ui()
		_check(ui._toggle.get_global_rect().position.y >= ui._row.get_global_rect().end.y,
			"the minimize button sits below the three reward cards")
		ui._toggle.pressed.emit()
		await _wait(0.15)
		_check(ui.minimized and not main.ui_blockers.has("cards") and ui.cards == cards,
			"a chest choice stays minimized and preserves its offer")
		ui._toggle.pressed.emit()
		await process_frame
		_check(loot.is_ui_open() and main.ui_blockers.has("cards"), "the blue button restores the chest choice")
	_press(key)
	await _wait(0.2)
	_check(not loot.is_ui_open() or loot._presenting_level, "%s: chest selection completed after key %s" % [label, OS.get_keycode_string(key)])
	if cards.size() == 3:
		var card: Dictionary = cards[key - KEY_1]
		var after := _progress_snapshot()
		var ok := false
		match card.type:
			"gold":
				ok = after.gold == before.gold + card.amount
			"xp":
				ok = after.xp > before.xp
			"stat":
				ok = after.stats == before.stats + card.amount
			"relic":
				ok = after.relics == before.relics + 1
		_check(ok, "%s: Progress got %s (%s)" % [label, R.card_title(card), card.type])
	await _pick_pending_stats()


func _pick_pending_stats() -> void:
	while loot.is_ui_open() and loot._presenting_level:
		_press(KEY_1)
		await process_frame


func _level_rewards() -> void:
	var progress := root.get_node("Progress")
	var start_level: int = progress.level
	var start_points: int = progress.ability_points
	var start_rank: int = progress.skill_rank(&"ability")
	var xp: int = progress.xp_to_next(start_level) - progress.xp + progress.xp_to_next(start_level + 1)
	# A chest's XP reward crosses two thresholds. Each offer must survive until picked.
	loot._offer(-1, "loot", [{"type": "xp", "id": "xp", "amount": xp}])
	loot.card_ui().pick(0)
	await process_frame
	_check(progress.level == start_level + 2 and progress.ability_points == start_points + 2,
		"chest XP grants one ability point for each level crossed")
	_check(loot.is_ui_open() and loot._presenting_level, "level stats follow the chest choice")
	var first: Dictionary = progress.next_level_choice()
	var cards: Array = first.get("cards", [])
	var ids := {}
	for card: Dictionary in cards:
		if card.type == "stat" and R.STAT_CARDS.has(card.id):
			ids[card.id] = true
	_check(first.get("level") == start_level + 1 and ids.size() == 3, "level-up offers three different stat cards")
	await _shot("stat_choices")
	if cards.is_empty():
		return
	var player := _me()
	var position_before := player.global_position
	Input.action_press("move_up")
	await _wait(0.25)
	Input.action_release("move_up")
	_check(player.global_position.distance_to(position_before) > 0.2 and loot.is_ui_open(),
		"the player can walk while deciding on a level-up stat")
	loot.card_ui()._toggle.pressed.emit()
	_check(loot.card_ui().minimized and not loot.is_ui_open() and not main.ui_blockers.has("cards")
		and progress.next_level_choice() == first, "minimizing stats frees input and keeps the original choice")
	await _shot("stat_choices_minimized")
	var gold_before: int = progress.gold
	loot._offer(-1, "loot", [{"type": "gold", "id": "gold", "amount": 1}])
	var chest_visible: bool = loot.is_ui_open() and not loot._presenting_level
	loot.card_ui().pick(0)
	_check(chest_visible and progress.gold == gold_before + 1 and loot.card_ui().minimized,
		"chest rewards stay available while the stat choice is minimized")
	loot.card_ui()._toggle.pressed.emit()
	_check(loot.is_ui_open() and main.ui_blockers.has("cards") and loot.card_ui().cards == cards,
		"the center button reopens the same stat cards")
	var choice: Dictionary = cards.front()
	var delta: Dictionary = R.STAT_CARDS[choice.id].st
	var stat: String = delta.keys().front()
	var before: float = progress.stats().get(stat, 0.0)
	_press(KEY_1)
	await process_frame
	_check(is_equal_approx(progress.stats()[stat], before + delta[stat]), "a chosen stat applies immediately")
	_check(progress.next_level_choice().get("level") == start_level + 2, "the next earned choice opens in order")
	_check(progress.upgrade_skill(&"ability") and progress.skill_rank(&"ability") == start_rank + 1
		and progress.ability_points == start_points + 1, "spending a point upgrades the ability rank")
	main._retreat()
	await process_frame
	_check(not loot.is_ui_open() and not progress.next_level_choice().is_empty(), "travel hides the picker and preserves its offer")
	main._travel(WORLD_MAP.reachable(main._map_ui.map, main.run_current, main.run_visited)[0])
	await _wait(0.45)
	_check(loot.is_ui_open() and loot._presenting_level and progress.skill_rank(&"ability") == start_rank + 1,
		"re-entering a level restores the pending reward and retains the upgrade")
	await _pick_pending_stats()
	_check(progress.next_level_choice().is_empty() and not loot.is_ui_open(), "both level-up choices cleared after picking")
	main._back_to_lobby()
	await _wait(0.1)
	_check(progress.level == 1 and progress.ability_points == 0 and progress.skill_rank(&"ability") == 0
		and progress.stat_cards.is_empty(), "ending the run resets stats and ability progression")


func _host_test() -> void:
	await _start_level()
	var me := _me()
	_check(main.state == main.State.LEVEL and me != null, "hosting a level")
	if me == null:
		return
	var P = root.get_node("Progress")
	var base: Vector3 = me.global_position
	var arena: Node = main.arena
	var once: int = loot.spawn_chest(arena.free_point_near(base + Vector3(-4, 0, -4), 1, 1.2), "loot")
	var mine: int = loot.spawn_chest(arena.free_point_near(base + Vector3(4, 0, -4), 2, 1.2), "challenge", true, [])
	await _wait(0.2)
	_check(loot.get_node_or_null("Chest%d" % once) != null and loot.get_node_or_null("Chest%d" % mine) != null, "both test chests spawned alongside clear rewards")
	var gold_model: bool = loot.get_node("Chest%d" % mine).find_child("chest_gold_lid", true, false) != null
	_check(gold_model, "challenge chest uses the gold chest model")
	await _stand_at(once)
	await _shot("chest_closed")
	_check(loot.prompt(me) == "[E]  Open chest", "one-time prompt: '%s'" % loot.prompt(me))
	await _open_and_pick(once, KEY_1, "one-time chest")
	var lid: Node3D = loot.chest_info(once).lid
	await _wait(0.5)
	_check(loot.chest_info(once).opened and lid != null and lid.rotation.x < -1.0, "one-time chest opened, lid open")
	_check(loot.prompt(me) == "", "opened one-time chest: no prompt")
	await _shot("chest_opened")
	var refused0: int = loot.refused_count
	var offers0: int = loot.offers_received
	loot._request_open.rpc_id(1, once)
	await _wait(0.2)
	_check(loot.refused_count == refused0 + 1 and loot.offers_received == offers0, "second open refused by the host")

	await _stand_at(mine)
	_check(loot.prompt(me) == "[E]  Claim your reward", "per-player prompt: '%s'" % loot.prompt(me))
	await _open_and_pick(mine, KEY_3, "per-player chest")
	_check(loot.prompt(me) == "You already claimed this", "per-player after claim: '%s'" % loot.prompt(me))
	loot._request_open.rpc_id(1, mine)
	await _wait(0.2)
	_check(loot.refused_count == refused0 + 2, "second claim refused by the host")

	var other: int = loot.spawn_chest(arena.free_point_near(base + Vector3(0, 0, -6), 3, 1.2), "challenge", true, [999])
	await _wait(0.1)
	await _stand_at(other)
	_check(loot.prompt(me) == "Only the challengers can claim this", "not-allowed prompt")
	loot._request_open.rpc_id(1, other)
	await _wait(0.2)
	_check(loot.refused_count == refused0 + 3, "not-allowed claim refused")
	var far: int = loot.spawn_chest(base + Vector3(0, 0, 30), "loot")
	await _wait(0.1)
	me.global_position = base
	await _wait(0.2)
	loot._request_open.rpc_id(1, far)
	await _wait(0.2)
	_check(loot.refused_count == refused0 + 4 and not loot.chest_info(far).opened, "too-far open refused")

	# Room chests.
	var n0: int = loot.chest_count()
	var loot_rooms: Array = arena.rooms_with_role("loot")
	if not loot_rooms.is_empty():
		main.rooms._triggered[loot_rooms[0]] = true  # as if the party walked in and killed everything
		main.rooms.finish_room(loot_rooms[0])
		await _wait(0.2)
		var c: Dictionary = loot.chest_info(loot.chest_count() - 1)
		_check(loot.chest_count() == n0 + 1 and c.source == "loot" and c.pos.distance_to(arena.chest_spot(loot_rooms[0])) < 0.01,
			"cleared loot room spawns a loot chest at chest_spot")
	n0 = loot.chest_count()
	loot._on_room_cleared({"id": 0, "role": "hiddenboss"})
	loot._on_room_cleared({"id": 0, "role": "boss"})
	await _wait(0.2)
	_check(loot.chest_count() == n0 + 2 and loot.chest_info(n0).source == "boss" and loot.chest_info(n0 + 1).source == "miniboss"
		and not loot.chest_info(n0).per_player, "hidden boss -> boss chest, mini boss room -> miniboss chest (one-time)")

	# Relic effects: on-kill heal / mana and regen, applied to the local player node.
	P.relics.append_array(["vampire_fang", "siphon_ring"])
	P.changed.emit()
	await _wait(0.1)
	me.hp = 40
	me.mana = 0.0
	var e: Node3D = main.spawn_enemy(0, arena.free_point_near(base + Vector3(0, 0, -8), 5, 0.9))
	await _wait(0.2)
	e.apply_damage(99999, 1)
	await _wait(0.1)
	_check(me.hp == 46, "Vampire Fang: takedown healed 6 (hp %d)" % me.hp)
	_check(me.mana >= 12.0 and me.mana < 16.0, "Siphon Ring: takedown restored 12 mana (mana %.1f)" % me.mana)
	P.relics.append("troll_moss")
	P.changed.emit()
	me.hp = 40
	await _wait(1.05)
	var rate: float = P.relic_fx("regen_hp")
	_check(rate >= 1.5 and me.hp >= 40 + int(rate * 0.9) and me.hp <= 41 + int(rate * 1.3),
		"Troll Moss: regenerates (%.1f HP/s from relics, hp %d after 1 s)" % [rate, me.hp])

	# HUD
	await _wait(0.1)
	var hud: Control = loot.hud()
	_check(hud != null and hud.visible and P.relics.size() > 0, "loot HUD visible in the level")
	var text := ""
	for n in hud.find_children("*", "Label", true, false):
		text += n.text + " | "
	_p("HUD: " + text)
	await _shot("hud")
	_check(text.contains("Gold") and text.contains("Vampire Fang"), "HUD lists gold and relics")
	root.size = Vector2i(1600, 900)  # project window size (headless defaults to 64x64)
	await _wait(0.1)
	_p("main HUD rect %s, loot HUD rect %s, viewport %s" % [main._hud.get_global_rect(), hud.get_global_rect(), root.get_visible_rect().size])
	_check(main._hud.get_global_rect().intersects(hud.get_global_rect()) == false, "HUD does not overlap the main HUD")

	main._retreat()
	await _wait(0.5)
	_check(loot.chest_count() == 0 and not hud.visible, "retreat clears chests, HUD hidden on the map")
	main._travel(WORLD_MAP.reachable(main._map_ui.map, main.run_current, main.run_visited)[0])
	await _wait(0.45)
	await _pick_pending_stats()
	await _level_rewards()


# ---------------------------------------------------------------- host + guest

func _serve() -> void:
	await _start_level("Host")
	var me := _me()
	var base: Vector3 = main.arena.room_center(0)
	var once: int = loot.spawn_chest(main.arena.free_point_near(base + Vector3(-4, 0, -4), 1, 1.2), "secret")
	var shared: int = loot.spawn_chest(main.arena.free_point_near(base + Vector3(4, 0, -4), 2, 1.2), "challenge", true, [])
	_p("serving on port %d, chests %d (one-time) and %d (per-player) ready" % [root.get_node("Net").PORT, once, shared])
	var guest := 0
	for i in 300:
		await _wait(0.1)
		for p in main.players.get_children():
			if p.name.to_int() != 1:
				guest = p.name.to_int()
		if guest != 0:
			break
	_check(guest != 0, "a guest joined")
	if guest == 0:
		return
	await _wait(1.0)
	var only_guest: int = loot.spawn_chest(main.arena.free_point_near(base + Vector3(0, 0, -6), 3, 1.2), "challenge", true, [guest])
	_p("spawned guest-only chest %d" % only_guest)
	for i in 400:
		await _wait(0.1)
		if loot.chest_info(once).opened and guest in loot.chest_info(shared).claimed and guest in loot.chest_info(only_guest).claimed:
			break
		if main.players.get_node_or_null(str(guest)) == null:
			break
	_check(loot.chest_info(once).opened and loot.chest_info(once).claimed == [guest], "host: guest opened the one-time chest")
	_check(guest in loot.chest_info(shared).claimed, "host: guest claimed the per-player chest")
	_check(guest in loot.chest_info(only_guest).claimed, "host: guest claimed its own chest")
	# The host can still claim the shared per-player chest, but not the opened one-time chest.
	await _stand_at(once)
	_check(loot.prompt(me) == "", "host: one-time chest the guest opened has no prompt")
	await _open_and_pick(shared, KEY_2, "host claims shared per-player chest")
	_check(loot.chest_info(shared).claimed.size() == 2, "host: shared chest claimed by both")
	await _wait(2.0)  # let the guest finish its checks


func _guest() -> void:
	change_scene_to_file("res://scenes/main.tscn")
	await _wait(0.5)
	main = current_scene
	loot = main.loot
	root.get_node("Progress").reset()
	root.get_node("Net").join_game("127.0.0.1", "Guest")
	for i in 100:
		await _wait(0.1)
		if main.state == main.State.LEVEL and _me() != null and loot.chest_count() >= 2:
			break
	var me := _me()
	_check(me != null and main.state == main.State.LEVEL, "guest in the level")
	_check(loot.chest_count() >= 2, "late join: existing chests synced (%d)" % loot.chest_count())
	if me == null or loot.chest_count() < 2:
		return
	var once := -1
	var shared := -1
	var only_guest := -1
	for i in 50:
		for chest: Dictionary in loot._chests.values():
			if chest.source == "secret":
				once = chest.id
			elif chest.source == "challenge":
				if chest.allowed.is_empty():
					shared = chest.id
				elif main.multiplayer.get_unique_id() in chest.allowed:
					only_guest = chest.id
		if once >= 0 and shared >= 0 and only_guest >= 0:
			break
		await _wait(0.1)
	_check(once >= 0 and shared >= 0 and only_guest >= 0, "guest-only chest arrived by RPC alongside clear rewards")
	if once < 0 or shared < 0 or only_guest < 0:
		return
	await _stand_at(once)
	_check(loot.prompt(me) == "[E]  Open chest", "guest one-time prompt")
	await _open_and_pick(once, KEY_2, "guest one-time chest")
	await _wait(0.6)
	_check(loot.chest_info(once).opened and loot.chest_info(once).lid.rotation.x < -1.0, "guest sees the one-time lid open")
	var refused0: int = loot.refused_count
	loot._request_open.rpc_id(1, once)
	await _wait(0.4)
	_check(loot.refused_count == refused0 + 1, "guest: second open refused")
	await _stand_at(shared)
	_check(loot.prompt(me) == "[E]  Claim your reward", "guest per-player prompt")
	await _open_and_pick(shared, KEY_1, "guest per-player chest")
	_check(loot.prompt(me) == "You already claimed this", "guest: already claimed prompt")
	await _open_and_pick(only_guest, KEY_3, "guest-only chest")
	# The host claims the shared chest too; the guest's lid stays open, the label counts 2.
	for i in 80:
		await _wait(0.1)
		if loot.chest_info(shared).claimed.size() == 2:
			break
	_check(loot.chest_info(shared).claimed.size() == 2, "guest sees the host's claim (%s)" % loot.chest_info(shared).label.text.replace("\n", " "))
