extends Node3D
## Game flow: main menu -> tavern lobby -> level (practice room for now) -> back to the tavern.
## Everyone walks around the tavern; the host picks a level at the war table (E).
## The host owns the lobby, the level choice, the level seed, enemy spawning and hit resolution.

enum State { MENU, LOBBY, PRACTICE }

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const ENEMY_SCENE := preload("res://scenes/enemy.tscn")
const ENEMY_SCRIPT := preload("res://scripts/enemy.gd")
const PLAYER_SCRIPT := preload("res://scripts/player.gd")
const WAVE_DELAY := 3.0
const WAR_TABLE_RANGE := 3.6

@onready var arena: Node3D = $Arena
@onready var players: Node3D = $Players
@onready var enemies: Node3D = $Enemies
@onready var cam: Camera3D = $IsoCamera

var state := State.MENU
var level_seed := 0
var wave := 0
var lobby_names := {}  # peer id -> display name (authoritative on the host)
var _spawn_rng := RandomNumberGenerator.new()
var _wave_pending := false
var _level_run := 0  # bumps every time a level starts/ends, cancels stale wave timers

# UI (built in code to keep scenes small)
var _menu: Control
var _status: Label
var _name_edit: LineEdit
var _address_edit: LineEdit
var _lobby: Control          # party panel (top-left, tavern only)
var _lobby_info: Label
var _lobby_list: VBoxContainer
var _levels: Control         # level select panel (opened at the war table)
var _prompt: Label           # interaction prompt (bottom centre)
var _hud: Control
var _hud_label: Label
var _hp_bar: ProgressBar
var _back_btn: Button


func _ready() -> void:
	_build_ui()
	Net.status_changed.connect(func(text: String) -> void: _status.text = text)
	Net.session_started.connect(_on_session_started)
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	_parse_command_line()


## Testing shortcuts after the Godot arguments: `-- --host [--practice]` or `-- --join=127.0.0.1`.
func _parse_command_line() -> void:
	var args := OS.get_cmdline_user_args()
	for arg in args:
		if arg == "--host":
			Net.host_game("Host")
			if "--practice" in args:
				_start_practice()
		elif arg.begins_with("--join="):
			Net.join_game(arg.get_slice("=", 1), "Guest")


# ---------------------------------------------------------------- session / lobby

func _on_session_started() -> void:
	if multiplayer.is_server():
		lobby_names = {1: Net.local_name}
		_enter_lobby.rpc()
		_spawn_player(1)
	else:
		_register_name.rpc_id(1, Net.local_name)


func _on_peer_connected(id: int) -> void:
	if not multiplayer.is_server():
		return
	if state == State.PRACTICE:
		_enter_practice.rpc_id(id, level_seed, wave)
	else:
		_enter_lobby.rpc_id(id)
	_spawn_player(id)


func _on_peer_disconnected(id: int) -> void:
	if not multiplayer.is_server():
		return
	lobby_names.erase(id)
	_sync_lobby.rpc(lobby_names)
	var p := players.get_node_or_null(str(id))
	if p:
		p.queue_free()


## Guest -> host: tell the host our display name.
@rpc("any_peer", "call_remote", "reliable")
func _register_name(player_name: String) -> void:
	if not multiplayer.is_server():
		return
	lobby_names[multiplayer.get_remote_sender_id()] = player_name.left(24)
	_sync_lobby.rpc(lobby_names)


## Host -> everyone: the current lobby roster.
@rpc("authority", "call_local", "reliable")
func _sync_lobby(names: Dictionary) -> void:
	lobby_names = names
	_refresh_lobby_list()


## Host -> everyone: go to (or stay in) the tavern.
@rpc("authority", "call_local", "reliable")
func _enter_lobby() -> void:
	state = State.LOBBY
	_level_run += 1
	arena.build_tavern()
	_menu.visible = false
	_hud.visible = false
	_levels.visible = false
	_lobby.visible = true
	_lobby_info.text = ("Hosting on port %d. Friends join with your IP." % Net.PORT) if multiplayer.is_server() else "Connected to the host."
	_refresh_lobby_list()


func _refresh_lobby_list() -> void:
	if _lobby_list == null:
		return
	for c in _lobby_list.get_children():
		c.queue_free()
	var ids := lobby_names.keys()
	ids.sort()
	for id in ids:
		var row := Label.new()
		var tag := "  (host)" if id == 1 else ""
		var me := "  (you)" if id == multiplayer.get_unique_id() else ""
		row.text = "• %s%s%s" % [lobby_names[id], tag, me]
		_lobby_list.add_child(row)


func _back_to_lobby() -> void:
	if not multiplayer.is_server() or state != State.PRACTICE:
		return
	_clear_actors()
	wave = 0
	_enter_lobby.rpc()
	_respawn_party()


## Host: remove every player and enemy (the spawners despawn them on all peers).
func _clear_actors() -> void:
	for group in [players, enemies]:
		for n in group.get_children():
			group.remove_child(n)
			n.queue_free()


