extends Node3D
## Milestone 1 game loop: menu -> host/join -> seeded arena -> waves of skeletons.
## The host owns the level seed, enemy spawning and hit resolution.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const ENEMY_SCENE := preload("res://scenes/enemy.tscn")
const ENEMY_SCRIPT := preload("res://scripts/enemy.gd")
const WAVE_DELAY := 3.0

@onready var arena: Node3D = $Arena
@onready var players: Node3D = $Players
@onready var enemies: Node3D = $Enemies
@onready var cam: Camera3D = $IsoCamera

var level_seed := 0
var wave := 0
var _spawn_rng := RandomNumberGenerator.new()
var _wave_pending := false

# UI (built in code to keep scenes small)
var _menu: Control
var _status: Label
var _name_edit: LineEdit
var _address_edit: LineEdit
var _hud: Control
var _hud_label: Label
var _hp_bar: ProgressBar


func _ready() -> void:
	_build_ui()
	Net.status_changed.connect(func(text: String) -> void: _status.text = text)
	Net.session_started.connect(_on_session_started)
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	_parse_command_line()


## For quick testing: `-- --host` or `-- --join=127.0.0.1` after the Godot arguments.
func _parse_command_line() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg == "--host":
			Net.host_game("Host")
		elif arg.begins_with("--join="):
			Net.join_game(arg.get_slice("=", 1), "Guest")


func _on_session_started() -> void:
	_menu.visible = false
	_hud.visible = true
	if multiplayer.is_server():
		level_seed = randi()
		_spawn_rng.seed = level_seed
		arena.build(level_seed)
		_spawn_player(1)
		_next_wave()


func _on_peer_connected(id: int) -> void:
	if not multiplayer.is_server():
		return
	_receive_level.rpc_id(id, level_seed, wave)
	_spawn_player(id)


func _on_peer_disconnected(id: int) -> void:
	if multiplayer.is_server():
		var p := players.get_node_or_null(str(id))
		if p:
			p.queue_free()


@rpc("authority", "call_remote", "reliable")
func _receive_level(seed_value: int, wave_number: int) -> void:
	level_seed = seed_value
	wave = wave_number
	arena.build(seed_value)


@rpc("authority", "call_remote", "reliable")
func _receive_wave(wave_number: int) -> void:
	wave = wave_number


func _spawn_player(id: int) -> void:
	var p: Node3D = PLAYER_SCENE.instantiate()
	p.name = str(id)
	p.position = arena.player_spawn_point(players.get_child_count())
	players.add_child(p, true)


## Threat budget per wave, scaled by party size like the level generator (0.6 + 0.2 per player).
func _next_wave() -> void:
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
		e.position = points[i] + Vector3(_spawn_rng.randf_range(-1, 1), 0, _spawn_rng.randf_range(-1, 1))
		enemies.add_child(e, true)
		budget -= price
		i += 1


func _physics_process(_delta: float) -> void:
	if multiplayer.is_server() and _hud.visible and not _wave_pending:
		var alive := enemies.get_children().filter(func(e: Node) -> bool: return not e.is_dying())
		if alive.is_empty():
			_wave_pending = true
			await get_tree().create_timer(WAVE_DELAY).timeout
			_next_wave()
			_wave_pending = false


## A player's swing, resolved on the host.
@rpc("any_peer", "call_local", "reliable")
func request_melee(origin: Vector3, facing: Vector3, damage: int) -> void:
	if not multiplayer.is_server():
		return
	for e in enemies.get_children():
		if e.is_dying():
			continue
		var to: Vector3 = e.global_position - origin
		to.y = 0.0
		var dist := to.length()
		if dist <= 2.6 and (dist < 0.8 or facing.dot(to / dist) > 0.35):
			e.apply_damage(damage)


func _process(_delta: float) -> void:
	if not _hud.visible:
		return
	var me := players.get_node_or_null(str(multiplayer.get_unique_id()))
	if me:
		cam.target = me
		_hp_bar.value = me.hp
	var role := "Host" if multiplayer.is_server() else "Guest"
	_hud_label.text = "%s  ·  Wave %d  ·  Players %d  ·  Enemies %d  ·  Seed %d" % [
		role, wave, players.get_child_count(), enemies.get_child_count(), level_seed]


# ---------------------------------------------------------------- UI

func _build_ui() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)

	_menu = PanelContainer.new()
	_menu.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	layer.add_child(_menu)
	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(360, 0)
	box.add_theme_constant_override("separation", 10)
	_menu.add_child(box)
	var title := Label.new()
	title.text = "The Fallen Kingdom of Valdren"
	title.add_theme_font_size_override("font_size", 26)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title)
	_name_edit = _line(box, "Your name", "Player")
	_address_edit = _line(box, "Host address (to join)", "127.0.0.1")
	var host := Button.new()
	host.text = "Host game (port %d)" % Net.PORT
	host.pressed.connect(func() -> void: Net.host_game(_name_edit.text))
	box.add_child(host)
	var join := Button.new()
	join.text = "Join game"
	join.pressed.connect(func() -> void: Net.join_game(_address_edit.text, _name_edit.text))
	box.add_child(join)
	_status = Label.new()
	_status.text = "Host, or join a friend's IP."
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_status)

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


func _line(parent: Control, placeholder: String, value: String) -> LineEdit:
	var e := LineEdit.new()
	e.placeholder_text = placeholder
	e.text = value
	parent.add_child(e)
	return e
