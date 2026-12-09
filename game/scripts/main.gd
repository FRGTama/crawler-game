extends Node3D
## Game flow: main menu -> tavern lobby -> level (practice room for now) -> back to the tavern.
## Everyone walks around the tavern; the host picks a level at the war table (E).
## The host owns the lobby, the level choice, the level seed, enemy spawning and hit resolution.

enum State { MENU, LOBBY, PRACTICE }

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const ENEMY_SCENE := preload("res://scenes/enemy.tscn")
const ENEMY_SCRIPT := preload("res://scripts/enemy.gd")
const PLAYER_SCRIPT := preload("res://scripts/player.gd")
const PROJECTILE_SCRIPT := preload("res://scripts/projectile.gd")
const WAVE_DELAY := 3.0
const WAR_TABLE_RANGE := 3.6
const STAT_GRAPH_UI := preload("res://scripts/stat_graph_ui.gd")
const CHARACTER_PREVIEW := preload("res://scripts/character_preview.gd")
enum XpMode {WEIGHTED, SHARED}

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
var xp_mode := XpMode.WEIGHTED  # host setting, synced to everyone
var ui_open := false            # a full-screen panel is open: players ignore gameplay input
var _projectiles: Node3D        # every peer: flying arrows / missiles (see projectile.gd)
var _projectile_ids := 0        # host: next projectile id

# UI (built in code to keep scenes small)
var _menu: Control
var _preview: SubViewportContainer
var _char_label: Label
var _char_desc: Label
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
var _mana_bar: ProgressBar
var _ability_label: Label
var _back_btn: Button
var _xp_bar: ProgressBar
var _xp_label: Label
var _toast: Label
var _graph: Control
var _xp_mode_btn: OptionButton


func _ready() -> void:
	_projectiles = Node3D.new()
	_projectiles.name = "Projectiles"
	add_child(_projectiles)
	_build_ui()
	Net.status_changed.connect(func(text: String) -> void: _status.text = text)
	Net.session_started.connect(_on_session_started)
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	Progress.changed.connect(_update_xp_bar)
	Progress.leveled_up.connect(_on_leveled_up)
	_update_xp_bar()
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
	_set_xp_mode.rpc_id(id, xp_mode)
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
	_clear_projectiles()
	arena.build_tavern()
	_menu.visible = false
	_hud.visible = true
	_hud_label.visible = false
	_back_btn.visible = false
	_levels.visible = false
	_lobby.visible = true
	_xp_mode_btn.disabled = not multiplayer.is_server()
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
	Progress.reset()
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
	_clear_projectiles()
	level_seed = seed_value
	wave = wave_number
	arena.build(seed_value)
	_menu.visible = false
	_lobby.visible = false
	_levels.visible = false
	_prompt.visible = false
	_hud.visible = true
	_hud_label.visible = true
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
## at the moment the weapon passes its angle (see SWINGS in player.gd).
@rpc("any_peer", "call_local", "reliable")
func request_melee(origin: Vector3, facing: Vector3, damage: int, swing: int = 0) -> void:
	if not multiplayer.is_server() or state != State.PRACTICE:
		return
	swing = clampi(swing, 0, PLAYER_SCRIPT.SWINGS.size() - 1)
	var spec: Dictionary = PLAYER_SCRIPT.SWINGS[swing]
	var fwd := Vector3(facing.x, 0.0, facing.z).normalized()
	var left := Vector3(fwd.z, 0.0, -fwd.x)  # character's local +X
	var attacker := _sender()
	var start: float = PLAYER_SCRIPT.swing_start(swing)
	for e in enemies.get_children():
		if e.is_dying():
			continue
		var to: Vector3 = e.global_position - origin
		to.y = 0.0
		var dist := to.length()
		if dist > spec.range:
			continue
		var t: float
		if dist < spec.inner:
			t = (start + PLAYER_SCRIPT.swing_end(swing)) / 2.0
		else:
			t = PLAYER_SCRIPT.swing_time_for(swing, rad_to_deg(atan2(to.dot(left), to.dot(fwd))))
			if t < 0.0:
				continue
		_delayed_hit(e, damage, t - start, attacker)


