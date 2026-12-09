extends CharacterBody3D
## Skeleton enemy. The host runs the AI; other peers only show the replicated state.
## Attacks show their real hitbox as a red zone at the moment of impact (nothing during the wind-up).

const FX := preload("res://scripts/combat_fx.gd")
const HEALTH_BAR := preload("res://scripts/health_bar.gd")

## kind -> [model, max hp, speed, damage, threat cost, attack animation]
const KINDS := [
	["Skeleton_Minion", 40, 3.6, 8, 2, &"Unarmed_Melee_Attack_Punch_A"],
	["Skeleton_Rogue", 35, 4.4, 7, 3, &"Unarmed_Melee_Attack_Kick"],
	["Skeleton_Warrior", 80, 2.8, 14, 4, &"Unarmed_Melee_Attack_Punch_B"],
	["Skeleton_Warrior", 500, 3.0, 22, 12, &"Unarmed_Melee_Attack_Punch_B"],  # champion: campaign boss
]
const XP_REWARD := [10, 15, 25, 150]  # per kind: minion, rogue, warrior, champion
const CHAMPION := 3
const CHAMPION_SCALE := 1.6
const AGGRO_RANGE := 28.0      # campaign levels: enemies ignore players farther than this
const REPATH_TIME := 0.3       # campaign levels: how often the grid path is refreshed
const ENGAGE_RANGE := 1.7      # starts an attack when a player is this close
const ATTACK_REACH := 2.3      # hitbox radius
const ATTACK_MIN_DOT := 0.3    # hitbox half-angle = acos(0.3) ~ 73 degrees
const ATTACK_INNER := 0.6      # anything this close is hit regardless of angle
const ATTACK_COOLDOWN := 1.4
const ATTACK_HIT_DELAY := 0.35 # wind-up: time between telegraph and damage
const HIT_STUN := 0.35
const LOOPING := [&"Idle", &"Running_A", &"Walking_A"]
const STUN_ANIM := &"Skeleton_Inactive_Standing_Pose"  # slumped while stunned by a Knight's parry

# Replicated (see Sync node in enemy.tscn).
var kind: int = 0:
	set(value):
		kind = value
		max_hp = KINDS[value][1]
		if is_node_ready():
			_build_model()
var max_hp: int = 40
var hp: int = 40:
	set(value):
		var took_damage := value < hp
		hp = value
		if took_damage and _health_bar and hp < max_hp:
			_on_damaged()
var anim_name: StringName = &"Spawn_Ground"
var attack_seq: int = 0:  # replicated: restarts the swing and shows the impact zone on every peer
	set(value):
		attack_seq = value
		if is_node_ready() and value > 0:
			_show_telegraph()
var stunned := false:  # replicated: parried by a Knight; white flash + circling stars on every peer
	set(value):
		var was := stunned
		stunned = value
		if is_node_ready() and value != was:
			_on_stun_changed()

var _anim: AnimationPlayer
var _model: Node3D
var _played: StringName = &""
var _health_bar: Node3D
var _zone: MeshInstance3D
var _zone_tween: Tween
var _attack_cd := 0.0
var _lock_t := 1.0  # time spent rising out of the ground
var _dying := false
var _stars: Node3D
var damage_by := {}  # host only: peer id -> damage dealt, for damage-weighted XP
var _waypoint := Vector3.ZERO  # host, campaign levels: next point on the path to the target
var _repath_t := 0.0


static func cost(k: int) -> int:
	return KINDS[k][4]


func _ready() -> void:
	_build_model()
	_health_bar = HEALTH_BAR.new()
	_health_bar.position = Vector3(0, 2.7 * (CHAMPION_SCALE if kind == CHAMPION else 1.0), 0)
	add_child(_health_bar)
	_zone = FX.make_zone(self, ATTACK_REACH, ATTACK_MIN_DOT, ATTACK_INNER, Color(0.95, 0.15, 0.1, 0.0))
	_stars = FX.make_stars(self, Vector3(0, 2.35, 0))
	max_hp = KINDS[kind][1]
	if multiplayer.is_server():
		hp = max_hp


func is_dying() -> bool:
	return _dying


func _build_model() -> void:
	if _model:
		_model.queue_free()
	var scene: PackedScene = load("res://assets/kaykit/skeletons/%s.glb" % KINDS[kind][0])
	_model = scene.instantiate()
	if kind == CHAMPION:
		_model.scale = Vector3.ONE * CHAMPION_SCALE
	$Visual.add_child(_model)
	_played = &""
	_anim = _model.find_child("AnimationPlayer", true, false)
	if _anim:
		for loop_name: StringName in LOOPING:
			if _anim.has_animation(loop_name):
				_anim.get_animation(loop_name).loop_mode = Animation.LOOP_LINEAR


func _physics_process(delta: float) -> void:
	if multiplayer.is_server():
		_think(delta)
	# Play each requested animation once; one-shots (attack, death) hold their last frame.
	if _anim and anim_name != _played and _anim.has_animation(anim_name):
		_anim.play(anim_name, 0.12)
		_played = anim_name


