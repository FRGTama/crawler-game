extends CharacterBody3D
## Skeleton enemy. The host runs the AI; other peers only show the replicated state.

## kind -> [model, max hp, speed, damage, threat cost, attack animation]
const KINDS := [
	["Skeleton_Minion", 40, 3.6, 8, 2, &"Unarmed_Melee_Attack_Punch_A"],
	["Skeleton_Rogue", 35, 4.4, 7, 3, &"Unarmed_Melee_Attack_Kick"],
	["Skeleton_Warrior", 80, 2.8, 14, 4, &"Unarmed_Melee_Attack_Punch_B"],
]
const ATTACK_RANGE := 1.7
const ATTACK_COOLDOWN := 1.4
const ATTACK_HIT_DELAY := 0.35
const LOOPING := [&"Idle", &"Running_A", &"Walking_A"]

# Replicated (see Sync node in enemy.tscn).
var kind: int = 0:
	set(value):
		kind = value
		if is_node_ready():
			_build_model()
var hp: int = 40
var anim_name: StringName = &"Spawn_Ground"

var _anim: AnimationPlayer
var _model: Node3D
var _attack_cd := 0.0
var _lock_t := 1.0  # time spent rising out of the ground
var _dying := false


static func cost(k: int) -> int:
	return KINDS[k][4]


func _ready() -> void:
	_build_model()
	if multiplayer.is_server():
		hp = KINDS[kind][1]


func is_dying() -> bool:
	return _dying


func _build_model() -> void:
	if _model:
		_model.queue_free()
	var scene: PackedScene = load("res://assets/kaykit/skeletons/%s.glb" % KINDS[kind][0])
	_model = scene.instantiate()
	$Visual.add_child(_model)
	_anim = _model.find_child("AnimationPlayer", true, false)
	if _anim:
		for loop_name: StringName in LOOPING:
			if _anim.has_animation(loop_name):
				_anim.get_animation(loop_name).loop_mode = Animation.LOOP_LINEAR


func _physics_process(delta: float) -> void:
	if multiplayer.is_server():
		_think(delta)
	if _anim and _anim.has_animation(anim_name) and _anim.current_animation != anim_name:
		_anim.play(anim_name, 0.12)


func _think(delta: float) -> void:
	_attack_cd -= delta
	_lock_t -= delta
	if _dying or _lock_t > 0.0:
		velocity = Vector3.ZERO
		return
	var target := _nearest_player()
	if target == null:
		anim_name = &"Idle"
		return
	var to: Vector3 = target.global_position - global_position
	to.y = 0.0
	rotation.y = atan2(to.x, to.z)
	if to.length() > ATTACK_RANGE:
		velocity = to.normalized() * float(KINDS[kind][2])
		anim_name = &"Running_A"
		move_and_slide()
		position.y = 0.0
	elif _attack_cd <= 0.0:
		_attack(target)
	else:
		anim_name = &"Idle"


func _attack(target: Node3D) -> void:
	_attack_cd = ATTACK_COOLDOWN
	_lock_t = 0.7
	anim_name = KINDS[kind][5]
	await get_tree().create_timer(ATTACK_HIT_DELAY).timeout
	if _dying or not is_instance_valid(target) or not target.is_inside_tree():
		return
	if global_position.distance_to(target.global_position) <= ATTACK_RANGE + 0.6:
		target.receive_damage.rpc_id(target.name.to_int(), int(KINDS[kind][3]))


func _nearest_player() -> Node3D:
	var best: Node3D = null
	var best_d := INF
	for p in get_tree().get_nodes_in_group("players"):
		if p.hp <= 0:
			continue
		var d: float = global_position.distance_squared_to(p.global_position)
		if d < best_d:
			best_d = d
			best = p
	return best


## Host only. Called by Main when a player's swing connects.
func apply_damage(amount: int) -> void:
	if _dying:
		return
	hp -= amount
	if hp <= 0:
		_dying = true
		anim_name = &"Death_A"
		$CollisionShape3D.set_deferred("disabled", true)
		await get_tree().create_timer(1.6).timeout
		queue_free()
	else:
		anim_name = &"Hit_A"
		_lock_t = 0.35