func _sender() -> int:
	var id := multiplayer.get_remote_sender_id()
	return 1 if id == 0 else id


## Barbarian whirlwind tick: everything within `radius` of `center` takes `damage`.
@rpc("any_peer", "call_local", "reliable")
func request_area(center: Vector3, radius: float, damage: int) -> void:
	if not multiplayer.is_server() or state != State.PRACTICE:
		return
	var attacker := _sender()
	for e in enemies.get_children():
		var d: Vector3 = e.global_position - center
		d.y = 0.0
		if not e.is_dying() and d.length() <= radius + 0.5:
			e.apply_damage(damage, attacker)


## Rogue dash from -> to over `duration` s: every enemy within `width` of the line is hit as the rogue passes it.
@rpc("any_peer", "call_local", "reliable")
func request_dash(from: Vector3, to: Vector3, width: float, damage: int, duration: float) -> void:
	if not multiplayer.is_server() or state != State.PRACTICE:
		return
	var attacker := _sender()
	var seg := Vector2(to.x - from.x, to.z - from.z)
	var len2 := maxf(seg.length_squared(), 0.0001)
	for e in enemies.get_children():
		if e.is_dying():
			continue
		var rel := Vector2(e.global_position.x - from.x, e.global_position.z - from.z)
		var f := rel.dot(seg) / len2
		if f < -0.1 or f > 1.1:
			continue
		if (rel - seg * clampf(f, 0.0, 1.0)).length() <= width:
			_delayed_hit(e, damage, clampf(f, 0.0, 1.0) * duration, attacker)


## Knight parry: stun the enemy that was parried (by node name, the same on every peer).
@rpc("any_peer", "call_local", "reliable")
func request_stun(enemy_name: String, duration: float) -> void:
	if not multiplayer.is_server() or state != State.PRACTICE:
		return
	var e := enemies.get_node_or_null(NodePath(enemy_name))
	if e and not e.is_dying():
		e.stun(minf(duration, PLAYER_SCRIPT.PARRY_STUN))


## A player fires an arrow or missile: the host gives it an id and spawns it on every peer.
@rpc("any_peer", "call_local", "reliable")
func request_projectile(kind: int, origin: Vector3, dir: Vector3, damage: int) -> void:
	if not multiplayer.is_server() or state != State.PRACTICE:
		return
	_projectile_ids += 1
	_spawn_projectile.rpc(_projectile_ids, clampi(kind, 0, 2), origin, dir, damage, _sender())


@rpc("authority", "call_local", "reliable")
func _spawn_projectile(id: int, kind: int, origin: Vector3, dir: Vector3, damage: int, shooter: int) -> void:
	var p: Node3D = PROJECTILE_SCRIPT.new()
	p.name = "P%d" % id
	p.setup(id, kind, origin, dir, damage, shooter)
	if multiplayer.is_server():
		p.main = self
	_projectiles.add_child(p)


## Host: a projectile hit `target` (or a wall / its max range when target is null).
func projectile_hit(p: Node3D, target: Node3D) -> void:
	var at: Vector3 = p.global_position
	if target:
		at = Vector3(target.global_position.x, p.global_position.y, target.global_position.z)
		var blast: float = PROJECTILE_SCRIPT.STATS[p.kind].blast
		if blast > 0.0:
			for e in enemies.get_children():
				var d: Vector3 = e.global_position - target.global_position
				d.y = 0.0
				if not e.is_dying() and d.length() <= blast:
					e.apply_damage(p.damage, p.shooter)
		else:
			target.apply_damage(p.damage, p.shooter)
	_end_projectile.rpc(p.id, at)


@rpc("authority", "call_local", "reliable")
func _end_projectile(id: int, at: Vector3) -> void:
	var p := _projectiles.get_node_or_null("P%d" % id)
	if p:
		p.finish(at)


