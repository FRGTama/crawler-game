extends Node
## Host-only event lab. Debug builds enable it by default; release builds require -- --debug-tools
## on every peer. --no-debug-tools disables it even in the editor. No guest command RPC is exposed.
## Trap buttons simulate effects directly: they do not implement the future imposter trap-placement rules.

const STYLE := preload("res://scripts/menu_style.gd")
const PLAYER_EVENTS := ["heal", "damage", "down", "skeleton", "teleport", "xp", "feather"]
const RUN_STATES := [2, 3, 4]  # Main.State: PRACTICE, MAP, LEVEL

var main: Node
var enabled := false
var layer: CanvasLayer
var toggle_button: Button
var overlay: Control
var panel: PanelContainer
var target_picker: OptionButton
var area_picker: OptionButton
var info: Label
var feedback: Label
var buttons := {}
var last_message := "Choose a player, then an event."
var _roster: Array[int] = []
var _area_seed := -1
var _roles_overridden := false


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	enabled = (OS.is_debug_build() or "--debug-tools" in args) and not "--no-debug-tools" in args
	_build_ui()
	get_viewport().size_changed.connect(_layout)


func available() -> bool:
	return enabled and multiplayer.is_server() and main.state in RUN_STATES


func is_open() -> bool:
	return overlay != null and overlay.visible


func set_open(open: bool) -> void:
	open = open and available()
	overlay.visible = open
	if open:
		main.ui_blockers["debug"] = true
		main.ui_open = true
		_refresh()
	else:
		main.ui_blockers.erase("debug")
		main.ui_open = main.state == main.State.MAP or not main.ui_blockers.is_empty()


func reset() -> void:
	set_open(false)
	_area_seed = -1
	if main.state == main.State.LOBBY:
		_roles_overridden = false


func _input(event: InputEvent) -> void:
	if not available():
		return
	if event.is_action_pressed("debug") and not event.is_echo():
		set_open(not is_open())
		get_viewport().set_input_as_handled()
	elif is_open() and event.is_action_pressed("ui_cancel"):
		set_open(false)
		get_viewport().set_input_as_handled()
	elif is_open() and ["map", "vote_call", "vote_yes", "vote_no", "revive_relic"].any(func(action: String) -> bool: return event.is_action(action)):
		get_viewport().set_input_as_handled()


func _process(_delta: float) -> void:
	toggle_button.text = "Debug [%s]" % Inputs.action_text("debug")
	toggle_button.visible = available()
	if not available():
		if is_open():
			set_open(false)
		return
	if is_open():
		_refresh()


func selected_peer() -> int:
	return target_picker.get_selected_id() if target_picker.item_count > 0 else -1


func _refresh() -> void:
	var ids: Array[int] = []
	for p in main.players.get_children():
		ids.append(p.name.to_int())
	ids.sort()
	if ids != _roster:
		var selected := selected_peer()
		_roster = ids
		target_picker.clear()
		for id in ids:
			var display: String = main.lobby_names.get(id, "Player %d" % id)
			target_picker.add_item("%s%s" % [display, " (host)" if id == 1 else ""], id)
			if id == selected:
				target_picker.select(target_picker.item_count - 1)
	var p = main.players.get_node_or_null(str(selected_peer()))
	var in_level: bool = main.state == main.State.LEVEL
	var physical: bool = main.state in [main.State.LEVEL, main.State.PRACTICE]
	var alive: bool = p != null and not p.is_dead()
	info.text = "Target: %s | Role: %s | HP: %s\nTurn %d | Level seed: %d | Area: %s" % [
		p.display_name if p else "none", "Imposter" if selected_peer() == main.spy_peer else "Hero",
		str(p.hp) if p else "-", main.run_turn, main.level_seed,
		main.arena.chunk_name_at(p.global_position) if p and in_level else "-"]
	if in_level and _area_seed != main.level_seed:
		_area_seed = main.level_seed
		area_picker.clear()
		for c in main.level_layout.chunks:
			area_picker.add_item("%d: %s (%s)" % [c.id, c.name, c.role], c.id)
	elif not in_level:
		_area_seed = -1
		area_picker.clear()
	area_picker.disabled = not in_level
	for action in buttons:
		var allowed: bool = p != null
		match action:
			"test_level": allowed = main.state == main.State.MAP
			"evil_points": allowed = in_level and main.lobby_mode == "spy" and selected_peer() == main.spy_peer
			"role_spy", "role_hero", "xp", "feather": pass
			"heal": allowed = allowed and physical and (alive or in_level)
			"down", "skeleton", "teleport", "area", "clear": allowed = allowed and in_level
			_: allowed = allowed and physical
		if action in ["damage", "down", "teleport", "area", "chest", "elite_chest", "elite"]:
			allowed = allowed and alive
		buttons[action].disabled = not allowed
	feedback.text = last_message


func _message(text: String) -> bool:
	last_message = text
	if feedback:
		feedback.text = text
	print("[debug] ", text)
	return false


