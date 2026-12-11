extends Node
## Server owns the balance, sabotage targets, and effect timers.

const LEVEL := preload("res://scripts/level_gen.gd")
const UI := preload("res://scripts/imposter_ui.gd")
const FX := preload("res://scripts/combat_fx.gd")
const RED := Color("c42e37")
const TRAP_COST := 2
const LIGHTS_COST := 3
const BERSERK_COST := 10
const CLAW_RANGE := 3.3
const CLAW_ARC_DOT := 0.2
const TAIL_RANGE := 6.5
const CONSUME_RANGE := 2.6
const CURSES := ["black_heart", "blunted_fang", "blood_veil"]
const TRAPS := ["Random TP", "Curse", "Isolation"]

var main: Node
var points := 0
var traps := {}
var demon_peer := -1
var demon_time := 0.0
var blackout_time := 0.0
var _blackout := false
var _isolations := {}
var _consumed_players := {}
var _strike_ready := [0, 0]
var _ui: CanvasLayer


func _ready() -> void:
	_ui = UI.new()
	_ui.system = self
	add_child(_ui)


func reset(new_run: bool) -> void:
	if new_run:
		points = 0
	traps.clear()
	_isolations.clear()
	_consumed_players.clear()
	_strike_ready = [0, 0]
	_public_state(-1, 0.0, 0.0)
	_ui.clear()


func is_berserk(peer: int) -> bool:
	return peer > 0 and peer == demon_peer


func lights_out() -> bool:
	return _blackout


func has_consumed_player(peer: int) -> bool:
	return _consumed_players.has(peer)


func sync_to(peer: int) -> void:
	_public_state.rpc_id(peer, demon_peer, demon_time, blackout_time)
	if peer == main.spy_peer:
		_private_state.rpc_id(peer, points, traps)


func _sync_spy() -> void:
	var spy: int = main.spy_peer
	if spy == 1:
		_private_state(points, traps)
	elif spy in multiplayer.get_peers():
		_private_state.rpc_id(spy, points, traps)


@rpc("authority", "call_local", "reliable")
func _private_state(balance: int, armed: Dictionary) -> void:
	points = balance
	traps = armed.duplicate(true)


@rpc("authority", "call_local", "reliable")
func _public_state(demon: int, berserk: float, blackout: float) -> void:
	demon_peer = demon
	demon_time = berserk
	blackout_time = blackout
	if _blackout != (blackout > 0.0):
		_blackout = blackout > 0.0
		main.arena.set_lights_out(_blackout)
		main.rooms._update_lanterns(main.state == main.State.LEVEL)


func _process(delta: float) -> void:
	demon_time = maxf(0.0, demon_time - delta)
	blackout_time = maxf(0.0, blackout_time - delta)
	if main.state != main.State.LEVEL or not multiplayer.has_multiplayer_peer() or not multiplayer.is_server():
		return
	var demon: Node3D = _player(demon_peer)
	if (demon_peer > 0 and (demon_time <= 0.0 or not is_instance_valid(demon) or demon.is_dead() or demon_peer != main.spy_peer)) or (_blackout and blackout_time <= 0.0):
		var keep_demon: bool = demon_time > 0.0 and is_instance_valid(demon) and not demon.is_dead() and demon_peer == main.spy_peer
		_public_state.rpc(demon_peer if keep_demon else -1, demon_time if keep_demon else 0.0, blackout_time)
	for room in _isolations.keys():
		_isolations[room] -= delta
		if _isolations[room] <= 0.0:
			_isolations.erase(room)
			main.challenge._set_sealed.rpc(room, false, [])
	for peer in _consumed_players.keys():
		var p: Node3D = _player(peer)
		if not is_instance_valid(p) or (p.down_state == p.Down.UP and Time.get_ticks_msec() >= _consumed_players[peer]):
			_consumed_players.erase(peer)


func _player(peer: int) -> Node3D:
	return main.players.get_node_or_null(str(peer))


func _sender() -> int:
	var peer := multiplayer.get_remote_sender_id()
	return peer if peer > 0 else 1


func _acting_spy() -> Node3D:
	if not multiplayer.is_server() or _sender() != main.spy_peer:
		return null
	var p := _player(main.spy_peer)
	return p if _can_act(p) else null