func _clear_projectiles() -> void:
	for c in _projectiles.get_children():
		c.queue_free()


func _delayed_hit(e: Node, damage: int, delay: float, attacker: int) -> void:
	if delay > 0.0:
		await get_tree().create_timer(delay).timeout
	if is_instance_valid(e) and e.is_inside_tree() and not e.is_dying():
		e.apply_damage(damage, attacker)


# ---------------------------------------------------------------- XP

## Host: an enemy died. Weighted: each attacker gets xp x their share of the damage (min 1).
## Shared: every party member gets the full xp.
func award_xp(xp: int, damage_by: Dictionary) -> void:
	if not multiplayer.is_server():
		return
	var gains := {}
	if xp_mode == XpMode.SHARED:
		for p in players.get_children():
			gains[p.name.to_int()] = xp
	else:
		var total := 0
		for id in damage_by:
			total += damage_by[id]
		if total <= 0:
			return
		for id in damage_by:
			if damage_by[id] > 0:
				gains[id] = maxi(1, int(round(xp * float(damage_by[id]) / total)))
	for id in gains:
		var p := players.get_node_or_null(str(id))
		if p:
			p.gain_xp.rpc_id(id, gains[id])


## Host -> everyone: XP split mode.
@rpc("authority", "call_local", "reliable")
func _set_xp_mode(mode: int) -> void:
	xp_mode = mode
	if _xp_mode_btn:
		_xp_mode_btn.select(mode)


func _update_xp_bar() -> void:
	if _xp_bar == null:
		return
	var need := Progress.xp_to_next(Progress.level)
	_xp_bar.max_value = need
	_xp_bar.value = Progress.xp
	var pts := Progress.graph_points_left()
	_xp_label.text = "Lv %d   XP %d / %d%s" % [Progress.level, Progress.xp, need,
		("   ·   %d unspent points  [Tab]" % pts) if pts > 0 else ""]


func _on_leveled_up(new_level: int) -> void:
	_toast.text = "Level %d!  +1 graph point  [Tab]" % new_level
	_toast.modulate.a = 1.0
	_toast.visible = true
	var tw := _toast.create_tween()
	tw.tween_interval(2.5)
	tw.tween_property(_toast, "modulate:a", 0.0, 0.6)


func _toggle_graph(open: bool) -> void:
	_graph.visible = open
	if open:
		_levels.visible = false
	ui_open = open