## Host: one player per party member, spawned into the current room.
func _respawn_party() -> void:
	var ids := lobby_names.keys()
	ids.sort()
	for id in ids:
		_spawn_player(id)


func _leave() -> void:
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	get_tree().reload_current_scene()


# ---------------------------------------------------------------- practice room

## Host only: start the practice room for everyone in the lobby.
func _start_practice() -> void:
	if not multiplayer.is_server():
		return
	_levels.visible = false
	_clear_actors()
	level_seed = randi()
	_spawn_rng.seed = level_seed
	wave = 0
	_enter_practice.rpc(level_seed, wave)
	_respawn_party()
	_next_wave()


## Host -> everyone (or a late joiner): build the practice room from the seed.
@rpc("authority", "call_local", "reliable")
func _enter_practice(seed_value: int, wave_number: int) -> void:
	state = State.PRACTICE
	_level_run += 1
	level_seed = seed_value
	wave = wave_number
	arena.build(seed_value)
	_menu.visible = false
	_lobby.visible = false
	_levels.visible = false
	_prompt.visible = false
	_hud.visible = true
	_back_btn.visible = multiplayer.is_server()


@rpc("authority", "call_remote", "reliable")
func _receive_wave(wave_number: int) -> void:
	wave = wave_number


func _spawn_player(id: int) -> void:
	if players.has_node(str(id)):
		return
	var p: Node3D = PLAYER_SCENE.instantiate()
	p.name = str(id)
	players.add_child(p, true)


## Threat budget per wave, scaled by party size like the level generator (0.6 + 0.2 per player).
func _next_wave() -> void:
	if state != State.PRACTICE:
		return
	wave += 1
	_receive_wave.rpc(wave)
	var party := maxi(players.get_child_count(), 1)
	var budget := int(round((6 + wave * 3) * (0.6 + 0.2 * party)))
	var points: Array[Vector3] = arena.enemy_spawn_points()
	points.shuffle()
	var i := 0
	while budget >= 2 and i < points.size():
		var kind := _spawn_rng.randi() % 3
		var price: int = ENEMY_SCRIPT.cost(kind)
		if price > budget:
			kind = 0
			price = 2
		var e: Node3D = ENEMY_SCENE.instantiate()
		e.kind = kind
		var jitter := Vector3(_spawn_rng.randf_range(-0.6, 0.6), 0, _spawn_rng.randf_range(-0.6, 0.6))
		e.position = arena.free_point_near(points[i] + jitter, i, 0.9)
		enemies.add_child(e, true)
		budget -= price
		i += 1


func _physics_process(_delta: float) -> void:
	if not multiplayer.is_server() or state != State.PRACTICE or _wave_pending:
		return
	var alive := enemies.get_children().filter(func(e: Node) -> bool: return not e.is_dying())
	if alive.is_empty():
		_wave_pending = true
		var run := _level_run
		await get_tree().create_timer(WAVE_DELAY).timeout
		_wave_pending = false
		if run == _level_run:
			_next_wave()


## A player's sweep, resolved on the host. Called when the sweep starts; each enemy in reach is hit
## at the moment the sword passes its angle (see SWING_CURVE in player.gd).
@rpc("any_peer", "call_local", "reliable")
func request_melee(origin: Vector3, facing: Vector3, damage: int) -> void:
	if not multiplayer.is_server() or state != State.PRACTICE:
		return
	var fwd := Vector3(facing.x, 0.0, facing.z).normalized()
	var left := Vector3(fwd.z, 0.0, -fwd.x)  # character's local +X
	var start := PLAYER_SCRIPT.swing_start()
	for e in enemies.get_children():
		if e.is_dying():
			continue
		var to: Vector3 = e.global_position - origin
		to.y = 0.0
		var dist := to.length()
		if dist > PLAYER_SCRIPT.MELEE_RANGE:
			continue
		var t: float
		if dist < PLAYER_SCRIPT.MELEE_INNER:
			t = (start + PLAYER_SCRIPT.swing_end()) / 2.0
		else:
			t = PLAYER_SCRIPT.swing_time_for(rad_to_deg(atan2(to.dot(left), to.dot(fwd))))
			if t < 0.0:
				continue
		_delayed_hit(e, damage, t - start)


func _delayed_hit(e: Node, damage: int, delay: float) -> void:
	if delay > 0.0:
		await get_tree().create_timer(delay).timeout
	if is_instance_valid(e) and e.is_inside_tree() and not e.is_dying():
		e.apply_damage(damage)


func _process(_delta: float) -> void:
	if state == State.MENU:
		return
	var me := players.get_node_or_null(str(multiplayer.get_unique_id()))
	if me:
		cam.target = me
		_hp_bar.value = me.hp
	if state == State.LOBBY:
		_update_war_table_prompt(me)
		return
	var role := "Host" if multiplayer.is_server() else "Guest"
	_hud_label.text = "Practice room  ·  %s  ·  Wave %d  ·  Players %d  ·  Enemies %d  ·  Seed %d" % [
		role, wave, players.get_child_count(), enemies.get_child_count(), level_seed]