func _on_damaged() -> void:
	_health_bar.show_value(float(hp) / float(max(max_hp, 1)))
	FX.flash($Visual, self)
	# Stagger: restart the hit reaction on every peer, even on back-to-back hits.
	if hp > 0 and _anim and _anim.has_animation(&"Hit_A"):
		_anim.play(&"Hit_A", 0.05)
		_anim.seek(0.0, true)
		_played = &"Hit_A"


func _show_telegraph() -> void:
	var mat: StandardMaterial3D = _zone.material_override
	if _zone_tween and _zone_tween.is_valid():
		_zone_tween.kill()
	_zone.visible = false
	mat.albedo_color.a = 0.0
	# Nothing during the wind-up: the zone appears only at the moment of impact, then fades.
	_zone_tween = create_tween()
	_zone_tween.tween_interval(ATTACK_HIT_DELAY)
	_zone_tween.tween_callback(func() -> void: _zone.visible = true)
	_zone_tween.tween_property(mat, "albedo_color:a", 0.5, 0.03)
	_zone_tween.tween_property(mat, "albedo_color:a", 0.0, 0.25)
	_zone_tween.tween_callback(func() -> void: _zone.visible = false)
	# Restart the attack animation on every peer, even if the last swing used the same one.
	if _anim and _anim.has_animation(KINDS[kind][5]):
		_anim.play(KINDS[kind][5], 0.08)
		_anim.seek(0.0, true)
		_played = KINDS[kind][5]


func _think(delta: float) -> void:
	_attack_cd -= delta
	_lock_t -= delta
	if stunned and _lock_t <= 0.0:
		stunned = false
	if _dying or _lock_t > 0.0:
		velocity = Vector3.ZERO
		return
	var arena: Node = get_tree().current_scene.get("arena")
	var in_level: bool = arena != null and arena.is_level()
	var target := _nearest_player(AGGRO_RANGE if in_level else INF)
	if target == null:
		anim_name = &"Idle"
		return
	var to: Vector3 = target.global_position - global_position
	to.y = 0.0
	rotation.y = atan2(to.x, to.z)
	if to.length() > ENGAGE_RANGE:
		var goal := target.global_position
		if in_level:
			# Walls between rooms: follow the tile path, refreshed a few times a second.
			_repath_t -= delta
			if _repath_t <= 0.0 or Vector2(_waypoint.x - global_position.x, _waypoint.z - global_position.z).length() < 0.6:
				_waypoint = arena.next_waypoint(global_position, goal)
				_repath_t = REPATH_TIME
			goal = _waypoint
		var move := goal - global_position
		move.y = 0.0
		if move.length() > 0.05:
			rotation.y = atan2(move.x, move.z)
		velocity = move.normalized() * float(KINDS[kind][2])
		anim_name = &"Running_A"
		move_and_slide()
		position.y = 0.0
	elif _attack_cd <= 0.0:
		_attack()
	else:
		anim_name = &"Idle"


func _attack() -> void:
	_attack_cd = ATTACK_COOLDOWN
	_lock_t = 0.7
	anim_name = KINDS[kind][5]
	attack_seq += 1  # replicated: shows the telegraph and swing on every peer
	await get_tree().create_timer(ATTACK_HIT_DELAY).timeout
	if _dying or stunned or not is_inside_tree():
		return
	var forward := Vector3(sin(rotation.y), 0.0, cos(rotation.y))
	for p in get_tree().get_nodes_in_group("players"):
		if p.hp <= 0:
			continue
		var d: Vector3 = p.global_position - global_position
		d.y = 0.0
		var dist := d.length()
		if dist <= ATTACK_REACH and (dist < ATTACK_INNER or forward.dot(d / dist) >= ATTACK_MIN_DOT):
			p.receive_damage.rpc_id(p.name.to_int(), int(KINDS[kind][3]), global_position, String(name))


func _nearest_player(max_dist := INF) -> Node3D:
	var best: Node3D = null
	var best_d := max_dist * max_dist
	for p in get_tree().get_nodes_in_group("players"):
		if p.hp <= 0:
			continue
		var d: float = global_position.distance_squared_to(p.global_position)
		if d < best_d:
			best_d = d
			best = p
	return best


## Host only. Called by Main when a player's swing connects.
func apply_damage(amount: int, attacker: int = 0) -> void:
	if _dying:
		return
	var dealt := mini(amount, hp)
	if attacker != 0:
		damage_by[attacker] = damage_by.get(attacker, 0) + dealt
	hp = max(hp - amount, 0)
	if hp == 0:
		_dying = true
		stunned = false
		get_tree().current_scene.award_xp(XP_REWARD[kind], damage_by)
		anim_name = &"Death_A"
		$CollisionShape3D.set_deferred("disabled", true)
		await get_tree().create_timer(1.6).timeout
		if is_inside_tree():
			queue_free()
	elif not stunned:
		anim_name = &"Hit_A"
		_lock_t = maxf(_lock_t, HIT_STUN)


## Host only. A Knight parried this enemy: it can't move or attack for `duration` seconds.
func stun(duration: float) -> void:
	if _dying:
		return
	_lock_t = maxf(_lock_t, duration)
	anim_name = STUN_ANIM
	if stunned:
		_on_stun_changed()  # parried again while stunned: flash again
	stunned = true


func _on_stun_changed() -> void:
	_stars.visible = stunned
	if stunned:
		FX.flash($Visual, self, 0.45, 1.0)