func _process(_delta: float) -> void:
	if state == State.MENU:
		return
	var me := players.get_node_or_null(str(multiplayer.get_unique_id()))
	if me:
		cam.target = me
		_hp_bar.max_value = me.max_hp
		_hp_bar.value = me.hp
		_mana_bar.max_value = me.max_mana
		_mana_bar.value = me.mana
		_ability_label.text = me.ability_status()
	ui_open = _graph.visible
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
	if event.is_action_pressed("stat_graph") and state != State.MENU:
		_toggle_graph(not _graph.visible)
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("ui_cancel"):
		if _graph.visible:
			_toggle_graph(false)
		elif _levels.visible:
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
	_preview = CHARACTER_PREVIEW.new()
	_preview.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	box.add_child(_preview)
	var char_row := HBoxContainer.new()
	char_row.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_child(char_row)
	_button(char_row, "  <  ", func() -> void: _pick_character(-1))
	_char_label = Label.new()
	_char_label.custom_minimum_size = Vector2(200, 0)
	_char_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_char_label.add_theme_font_size_override("font_size", 22)
	char_row.add_child(_char_label)
	_button(char_row, "  >  ", func() -> void: _pick_character(1))
	_char_desc = Label.new()
	_char_desc.custom_minimum_size = Vector2(420, 0)
	_char_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_char_desc.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_char_desc.modulate = Color(1, 1, 1, 0.8)
	box.add_child(_char_desc)
	_pick_character(0)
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
	var xr := HBoxContainer.new()
	var xl := Label.new()
	xl.text = "XP split (host):"
	xr.add_child(xl)
	_xp_mode_btn = OptionButton.new()
	_xp_mode_btn.add_item("Damage-weighted", XpMode.WEIGHTED)
	_xp_mode_btn.add_item("Shared (full to all)", XpMode.SHARED)
	_xp_mode_btn.item_selected.connect(func(i: int) -> void:
		if multiplayer.is_server():
			_set_xp_mode.rpc(i)
		else:
			_xp_mode_btn.select(xp_mode))
	xr.add_child(_xp_mode_btn)
	lb.add_child(xr)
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

	# HUD (HP + XP bottom-left in tavern and levels; level info only in levels)
	_hud = VBoxContainer.new()
	_hud.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	_hud.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_hud.offset_left = 20
	_hud.offset_bottom = -16
	_hud.visible = false
	layer.add_child(_hud)
	_hp_bar = ProgressBar.new()
	_hp_bar.custom_minimum_size = Vector2(320, 22)
	_hp_bar.max_value = 100
	_hp_bar.show_percentage = false
	_hp_bar.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var hs := StyleBoxFlat.new()
	hs.bg_color = Color(0.75, 0.2, 0.18)
	_hp_bar.add_theme_stylebox_override("fill", hs)
	_hud.add_child(_hp_bar)
	_mana_bar = ProgressBar.new()
	_mana_bar.custom_minimum_size = Vector2(320, 14)
	_mana_bar.max_value = 100
	_mana_bar.show_percentage = false
	_mana_bar.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var ms := StyleBoxFlat.new()
	ms.bg_color = Color(0.22, 0.42, 0.9)
	_mana_bar.add_theme_stylebox_override("fill", ms)
	_hud.add_child(_mana_bar)
	_xp_bar = ProgressBar.new()
	_xp_bar.custom_minimum_size = Vector2(320, 10)
	_xp_bar.show_percentage = false
	_xp_bar.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var xs := StyleBoxFlat.new()
	xs.bg_color = Color(0.85, 0.65, 0.27)
	_xp_bar.add_theme_stylebox_override("fill", xs)
	_hud.add_child(_xp_bar)
	_xp_label = Label.new()
	_hud.add_child(_xp_label)
	_ability_label = Label.new()
	_ability_label.modulate = Color(0.7, 0.8, 1.0)
	_hud.add_child(_ability_label)
	_hud_label = Label.new()
	_hud.add_child(_hud_label)
	var help := Label.new()
	help.text = "WASD move  ·  Left click / J attack (hold to repeat)  ·  Right click / K ability  ·  Space / Shift dodge  ·  Tab stat graph"
	help.modulate = Color(1, 1, 1, 0.7)
	_hud.add_child(help)
	_back_btn = Button.new()
	_back_btn.text = "Back to lobby (Esc)"
	_back_btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_back_btn.pressed.connect(_back_to_lobby)
	_hud.add_child(_back_btn)

	# Level-up toast (top centre)
	_toast = Label.new()
	_toast.visible = false
	_toast.add_theme_font_size_override("font_size", 28)
	_toast.add_theme_color_override("font_color", Color(1, 0.85, 0.45))
	_toast.add_theme_color_override("font_outline_color", Color.BLACK)
	_toast.add_theme_constant_override("outline_size", 8)
	_toast.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_toast.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_toast.offset_top = 60
	layer.add_child(_toast)

	# Stat graph screen (Tab)
	_graph = STAT_GRAPH_UI.new()
	_graph.visible = false
	_graph.visibility_changed.connect(func() -> void: ui_open = _graph.visible)
	layer.add_child(_graph)


## Main menu: cycle the class (model, attack and right-click ability).
func _pick_character(step: int) -> void:
	var count: int = PLAYER_SCRIPT.CLASSES.size()
	Net.local_character = posmod(Net.local_character + step, count)
	_char_label.text = PLAYER_SCRIPT.CLASSES[Net.local_character].name
	_char_desc.text = PLAYER_SCRIPT.CLASSES[Net.local_character].desc
	_preview.show_character(Net.local_character)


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