func _update_war_table_prompt(me: Node3D) -> void:
	var near := me != null and me.global_position.distance_to(arena.war_table_pos) < WAR_TABLE_RANGE
	_prompt.visible = near and not _levels.visible
	if near:
		_prompt.text = "[E]  Choose a level" if multiplayer.is_server() else "The host chooses the level at the war table"
	elif _levels.visible:
		_levels.visible = false


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		if _levels.visible:
			_levels.visible = false
		elif state == State.PRACTICE and multiplayer.is_server():
			_back_to_lobby()
	elif event.is_action_pressed("interact") and state == State.LOBBY and _prompt.visible and multiplayer.is_server():
		_levels.visible = true


# ---------------------------------------------------------------- UI

func _build_ui() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)

	# Main menu
	_menu = _panel(layer)
	var box := _menu.get_child(0)
	_title(box, "The Fallen Kingdom of Valdren")
	_name_edit = _line(box, "Your name", "Player")
	_address_edit = _line(box, "Host address (to join)", "127.0.0.1")
	_button(box, "Host game (port %d)" % Net.PORT, func() -> void: Net.host_game(_name_edit.text))
	_button(box, "Join game", func() -> void: Net.join_game(_address_edit.text, _name_edit.text))
	_status = Label.new()
	_status.text = "Host, or join a friend's IP."
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_status)

	# Tavern: party panel (top-left)
	_lobby = PanelContainer.new()
	_lobby.position = Vector2(20, 16)
	_lobby.visible = false
	layer.add_child(_lobby)
	var lb := VBoxContainer.new()
	lb.custom_minimum_size = Vector2(280, 0)
	lb.add_theme_constant_override("separation", 6)
	_lobby.add_child(lb)
	var tav := Label.new()
	tav.text = "The Last Hearth (tavern)"
	tav.add_theme_font_size_override("font_size", 20)
	lb.add_child(tav)
	_lobby_info = Label.new()
	_lobby_info.modulate = Color(1, 1, 1, 0.75)
	lb.add_child(_lobby_info)
	_lobby_list = VBoxContainer.new()
	lb.add_child(_lobby_list)
	var hint := Label.new()
	hint.text = "Walk to the War Table to pick a level."
	hint.modulate = Color(1, 0.85, 0.45)
	lb.add_child(hint)
	_button(lb, "Leave", _leave)

	# Tavern: level select (opened at the war table)
	_levels = _panel(layer)
	_levels.visible = false
	var lv := _levels.get_child(0)
	_title(lv, "War Table")
	var pick := Label.new()
	pick.text = "Where does the party march?"
	pick.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lv.add_child(pick)
	_button(lv, "Practice room  (test arena, endless waves)", _start_practice)
	var campaign := _button(lv, "Campaign: The Fallen Kingdom  (coming soon)", func() -> void: pass)
	campaign.disabled = true
	_button(lv, "Close (Esc)", func() -> void: _levels.visible = false)

	# Interaction prompt (bottom centre)
	_prompt = Label.new()
	_prompt.visible = false
	_prompt.add_theme_font_size_override("font_size", 22)
	_prompt.add_theme_color_override("font_outline_color", Color.BLACK)
	_prompt.add_theme_constant_override("outline_size", 8)
	_prompt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_prompt.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_prompt.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_prompt.offset_top = -90
	_prompt.offset_bottom = -50
	layer.add_child(_prompt)

	# In-level HUD
	_hud = VBoxContainer.new()
	_hud.position = Vector2(20, 16)
	_hud.visible = false
	layer.add_child(_hud)
	_hp_bar = ProgressBar.new()
	_hp_bar.custom_minimum_size = Vector2(320, 22)
	_hp_bar.max_value = 100
	_hp_bar.show_percentage = false
	_hud.add_child(_hp_bar)
	_hud_label = Label.new()
	_hud.add_child(_hud_label)
	var help := Label.new()
	help.text = "WASD move  ·  Left click / J attack  ·  Space / Shift dodge"
	help.modulate = Color(1, 1, 1, 0.7)
	_hud.add_child(help)
	_back_btn = Button.new()
	_back_btn.text = "Back to lobby (Esc)"
	_back_btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_back_btn.pressed.connect(_back_to_lobby)
	_hud.add_child(_back_btn)


func _panel(layer: CanvasLayer) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	layer.add_child(panel)
	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(420, 0)
	box.add_theme_constant_override("separation", 10)
	panel.add_child(box)
	return panel


func _title(parent: Node, text: String) -> void:
	var t := Label.new()
	t.text = text
	t.add_theme_font_size_override("font_size", 26)
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	parent.add_child(t)


func _button(parent: Node, text: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.pressed.connect(action)
	parent.add_child(b)
	return b


func _line(parent: Node, placeholder: String, value: String) -> LineEdit:
	var e := LineEdit.new()
	e.placeholder_text = placeholder
	e.text = value
	parent.add_child(e)
	return e
