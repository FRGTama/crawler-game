extends CharacterBody3D
## Skeleton enemy. The host runs the AI; other peers only show the replicated state.
## Attacks show their real hitbox as a red zone at the moment of impact (nothing during the wind-up).
## Elites (non-champion skeletons with `elite` buff bits, rolled by challenge.gd) are bigger, glow in one
## colour per buff (ring + light on every peer), show "Elite" over the health bar and give more XP.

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

## Elite buffs: bits of `elite`. Champions never become elites.
const ELITE_HEALTH := 1
const ELITE_DAMAGE := 2
const ELITE_REACH := 4
const ELITE_SPEED := 8
const ELITE_BUFFS := [ELITE_HEALTH, ELITE_DAMAGE, ELITE_REACH, ELITE_SPEED]
const ELITE_COLORS := {  # glow colour per buff (ring, light, label)
	ELITE_HEALTH: Color(0.3, 1.0, 0.35), ELITE_DAMAGE: Color(1.0, 0.22, 0.15),
	ELITE_REACH: Color(0.72, 0.35, 1.0), ELITE_SPEED: Color(0.25, 0.9, 1.0),
}
const ELITE_NAMES := {ELITE_HEALTH: "Health", ELITE_DAMAGE: "Damage", ELITE_REACH: "Reach", ELITE_SPEED: "Speed"}
const ELITE_HP_MULT := 2.2
const ELITE_DAMAGE_MULT := 1.6
const ELITE_REACH_MULT := 1.45     # attack reach (red zone) and engage range
const ELITE_SPEED_MULT := 1.45     # move speed
const ELITE_COOLDOWN_MULT := 0.65  # attack cooldown with the speed buff
const ELITE_SCALE := 1.15          # model size
const ELITE_XP_MULT := 2.5
const ELITE_LIGHT_ENERGY := 2.2
const ELITE_LIGHT_RANGE := 4.5

# Replicated (see Sync node in enemy.tscn).
var kind: int = 0:
	set(value):
		kind = value
		max_hp = _max_hp_for(value, elite)
		if is_node_ready():
			_build_model()
			_build_elite()
## Replicated at spawn (like kind): elite buff bits (ELITE_*), 0 = normal. Set it in spawn_enemy's setup.
var elite: int = 0:
	set(value):
		elite = value
		max_hp = _max_hp_for(kind, value)
		if is_node_ready():
			_build_model()
			_build_elite()
var max_hp: int = 40
var hp: int = 40:
	set(value):
		var took_damage := value < hp
		hp = value
		if took_damage and _health_bar and hp < max_hp:
			_on_damaged()
		if is_node_ready() and hp == 0:
			_set_corpse()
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
var consumed := false:
	set(value):
		consumed = value
		if value and is_node_ready():
			_show_remains()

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
var _pursuit_peer := -1
var leash_room := -1  # host: challenge room this enemy belongs to (only targets players inside it while sealed)
var _elite_fx: Node3D  # rings + lights, one per buff
var _elite_lights: Array[OmniLight3D] = []
var _elite_label: Label3D
var _glow_t := 0.0


static func cost(k: int) -> int:
	return KINDS[k][4]


static func _max_hp_for(k: int, buffs: int) -> int:
	var base: int = KINDS[k][1]
	if k != CHAMPION and buffs & ELITE_HEALTH:
		return int(round(base * ELITE_HP_MULT))
	return base


## Elite buff bits in effect (champions ignore them).
func buffs() -> int:
	return 0 if kind == CHAMPION else elite


func is_elite() -> bool:
	return buffs() != 0


func attack_reach() -> float:
	return ATTACK_REACH * (ELITE_REACH_MULT if buffs() & ELITE_REACH else 1.0)


func engage_range() -> float:
	return ENGAGE_RANGE * (ELITE_REACH_MULT if buffs() & ELITE_REACH else 1.0)


func move_speed() -> float:
	return float(KINDS[kind][2]) * (ELITE_SPEED_MULT if buffs() & ELITE_SPEED else 1.0)


func attack_damage() -> int:
	return int(round(KINDS[kind][3] * (ELITE_DAMAGE_MULT if buffs() & ELITE_DAMAGE else 1.0)))


