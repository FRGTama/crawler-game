extends CharacterBody3D
## Player: isometric movement, dodge roll and melee attack.
## Each peer owns and simulates its own player (prototype: client-authoritative movement).
## The host resolves hits on enemies; enemies damage players through receive_damage().

const SPEED := 6.0
const DODGE_SPEED := 15.0
const DODGE_TIME := 0.32
const DODGE_COOLDOWN := 0.8
const ATTACK_COOLDOWN := 0.55
const ATTACK_HIT_DELAY := 0.2
const ATTACK_DAMAGE := 25
const MAX_HP := 100
const RESPAWN_TIME := 3.0

const MODELS := ["Knight", "Barbarian", "Mage", "Rogue", "Rogue_Hooded"]
## Extra weapons baked into the KayKit models; each model keeps one loadout visible.
const HIDDEN_PARTS := ["1H_Sword_Offhand", "Badge_Shield", "Rectangle_Shield", "Spike_Shield", "2H_Sword",
	"1H_Axe_Offhand", "2H_Axe", "Mug", "Spellbook_open", "2H_Staff", "1H_Crossbow", "2H_Crossbow", "Throwable"]
const LOOPING := [&"Idle", &"Running_A"]

# Replicated (see Sync node in player.tscn).
var hp: int = MAX_HP
var anim_name: StringName = &"Idle"
var display_name: String = "":
	set(value):
		display_name = value
		if is_node_ready():
			$NameTag.text = value

var spawn_point := Vector3.ZERO
var _anim: AnimationPlayer
var _dodge_t := 0.0
var _dodge_cd := 0.0
var _attack_cd := 0.0
var _lock_t := 0.0
var _dodge_dir := Vector3.FORWARD
var _dead := false


func _enter_tree() -> void:
	set_multiplayer_authority(name.to_int())


func _ready() -> void:
	add_to_group("players")
	_build_model()
	$NameTag.text = display_name
	if is_multiplayer_authority():
		# The owner places itself: spawn-time position from the host is not applied to owner-synced nodes.
		global_position = get_tree().current_scene.arena.player_spawn_point(get_index())
		display_name = Net.local_name
	spawn_point = global_position


func is_dead() -> bool:
	return _dead


func _build_model() -> void:
	var id := name.to_int()
	var index := 0 if id == 1 else id % MODELS.size()
	var scene: PackedScene = load("res://assets/kaykit/characters/%s.glb" % MODELS[index])
	var model: Node3D = scene.instantiate()
	$Visual.add_child(model)
	for part: String in HIDDEN_PARTS:
		var node := model.find_child(part, true, false)
		if node is Node3D:
			node.visible = false
	_anim = model.find_child("AnimationPlayer", true, false)
	if _anim:
		for loop_name: StringName in LOOPING:
			if _anim.has_animation(loop_name):
				_anim.get_animation(loop_name).loop_mode = Animation.LOOP_LINEAR


func _physics_process(delta: float) -> void:
	if is_multiplayer_authority():
		_local_control(delta)
	if _anim and _anim.has_animation(anim_name) and _anim.current_animation != anim_name:
		_anim.play(anim_name, 0.12)


func _local_control(delta: float) -> void:
	_attack_cd -= delta
	_dodge_cd -= delta
	_lock_t -= delta
	if _dead:
		return
	var dir := _input_direction()
	if _dodge_t > 0.0:
		_dodge_t -= delta
		velocity = _dodge_dir * DODGE_SPEED
	else:
		if Input.is_action_just_pressed("dodge") and _dodge_cd <= 0.0:
			_dodge_dir = dir if dir.length() > 0.1 else facing()
			_dodge_t = DODGE_TIME
			_dodge_cd = DODGE_COOLDOWN
			_lock_t = DODGE_TIME
			_face(_dodge_dir)
			anim_name = &"Dodge_Forward"
		elif Input.is_action_just_pressed("attack") and _attack_cd <= 0.0:
			_attack()
		var speed := SPEED * (0.3 if _lock_t > 0.0 else 1.0)
		velocity = dir * speed
		if _lock_t <= 0.0:
			if dir.length() > 0.1:
				_face(dir)
				anim_name = &"Running_A"
			else:
				anim_name = &"Idle"
	velocity.y = 0.0
	move_and_slide()
	position.y = 0.0


## WASD relative to the isometric camera.
func _input_direction() -> Vector3:
	var input := Input.get_vector("move_left", "move_right", "move_up", "move_down")
	var cam := get_viewport().get_camera_3d()
	if cam == null or input.length() < 0.01:
		return Vector3.ZERO
	var forward := -cam.global_basis.z
	forward.y = 0.0
	var right := cam.global_basis.x
	right.y = 0.0
	return (right.normalized() * input.x - forward.normalized() * input.y).normalized()


func _attack() -> void:
	var aim: Variant = _mouse_ground_point()
	if aim != null:
		var to: Vector3 = aim - global_position
		to.y = 0.0
		if to.length() > 0.2:
			_face(to.normalized())
	_attack_cd = ATTACK_COOLDOWN
	_lock_t = 0.45
	anim_name = &"1H_Melee_Attack_Chop"
	if _anim:
		_anim.play(anim_name, 0.08)
		_anim.seek(0.0, true)
	await get_tree().create_timer(ATTACK_HIT_DELAY).timeout
	if not _dead and is_inside_tree():
		get_tree().current_scene.request_melee.rpc_id(1, global_position, facing(), ATTACK_DAMAGE)


func _mouse_ground_point() -> Variant:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return null
	var mouse := get_viewport().get_mouse_position()
	var origin := cam.project_ray_origin(mouse)
	var normal := cam.project_ray_normal(mouse)
	return Plane(Vector3.UP, 0.0).intersects_ray(origin, normal)


func facing() -> Vector3:
	return Vector3(sin(rotation.y), 0.0, cos(rotation.y))


func _face(dir: Vector3) -> void:
	rotation.y = atan2(dir.x, dir.z)


## Called by the host when an enemy hits this player. Runs on the owning peer.
@rpc("any_peer", "call_local", "reliable")
func receive_damage(amount: int) -> void:
	if multiplayer.get_remote_sender_id() != 1:
		return
	if not is_multiplayer_authority() or _dead or _dodge_t > 0.0:
		return
	hp = max(hp - amount, 0)
	if hp == 0:
		_die()
	else:
		anim_name = &"Hit_A"
		_lock_t = 0.3


func _die() -> void:
	_dead = true
	velocity = Vector3.ZERO
	anim_name = &"Death_A"
	await get_tree().create_timer(RESPAWN_TIME).timeout
	if not is_inside_tree():
		return
	hp = MAX_HP
	global_position = spawn_point
	_dead = false
	anim_name = &"Idle"