func local_spy_view() -> bool:
	return main.my_role == "spy" and main.state == main.State.LEVEL and main.lobby_mode == "spy" and main._intro_token == 0


func _can_act(p: Node3D) -> bool:
	return main.state == main.State.LEVEL and main.lobby_mode == "spy" and main._intro_token == 0 \
		and is_instance_valid(p) and not p.is_dead()


func prompt(me: Node3D) -> String:
	return "[%s]  Consume corpse" % Inputs.action_text("interact") if local_spy_view() and _can_act(me) and _nearest_corpse(me) != null else ""


func interact(_me: Node3D) -> void:
	request_consume.rpc_id(1)


func _message(peer: int, message: String) -> void:
	if peer == 1:
		_notice(message)
	else:
		_notice.rpc_id(peer, message)


@rpc("authority", "call_remote", "reliable")
func _notice(message: String) -> void:
	_ui.notice(message)


@rpc("any_peer", "call_local", "reliable")
func request_consume() -> void:
	var spy := _acting_spy()
	if not spy:
		return
	var corpse := _nearest_corpse(spy)
	if not corpse:
		_message(main.spy_peer, "No corpse within reach")
		return
	var player_corpse := corpse.is_in_group("players")
	var gained := 2 if player_corpse or corpse.is_elite() or corpse.kind == corpse.CHAMPION else 1
	if player_corpse:
		var peer: int = corpse.name.to_int()
		_consumed_players[peer] = Time.get_ticks_msec() + 1000
		_consume_player.rpc_id(peer, peer)
	else:
		corpse.consumed = true
	points += gained
	_sync_spy()
	_message(main.spy_peer, "+%d Evil Point%s" % [gained, "s" if gained > 1 else ""])
	_demon_fx.rpc(corpse.global_position, 1.3)


func _nearest_corpse(spy: Node3D) -> Node3D:
	var best := CONSUME_RANGE
	var corpse: Node3D
	var room: int = main.arena.room_at(spy.global_position)
	for e in main.enemies.get_children():
		if not e.is_dying() or e.consumed or main.arena.room_at(e.global_position) != room:
			continue
		var distance: float = spy.global_position.distance_to(e.global_position)
		if distance < best:
			best = distance
			corpse = e
	for p in main.players.get_children():
		var peer: int = p.name.to_int()
		if not p.is_dead() or p.is_skeleton() or _consumed_players.has(peer) or main.revive._pending.get(peer, 0) > Time.get_ticks_msec():
			continue
		if main.arena.room_at(p.global_position) != room:
			continue
		var distance: float = spy.global_position.distance_to(p.global_position)
		if distance < best:
			best = distance
			corpse = p
	return corpse


@rpc("authority", "call_local", "reliable")
func _consume_player(peer: int) -> void:
	var p := _player(peer)
	if p and p.is_multiplayer_authority() and p.is_dead():
		p.down_state = p.Down.SKELETON


@rpc("any_peer", "call_local", "reliable")
func request_action(action: String, room: int, extra: int) -> void:
	if not _acting_spy() or extra < 0:
		return
	var price := action_cost(action)
	if price < 0:
		return
	if points < price or extra > points - price:
		_message(main.spy_peer, "Not enough Evil Points")
		return
	match action:
		"Lights Out":
			if lights_out():
				_message(main.spy_peer, "Lights Out is already active")
				return
			_public_state.rpc(demon_peer, demon_time, action_duration(action, extra))
		"Demon Berserk":
			if is_berserk(main.spy_peer):
				_message(main.spy_peer, "Demon Berserk is already active")
				return
			_public_state.rpc(main.spy_peer, action_duration(action, extra), blackout_time)
		_:
			var chunks: Array = main.level_layout.chunks
			if room < 0 or room >= chunks.size() or traps.has(room) or not _can_arm(room):
				_message(main.spy_peer, "This area cannot take a chest trap")
				return
			if action == "Random TP" and _destinations(room).is_empty():
				_message(main.spy_peer, "No valid teleport destination from this area")
				return
			traps[room] = {"action": action, "extra": extra}
	points -= price + extra
	_sync_spy()
	_action_confirmed.rpc_id(main.spy_peer, action)