func attack_cooldown() -> float:
	return ATTACK_COOLDOWN * (ELITE_COOLDOWN_MULT if buffs() & ELITE_SPEED else 1.0)


func xp_reward() -> int:
	return int(round(XP_REWARD[kind] * (ELITE_XP_MULT if is_elite() else 1.0)))


func _ready() -> void:
	_build_model()
	_health_bar = HEALTH_BAR.new()
	add_child(_health_bar)
	_stars = FX.make_stars(self, Vector3(0, 2.35, 0))
	_build_elite()
	max_hp = _max_hp_for(kind, elite)
	if multiplayer.is_server():
		hp = max_hp
	if hp <= 0:
		_set_corpse()
	if consumed:
		_show_remains()


func is_dying() -> bool:
	return _dying or hp <= 0


func _set_corpse() -> void:
	$CollisionShape3D.set_deferred("disabled", true)
	_health_bar.hide()
	if _elite_fx:
		_elite_fx.hide()
	set_process(false)


func _show_remains() -> void:
	if _model:
		$Visual.remove_child(_model)
		_model.queue_free()
	var scene := preload("res://assets/kaykit/skeletons/Skeleton_Minion.glb")
	_model = scene.instantiate()
	$Visual.add_child(_model)
	_anim = _model.find_child("AnimationPlayer", true, false)
	if _anim and _anim.has_animation(&"Skeletons_Inactive_Floor_Pose"):
		_anim.play(&"Skeletons_Inactive_Floor_Pose")
	set_physics_process(false)


func _build_model() -> void:
	if _model:
		_model.queue_free()
	var scene: PackedScene = load("res://assets/kaykit/skeletons/%s.glb" % KINDS[kind][0])
	_model = scene.instantiate()
	if kind == CHAMPION:
		_model.scale = Vector3.ONE * CHAMPION_SCALE
	elif is_elite():
		_model.scale = Vector3.ONE * ELITE_SCALE
	$Visual.add_child(_model)
	_played = &""
	_anim = _model.find_child("AnimationPlayer", true, false)
	if _anim:
		for loop_name: StringName in LOOPING:
			if _anim.has_animation(loop_name):
				_anim.get_animation(loop_name).loop_mode = Animation.LOOP_LINEAR


## Health bar height, the red zone (its size follows the reach buff) and the elite glow: one ground ring
## and one coloured light per buff, plus an "Elite" label over the health bar. Runs on every peer.
func _build_elite() -> void:
	var scale_y := CHAMPION_SCALE if kind == CHAMPION else (ELITE_SCALE if is_elite() else 1.0)
	if _health_bar:
		_health_bar.position = Vector3(0, 2.7 * scale_y, 0)
	if _zone:
		if _zone_tween and _zone_tween.is_valid():
			_zone_tween.kill()
		_zone.queue_free()
	_zone = FX.make_zone(self, attack_reach(), ATTACK_MIN_DOT, ATTACK_INNER, Color(0.95, 0.15, 0.1, 0.0))
	if _elite_fx:
		_elite_fx.queue_free()
		_elite_fx = null
	_elite_lights.clear()
	_elite_label = null
	if not is_elite():
		return
	_elite_fx = Node3D.new()
	_elite_fx.name = "EliteFx"
	add_child(_elite_fx)
	var colors: Array[Color] = []
	for b: int in ELITE_BUFFS:
		if buffs() & b:
			colors.append(ELITE_COLORS[b])
	for k in colors.size():
		var col := colors[k]
		var ring := MeshInstance3D.new()
		var torus := TorusMesh.new()
		torus.inner_radius = 0.72 + 0.26 * k
		torus.outer_radius = torus.inner_radius + 0.1
		torus.rings = 32
		ring.mesh = torus
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = col
		mat.emission_enabled = true
		mat.emission = col
		mat.emission_energy_multiplier = 2.0
		ring.material_override = mat
		ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		ring.position.y = 0.06 + 0.02 * k
		_elite_fx.add_child(ring)
		var light := OmniLight3D.new()
		light.light_color = col
		light.light_energy = ELITE_LIGHT_ENERGY
		light.omni_range = ELITE_LIGHT_RANGE
		light.shadow_enabled = false
		var side := 0.0 if colors.size() == 1 else (-0.45 if k == 0 else 0.45)
		light.position = Vector3(side, 1.3 * scale_y, 0.0)
		_elite_fx.add_child(light)
		_elite_lights.append(light)
	_elite_label = Label3D.new()
	_elite_label.text = "Elite"
	_elite_label.font_size = 40
	_elite_label.pixel_size = 0.01
	_elite_label.outline_size = 10
	_elite_label.modulate = colors[0]
	_elite_label.outline_modulate = colors[colors.size() - 1].darkened(0.75)
	_elite_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_elite_label.no_depth_test = true
	_elite_label.render_priority = 4
	_elite_label.position = Vector3(0, 2.7 * scale_y + 0.32, 0)
	_elite_fx.add_child(_elite_label)