## Only the host can execute an event, including when called directly by a test or another script.
func execute(action: String, peer: int, area := -1) -> bool:
	if not available():
		return _message("Debug events are available to the host during a run only.")
	if action == "test_level":
		if main.state != main.State.MAP:
			return _message("Open the kingdom map first.")
		for id in main.WORLD_MAP.reachable(main._map_ui.map, main.run_current, main.run_visited):
			if main.WORLD_MAP.level_kind(main._map_ui.map.nodes[id].type) >= 0:
				main._travel(id)
				_message("Entered a reachable combat site (costs one turn).")
				return true
		return _message("No reachable combat site: travel on the map first.")
	var p = main.players.get_node_or_null(str(peer))
	if p == null:
		return _message("That player is no longer in the run.")
	if action in ["role_spy", "role_hero"]:
		_roles_overridden = true
		if action == "role_spy":
			main.spy_peer = peer
		elif main.spy_peer == peer:
			main.spy_peer = -1
		for player in main.players.get_children():
			sync_to(player.name.to_int())
		main.imposter._sync_spy()
		_message("%s is now %s." % [p.display_name, "Imposter" if peer == main.spy_peer else "Hero"])
		return true
	if action == "evil_points":
		if main.lobby_mode != "spy" or main.state != main.State.LEVEL or peer != main.spy_peer:
			return _message("Select the Imposter in a Spy level.")
		main.imposter.points += 10
		main.imposter._sync_spy()
		_message("%s gained 10 Evil Points." % p.display_name)
		return true
	var in_level: bool = main.state == main.State.LEVEL
	if action in ["down", "skeleton", "teleport", "area", "clear"] and not in_level:
		return _message("This event needs a campaign level.")
	if action not in ["xp", "feather"] and main.state == main.State.MAP:
		return _message("Enter a level first.")
	if action in ["damage", "down", "teleport", "area", "chest", "elite_chest", "elite"] and p.is_dead():
		return _message("Restore the selected player first.")
	if action == "heal" and p.is_dead() and not in_level:
		return _message("Wait for the practice-room respawn first.")
	var at: Vector3 = p.global_position
	match action:
		"teleport", "area":
			var room: int = main.arena.room_at(at)
			var destination := area
			if action == "teleport":
				var rooms: Array = []
				for c in main.level_layout.chunks:
					if c.id != room:
						rooms.append(c.id)
				if rooms.is_empty():
					return _message("No other area is available.")
				destination = rooms.pick_random()
			if destination < 0 or destination >= main.level_layout.chunks.size():
				return _message("Choose a valid destination area.")
			var points: Array[Vector3] = main.arena.room_spawn_points(destination, [], 0.0)
			if points.is_empty():
				return _message("No clear floor in that area (a gate may be blocking it).")
			at = points[0]
			_apply_event.rpc_id(peer, peer, "teleport", at)
		"heal", "damage", "down", "skeleton", "xp", "feather":
			_apply_event.rpc_id(peer, peer, action, at)
		"chest", "elite_chest":
			main.loot.spawn_chest(at, "elite" if action == "elite_chest" else "loot")
		"elite":
			var points: Array[Vector3] = main.arena.room_spawn_points(main.arena.room_at(at), [at], 5.0) if in_level else main.arena.enemy_spawn_points()
			if points.is_empty():
				return _message("No safe enemy spawn point here.")
			var enemy = main.spawn_enemy(2, points[0], func(e: Node3D) -> void: e.elite = 1 | 2)
			if in_level:
				main.rooms.track(main.arena.room_at(enemy.global_position), enemy)
		"clear":
			var room: int = main.arena.room_at(at)
			for enemy in main.enemies.get_children():
				if main.arena.room_at(enemy.global_position) == room and not enemy.is_dying():
					enemy.apply_damage(enemy.hp + 1, peer)
		_:
			return _message("Unknown debug event: %s" % action)
	_message("%s -> %s" % [action, p.display_name])
	return true


## Role goes only to its owning peer, including late joiners. Reassigning an imposter demotes the old one.
func sync_to(peer: int) -> void:
	if not enabled or not multiplayer.is_server():
		return
	var role := "spy" if peer == main.spy_peer else "hero"
	if main.spy_peer < 0 and main.lobby_mode != "spy" and not _roles_overridden:
		role = ""
	_set_role.rpc_id(peer, role)


func _from_host() -> bool:
	var sender := multiplayer.get_remote_sender_id()
	return sender == 1 or (sender == 0 and multiplayer.is_server())


@rpc("authority", "call_local", "reliable")
func _set_role(role: String) -> void:
	if enabled and _from_host() and role in ["", "hero", "spy"]:
		main.my_role = role