@rpc("authority", "call_local", "reliable")
func _action_confirmed(action: String) -> void:
	if action in TRAPS:
		main.rooms.minimap.close_trap_options()
	else:
		main._ability_hud.close_cast_options()
	_ui.notice("%s %s" % [action_label(action), "armed" if action in TRAPS else "activated"])


func action_cost(action: String) -> int:
	match action:
		"Lights Out": return LIGHTS_COST
		"Demon Berserk": return BERSERK_COST
	return TRAP_COST if action in TRAPS else -1


func action_duration(action: String, extra: int) -> float:
	return 30.0 + 10.0 * extra if action == "Demon Berserk" else 10.0 + 5.0 * extra


func action_label(action: String) -> String:
	return "Lockout" if action == "Isolation" else action


func action_icon(action: String) -> String:
	return {"Random TP": "warp", "Curse": "curse", "Isolation": "lockout",
		"Lights Out": "lights_out", "Demon Berserk": "berserk"}.get(action, "")


func action_active(action: String) -> bool:
	return lights_out() if action == "Lights Out" else action == "Demon Berserk" and demon_peer > 0


func _can_arm(room: int) -> bool:
	if not main.rooms.is_cleared(room):
		return true
	for chest in main.loot._chests.values():
		if chest.get("room", -1) != room:
			continue
		if not chest.per_player and not chest.opened:
			return true
		if chest.per_player and main.players.get_children().any(
				func(p: Node) -> bool: return p.name.to_int() not in chest.claimed and (chest.allowed.is_empty() or p.name.to_int() in chest.allowed)):
			return true
	return false


func trigger_chest(chest: Dictionary, opener: int) -> void:
	var room: int = chest.get("room", -1)
	if main.lobby_mode != "spy" or not traps.has(room):
		return
	var trap: Dictionary = traps[room]
	traps.erase(room)
	var applied := true
	match trap.action:
		"Random TP":
			applied = _teleport_party(chest, opener, trap.extra)
		"Curse":
			var curses := []
			for i in 1 + int(trap.extra):
				curses.append(CURSES.pick_random())
			_apply_curses.rpc_id(opener, curses)
		"Isolation":
			applied = _isolate(room, trap.extra)
	if not applied:
		points += TRAP_COST + int(trap.extra)
		if _player(main.spy_peer) != null:
			_message(main.spy_peer, "%s could not trigger. Evil Points refunded." % trap.action)
	_sync_spy()


func _destinations(room: int) -> Array[Vector3]:
	var destinations: Array[Vector3] = []
	var distances := LEVEL.graph_distances(main.level_layout, room)
	for c in main.level_layout.chunks:
		if distances.get(c.id, -1) >= 2 and c.role not in LEVEL.BOSS_ROLES and not main.challenge.is_sealed(c.id):
			for spot: Vector3 in main.arena.room_spawn_points(c.id, [], 0.0):
				if main.arena.room_at(spot) == c.id:
					destinations.append(spot)
	return destinations


func _teleport_party(chest: Dictionary, opener: int, extra: int) -> bool:
	var next := _destinations(chest.room)
	var first := _player(opener)
	if next.is_empty() or not first:
		return false
	var others: Array = main.players.get_children().filter(func(p: Node3D) -> bool:
		return p != first and p.name.to_int() != main.spy_peer and not p.is_dead() and not main.challenge.is_sealed(main.arena.room_at(p.global_position)))
	others.sort_custom(func(a: Node3D, b: Node3D) -> bool:
		return a.global_position.distance_squared_to(chest.pos) < b.global_position.distance_squared_to(chest.pos))
	for p in [first] + others.slice(0, extra):
		if next.is_empty():
			break
		var index := randi_range(0, next.size() - 1)
		_teleport.rpc_id(p.name.to_int(), p.name.to_int(), next[index])
		next.remove_at(index)
	return true


@rpc("authority", "call_local", "reliable")
func _teleport(peer: int, destination: Vector3) -> void:
	var p := _player(peer)
	if p and p.is_multiplayer_authority() and not p.is_dead():
		p.velocity = Vector3.ZERO
		if p._dash_t > 0.0:
			p._end_dash()
		p._dodge_t = 0.0
		p.global_position = destination
		_notice("A trapped chest teleported you")