func _process(delta: float) -> void:
	if _elite_lights.is_empty():
		return
	_glow_t += delta
	for k in _elite_lights.size():  # slow pulse, offset per buff
		_elite_lights[k].light_energy = ELITE_LIGHT_ENERGY * (0.75 + 0.25 * sin(_glow_t * 3.0 + k * PI))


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
	var target := _nearest_player(AGGRO_RANGE if in_level else INF, arena if in_level else null)
	var target_peer := target.name.to_int() if target != null else -1
	if target_peer != _pursuit_peer:
		_pursuit_peer = target_peer
		_repath_t = 0.0
	if target == null:
		velocity = Vector3.ZERO
		anim_name = &"Idle"
		return
	var to: Vector3 = target.global_position - global_position
	to.y = 0.0
	rotation.y = atan2(to.x, to.z)
	if to.length() > engage_range():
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
		velocity = move.normalized() * move_speed()
		anim_name = &"Running_A"
		move_and_slide()
		position.y = 0.0
	elif _attack_cd <= 0.0:
		_attack()
	else:
		anim_name = &"Idle"


func _attack() -> void:
	_attack_cd = attack_cooldown()
	_lock_t = 0.7
	anim_name = KINDS[kind][5]
	attack_seq += 1  # replicated: shows the telegraph and swing on every peer
	await get_tree().create_timer(ATTACK_HIT_DELAY).timeout
	if _dying or stunned or not is_inside_tree():
		return
	var forward := Vector3(sin(rotation.y), 0.0, cos(rotation.y))
	var reach := attack_reach()
	var demon := _berserk_peer()
	for p in get_tree().get_nodes_in_group("players"):
		if not _attackable(p, demon):
			continue
		var d: Vector3 = p.global_position - global_position
		d.y = 0.0
		var dist := d.length()
		if dist <= reach and (dist < ATTACK_INNER or forward.dot(d / dist) >= ATTACK_MIN_DOT):
			p.receive_damage.rpc_id(p.name.to_int(), attack_damage(), global_position, String(name))


## Leash: while this enemy's challenge room is sealed it only targets players inside that room.
func _nearest_player(max_dist := INF, arena: Node = null) -> Node3D:
	var best: Node3D = null
	var best_d := max_dist * max_dist
	var leashed := false
	if leash_room >= 0 and arena != null:
		var ch = get_tree().current_scene.get("challenge")
		leashed = ch != null and ch.is_sealed(leash_room)
	var demon := _berserk_peer()
	for p in get_tree().get_nodes_in_group("players"):
		if not _attackable(p, demon):
			continue
		if leashed and arena.room_at(p.global_position) != leash_room:
			continue
		var d: float = global_position.distance_squared_to(p.global_position)
		if d < best_d:
			best_d = d
			best = p
	return best


func _berserk_peer() -> int:
	var imposter: Node = get_tree().current_scene.get("imposter")
	return imposter.demon_peer if imposter != null else -1


func _attackable(player: Node3D, demon: int) -> bool:
	return not player.is_dead() and player.name.to_int() != demon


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
		var main := get_tree().current_scene
		if main.has_method("on_enemy_died"):
			main.on_enemy_died(self)
		main.award_xp(xp_reward(), damage_by)
		anim_name = &"Death_A"
		if main.lobby_mode == "spy" and main.state == main.State.LEVEL:
			return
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