## Players own their movement, HP and progression: the host sends the event to the selected owner.
@rpc("authority", "call_local", "reliable")
func _apply_event(peer: int, event: String, at: Vector3) -> void:
	if not enabled or not _from_host() or event not in PLAYER_EVENTS or main.state not in RUN_STATES:
		return
	if peer != multiplayer.get_unique_id():
		return
	var p = main.players.get_node_or_null(str(peer))
	if p == null:
		return
	match event:
		"heal":
			if p.is_dead():
				p.revive_self(1.0, false, Vector3.ZERO, 1.5)
			p.hp = p.max_hp
			p.mana = p.max_mana
		"damage":
			if not p.is_dead():
				p.hp = maxi(0, p.hp - 25)  # Raw trap simulation: bypasses block, armor and i-frames.
				if p.hp == 0:
					p._die()
		"down", "skeleton":
			if main.state != main.State.LEVEL:
				return
			if not p.is_dead():
				p.hp = 0
				p._die()
			if event == "skeleton":
				p._down_t = 0.0
				p.down_left = 0
				p.down_state = p.Down.SKELETON
		"teleport":
			if main.state != main.State.LEVEL or p.is_dead() or main.arena.room_at(at) < 0 or not main.arena.is_free(at, 0.9):
				return
			p._cancel_charge()
			p._whirl_t = 0.0
			p._volley_left = 0
			if p._dash_t > 0.0:
				p._end_dash()
			p._dodge_t = 0.0
			p.velocity = Vector3.ZERO
			p.global_position = at
		"xp": Progress.add_xp(Progress.xp_to_next(Progress.level) - Progress.xp)
		"feather": Progress.apply_card({"type": "relic", "id": "phoenix_feather"})


func _build_ui() -> void:
	layer = CanvasLayer.new()
	layer.layer = 40
	add_child(layer)
	toggle_button = STYLE.button(layer, "Debug [%s]" % Inputs.action_text("debug"), false, 15, 36)
	toggle_button.visible = false
	toggle_button.focus_mode = Control.FOCUS_NONE
	toggle_button.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	toggle_button.offset_left = -76
	toggle_button.offset_right = 76
	toggle_button.offset_top = 12
	toggle_button.offset_bottom = 48
	toggle_button.pressed.connect(func() -> void: set_open(not is_open()))
	overlay = Control.new()
	layer.add_child(overlay)
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.visible = false
	var shade := ColorRect.new()
	shade.color = Color(0, 0, 0, 0.6)
	overlay.add_child(shade)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel = STYLE.panel(overlay)
	panel.add_theme_stylebox_override("panel", STYLE.box(Color("120d0a"), STYLE.PANEL_BORDER))
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	panel.add_child(scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 8)
	scroll.add_child(box)
	var header := HBoxContainer.new()
	box.add_child(header)
	var title := STYLE.label(header, "DEBUG LAB", STYLE.cinzel(), 24, STYLE.GOLD)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var close := STYLE.button(header, "Close [Esc]", false, 14, 32)
	close.focus_mode = Control.FOCUS_NONE
	close.pressed.connect(func() -> void: set_open(false))
	_wrapped_label(box, "Host controls. The world keeps running while this panel is open.")
	target_picker = OptionButton.new()
	target_picker.custom_minimum_size.y = 34
	box.add_child(target_picker)
	target_picker.item_selected.connect(func(_i: int) -> void: _refresh())
	info = _wrapped_label(box, "")
	_section(box, "Role")
	_row(box, [["role_spy", "Make Imposter"], ["role_hero", "Make Hero"]])
	_section(box, "Trap effects (simulation)")
	_row(box, [["teleport", "Teleport to another area"], ["damage", "Deal 25 damage"]])
	_row(box, [["evil_points", "Give Imposter 10 Evil Points"]])
	_section(box, "Player state and rewards")
	_row(box, [["heal", "Restore HP / mana"], ["down", "Knock down"], ["skeleton", "Turn to skeleton"]])
	_row(box, [["xp", "+1 level"], ["feather", "Give Phoenix Feather"]])
	_section(box, "World events")
	_row(box, [["chest", "Spawn loot chest"], ["elite_chest", "Spawn elite chest"], ["elite", "Spawn elite enemy"]])
	area_picker = OptionButton.new()
	area_picker.custom_minimum_size.y = 34
	box.add_child(area_picker)
	_row(box, [["area", "Teleport to selected area"], ["clear", "Defeat enemies in this area"]])
	_row(box, [["test_level", "Enter reachable combat site (map)"]])
	feedback = _wrapped_label(box, last_message)
	feedback.add_theme_color_override("font_color", STYLE.GOLD_LIGHT)
	_layout()


func _section(parent: Node, text: String) -> void:
	STYLE.label(parent, text, STYLE.sans(true), 18, STYLE.GOLD)


func _wrapped_label(parent: Node, text: String) -> Label:
	var label := STYLE.label(parent, text, STYLE.sans(), 16, STYLE.TEXT)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label


func _row(parent: Node, items: Array) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	parent.add_child(row)
	for item in items:
		var action: String = item[0]
		var button := STYLE.button(row, item[1], false, 16, 36)
		button.add_theme_font_override("font", STYLE.sans(true))
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.focus_mode = Control.FOCUS_NONE
		buttons[action] = button
		button.pressed.connect(func() -> void:
			execute(action, selected_peer(), area_picker.get_selected_id() if area_picker.item_count > 0 else -1)
			_refresh())


func _layout() -> void:
	var viewport := get_viewport().get_visible_rect().size
	var size := Vector2(minf(760, viewport.x - 32), minf(740, viewport.y - 32))
	panel.position = (viewport - size) * 0.5
	panel.size = size