@rpc("authority", "call_local", "reliable")
func _apply_curses(ids: Array) -> void:
	for id in ids:
		Progress.apply_card({"type": "relic", "id": id})
	_notice("A trapped chest cursed you")


@rpc("authority", "call_local", "reliable")
func cleanse() -> void:
	Progress.clear_curses()
	_notice("Purifying Heart removed your curses")


func _isolate(room: int, extra: int) -> bool:
	if main.challenge.is_sealed(room):
		return false
	var inside := []
	var positions := []
	for p in main.players.get_children():
		if main.arena.room_at(p.global_position) == room:
			inside.append(p.name.to_int())
			positions.append(p.global_position)
	_isolations[room] = action_duration("Isolation", extra)
	main.challenge._set_sealed.rpc(room, true, inside)
	var c: Dictionary = main.level_layout.chunks[room]
	var rank := maxi(2, roundi(main.rooms.budget_for(c) / 4.0))
	main.rooms.spawn_chunk(c, positions, (rank + extra) * 2, room)
	for peer in inside:
		_message(peer, "A trapped chest sealed the room")
	return true


@rpc("any_peer", "call_local", "reliable")
func request_demon_strike(tail_whip: bool, direction: Vector3) -> void:
	var spy := _acting_spy()
	if not spy or not is_berserk(main.spy_peer) or not direction.is_finite():
		return
	var kind := int(tail_whip)
	var now := Time.get_ticks_msec()
	if now < _strike_ready[kind]:
		return
	_strike_ready[kind] = now + (4000 if tail_whip else 550)
	var peer: int = main.spy_peer
	var run: int = main._level_run
	_play_demon_attack.rpc(peer, tail_whip)
	await get_tree().create_timer(0.24 if tail_whip else 0.15).timeout
	if not is_instance_valid(spy) or spy.is_dead() or peer != main.spy_peer or not is_berserk(peer) or run != main._level_run:
		return
	var radius := TAIL_RANGE if tail_whip else CLAW_RANGE
	var min_dot := -1.0 if tail_whip else CLAW_ARC_DOT
	var facing := Vector3(direction.x, 0.0, direction.z).normalized()
	var damage := roundi(50.0 * spy.demon_damage_mult if tail_whip else 38.0 * spy.demon_claw_mult)
	var eye := spy.global_position + Vector3.UP
	var space := spy.get_world_3d().direct_space_state
	for target in main.combat_targets(peer):
		var offset: Vector3 = target.global_position - spy.global_position
		offset.y = 0.0
		if offset.length_squared() > radius * radius or (not offset.is_zero_approx() and facing.dot(offset.normalized()) < min_dot):
			continue
		var ray := PhysicsRayQueryParameters3D.create(eye, eye + offset, main.arena.VISION_BLOCKER_LAYER)
		if offset.is_zero_approx() or space.intersect_ray(ray).is_empty():
			main.combat_hit(target, damage, peer)
	_demon_sweep.rpc(spy.global_position, atan2(facing.x, facing.z), radius, min_dot)


@rpc("authority", "call_local", "reliable")
func _play_demon_attack(peer: int, tail_whip: bool) -> void:
	var demon := _player(peer)
	if demon and not demon.is_multiplayer_authority():
		demon.play_demon_attack(tail_whip)


@rpc("authority", "call_local", "reliable")
func _demon_sweep(pos: Vector3, yaw: float, radius: float, min_dot: float) -> void:
	if not main.hero_vision.can_see(pos):
		return
	var zone := FX.make_zone(main, radius, min_dot, 0.0, Color(RED, 0.19))
	zone.global_position = pos + Vector3.UP * 0.05
	zone.rotation.y = yaw
	zone.material_override.no_depth_test = false
	zone.visible = true
	var fade := zone.create_tween()
	fade.tween_property(zone.material_override, "albedo_color:a", 0.0, 0.27)
	fade.tween_callback(zone.queue_free)


@rpc("authority", "call_local", "reliable")
func _demon_fx(pos: Vector3, size: float) -> void:
	if main.hero_vision.can_see(pos):
		FX.burst(main, main.to_local(pos) + Vector3.UP * 0.45, RED, size, 0.5)
