extends CharacterBody3D
## Player: isometric movement, dodge roll, melee attack and block.
## Stats come from the local Progress autoload (level, stat graph) and are applied on the owner.
## Each peer owns and simulates its own player (prototype: client-authoritative movement).
## The host resolves hits on enemies; enemies damage players through receive_damage().

const FX := preload("res://scripts/combat_fx.gd")

const SPEED := 6.0
const DODGE_SPEED := 12.0     # dodge distance = speed x time = 2.4 m (was 4.8 m)
const DODGE_TIME := 0.2
const DODGE_COOLDOWN := 0.8
const ATTACK_COOLDOWN := 0.55
const ATTACK_DAMAGE := 25
const HIT_STUN := 0.3
const MAX_HP := 100           # base; the real max comes from Progress.stats().hp
const RESPAWN_TIME := 3.0
const CRIT_MULT := 1.5

## Block (hold right mouse / K): slows you, stops all damage from the front half, and a blocked hit
## staggers you for half as long as a real hit (recovers twice as fast).
const BLOCK_SPEED_MULT := 0.4
const BLOCK_MIN_DOT := 0.0    # attacker must be in front: dot(facing, to_attacker) > this
const BLOCK_STUN := HIT_STUN / 2.0

## Sword sweep timing, used by the host's hit check (main.gd).
## SWING_CURVE is the sword tip's angle (degrees, 0 = straight ahead, + = character's left) over time
## in ATTACK_ANIM, sampled from the KayKit animation: wind-up until 0.20 s, sweep left->right until 0.40 s.
## An enemy is hit at the moment the sweep passes its angle, if it is within MELEE_RANGE.
const ATTACK_ANIM := &"1H_Melee_Attack_Slice_Horizontal"
const SWING_CURVE := [[0.20, 63.0], [0.25, 11.0], [0.30, -42.0], [0.35, -68.0], [0.40, -79.0]]
const MELEE_RANGE := 2.6
const MELEE_INNER := 0.8      # enemies this close are hit at mid-swing regardless of angle

const MODELS := ["Knight", "Barbarian", "Mage", "Rogue", "Rogue_Hooded"]
const MODEL_NAMES := ["Knight", "Barbarian", "Mage", "Rogue", "Hooded Rogue"]  # shown in the main menu
## Extra weapons baked into the KayKit models; each model keeps one loadout visible.
const HIDDEN_PARTS := ["1H_Sword_Offhand", "Badge_Shield", "Rectangle_Shield", "Spike_Shield", "2H_Sword",
	"1H_Axe_Offhand", "2H_Axe", "Mug", "Spellbook_open", "2H_Staff", "1H_Crossbow", "2H_Crossbow", "Throwable"]
const LOOPING := [&"Idle", &"Running_A", &"Blocking"]
const WEAPONS := ["1H_Sword", "1H_Axe", "1H_Wand", "Knife"]  # the weapon each model keeps visible

## Slash trail: a white ribbon left behind by the blade during the sweep only (nothing in the wind-up).
const TRAIL_LIFE := 0.16       # seconds a trail segment stays visible
const TRAIL_BASE := 0.35       # where the ribbon starts along the weapon (0 = grip end, 1 = tip)

# Replicated (see Sync node in player.tscn).
var hp: int = MAX_HP:
	set(value):
		var took_damage := value < hp
		hp = value
		if took_damage and is_node_ready():
			_on_damaged()
var anim_name: StringName = &"Idle"
var attack_seq: int = 0:  # bumps every swing so other peers replay it and draw the arc
	set(value):
		attack_seq = value
		if is_node_ready() and value > 0 and not is_multiplayer_authority():
			_show_swing()
var display_name: String = "":
	set(value):
		display_name = value
		_update_tag()
var block_seq: int = 0:  # bumps on every blocked hit so all peers replay the block reaction
	set(value):
		block_seq = value
		if is_node_ready() and value > 0:
			_on_blocked()
var level: int = 1:
	set(value):
		level = value
var character: int = 0:  # index into MODELS, chosen in the main menu (looks only)
	set(value):
		var changed := value != character
		character = value
		if changed and is_node_ready():
			_build_model()
		_update_tag()

var spawn_point := Vector3.ZERO
var _anim: AnimationPlayer
var _played: StringName = &""
var _weapon: MeshInstance3D     # the visible weapon mesh (sword, axe, wand or knife)
var _trail: MeshInstance3D      # white slash trail, world-space ribbon behind the blade
var _trail_pts: Array = []      # [base: Vector3, tip: Vector3, age: float], newest last
var _swing_t := -1.0            # time since the current swing started; < 0 = no swing
var _dodge_t := 0.0
var _dodge_cd := 0.0
var _attack_cd := 0.0
var _lock_t := 0.0
var _dodge_dir := Vector3.FORWARD
var _dead := false
var _blocking := false
var max_hp := MAX_HP
# Multipliers from stats (owner only).
var _speed_mult := 1.0
var _dmg_mult := 1.0
var _crit := 0.05
var _aspd_mult := 1.0
var _armor := 0.0


func _enter_tree() -> void:
	set_multiplayer_authority(name.to_int())


func _ready() -> void:
	add_to_group("players")
	_build_model()
	_trail = MeshInstance3D.new()
	_trail.top_level = true  # vertices are written in world space
	_trail.mesh = ImmediateMesh.new()
	_trail.material_override = _trail_material()
	_trail.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_trail)
	_update_tag()
	if is_multiplayer_authority():
		# The owner places itself: spawn-time position from the host is not applied to owner-synced nodes.
		global_position = get_tree().current_scene.arena.player_spawn_point(get_index())
		display_name = Net.local_name
		character = Net.local_character
		Progress.changed.connect(_apply_stats)
		_apply_stats()
		hp = max_hp
	spawn_point = global_position


func _update_tag() -> void:
	if is_node_ready():
		$NameTag.text = "Lv %d  %s" % [level, display_name]


## Owner: pull totals from the stat graph into gameplay numbers.
func _apply_stats() -> void:
	var st := Progress.stats()
	level = Progress.level
	max_hp = maxi(1, int(st.get("hp", MAX_HP)))
	hp = mini(hp, max_hp)
	_speed_mult = maxf(0.2, 1.0 + st.get("speed", 0.0) / 100.0)
	_dmg_mult = maxf(0.1, 1.0 + (st.get("dmg", 0.0) + st.get("melee", 0.0)) / 100.0)
	_crit = clampf(st.get("crit", 5.0) / 100.0, 0.0, 1.0)
	_aspd_mult = maxf(0.2, 1.0 + st.get("aspd", 0.0) / 100.0)
	_armor = st.get("armor", 0.0)


func _ui_open() -> bool:
	var main := get_tree().current_scene
	return main != null and main.get("ui_open") == true


func is_dead() -> bool:
	return _dead


## A character model with the extra baked-in weapons hidden (also used by the menu preview).
static func make_model(index: int) -> Node3D:
	var scene: PackedScene = load("res://assets/kaykit/characters/%s.glb" % MODELS[clampi(index, 0, MODELS.size() - 1)])
	var model: Node3D = scene.instantiate()
	for part: String in HIDDEN_PARTS:
		var node := model.find_child(part, true, false)
		if node is Node3D:
			node.visible = false
	return model


func _build_model() -> void:
	for c in $Visual.get_children():
		$Visual.remove_child(c)
		c.queue_free()
	_weapon = null
	_played = &""
	var model := make_model(character)
	$Visual.add_child(model)
	for weapon_name in WEAPONS:
		var w := model.find_child(weapon_name, true, false)
		if w is MeshInstance3D and w.visible:
			_weapon = w
			break
	_anim = model.find_child("AnimationPlayer", true, false)
	if _anim:
		for loop_name: StringName in LOOPING:
			if _anim.has_animation(loop_name):
				_anim.get_animation(loop_name).loop_mode = Animation.LOOP_LINEAR


func _physics_process(delta: float) -> void:
	if is_multiplayer_authority():
		_local_control(delta)
	# Play each requested animation once; one-shots (attack, death) hold their last frame.
	if _anim and anim_name != _played and _anim.has_animation(anim_name):
		_anim.play(anim_name, 0.12)
		_played = anim_name


func _local_control(delta: float) -> void:
	_attack_cd -= delta
	_dodge_cd -= delta
	_lock_t -= delta
	if _dead:
		return
	var dir := _input_direction()
	var ui := _ui_open()
	if _dodge_t > 0.0:
		_dodge_t -= delta
		velocity = _dodge_dir * DODGE_SPEED
	else:
		var was_blocking := _blocking
		_blocking = not ui and Input.is_action_pressed("block") and (_lock_t <= 0.0 or was_blocking)
		if not ui and Input.is_action_just_pressed("dodge") and _dodge_cd <= 0.0:
			_blocking = false
			_dodge_dir = dir if dir.length() > 0.1 else facing()
			_dodge_t = DODGE_TIME
			_dodge_cd = DODGE_COOLDOWN
			_lock_t = DODGE_TIME
			_face(_dodge_dir)
			anim_name = &"Dodge_Forward"
		elif not ui and not _blocking and Input.is_action_just_pressed("attack") and _attack_cd <= 0.0:
			_attack()
		var speed := SPEED * _speed_mult * (0.3 if _lock_t > 0.0 else 1.0) * (BLOCK_SPEED_MULT if _blocking else 1.0)
		velocity = dir * speed
		if _blocking:
			_face_mouse()  # hold the shield toward the cursor
			if _lock_t <= 0.0:
				anim_name = &"Blocking"
		elif _lock_t <= 0.0:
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


func _face_mouse() -> void:
	var aim: Variant = _mouse_ground_point()
	if aim != null:
		var to: Vector3 = aim - global_position
		to.y = 0.0
		if to.length() > 0.2:
			_face(to.normalized())


func _attack() -> void:
	_face_mouse()
	_attack_cd = ATTACK_COOLDOWN / _aspd_mult
	_lock_t = 0.45
	anim_name = ATTACK_ANIM
	attack_seq += 1
	_show_swing()
	await get_tree().create_timer(swing_start()).timeout
	if not _dead and is_inside_tree():
		var dmg := ATTACK_DAMAGE * _dmg_mult
		if randf() < _crit:
			dmg *= CRIT_MULT
		get_tree().current_scene.request_melee.rpc_id(1, global_position, facing(), int(round(dmg)))


## Runs on every peer when hp drops: white flash, and the stagger animation restarts even on back-to-back hits.
func _on_damaged() -> void:
	FX.flash($Visual, self)
	if hp > 0 and _anim and _anim.has_animation(&"Hit_A"):
		_anim.play(&"Hit_A", 0.05)
		_anim.seek(0.0, true)
		_played = &"Hit_A"


func _on_blocked() -> void:
	if _anim and _anim.has_animation(&"Block_Hit"):
		_anim.play(&"Block_Hit", 0.05)
		_anim.seek(0.0, true)
		_played = &"Block_Hit"


## Host -> owner: XP for a kill (see main.gd _award_xp).
@rpc("any_peer", "call_local", "reliable")
func gain_xp(amount: int) -> void:
	if multiplayer.get_remote_sender_id() != 1 or not is_multiplayer_authority():
		return
	Progress.add_xp(amount)


## Restarts the swing animation; the slash trail follows the blade once the sweep begins.
func _show_swing() -> void:
	if _anim and _anim.has_animation(ATTACK_ANIM):
		_anim.play(ATTACK_ANIM, 0.08)
		_anim.seek(0.0, true)
		_played = ATTACK_ANIM
	_swing_t = 0.0


static func swing_start() -> float:
	return SWING_CURVE[0][0]


static func swing_end() -> float:
	return SWING_CURVE[-1][0]


## Sword angle (degrees) at time t into the attack animation.
static func swing_angle_at(t: float) -> float:
	if t <= SWING_CURVE[0][0]:
		return SWING_CURVE[0][1]
	for i in range(1, SWING_CURVE.size()):
		var a: Array = SWING_CURVE[i - 1]
		var b: Array = SWING_CURVE[i]
		if t <= b[0]:
			return lerpf(a[1], b[1], (t - a[0]) / (b[0] - a[0]))
	return SWING_CURVE[-1][1]


## Time into the attack animation when the sweep reaches `angle`, or -1 if the sweep never covers it.
static func swing_time_for(angle: float) -> float:
	for i in range(1, SWING_CURVE.size()):
		var a: Array = SWING_CURVE[i - 1]
		var b: Array = SWING_CURVE[i]
		if angle <= a[1] and angle >= b[1]:
			return lerpf(a[0], b[0], (a[1] - angle) / (a[1] - b[1]))
	return -1.0


func _process(delta: float) -> void:
	if _swing_t >= 0.0:
		_swing_t += delta
		# Record the blade only while it is actually sweeping.
		if _weapon and _swing_t >= swing_start() and _swing_t <= swing_end() + 0.03:
			_trail_pts.append([_blade_point(TRAIL_BASE), _blade_point(1.0), 0.0])
		if _swing_t > swing_end() + TRAIL_LIFE + 0.05:
			_swing_t = -1.0
	for p in _trail_pts:
		p[2] += delta
	while not _trail_pts.is_empty() and _trail_pts[0][2] > TRAIL_LIFE:
		_trail_pts.pop_front()
	_draw_trail()


## A point along the weapon in world space (0 = grip end, 1 = tip), from the mesh's long axis.
func _blade_point(along: float) -> Vector3:
	var box := _weapon.get_aabb()
	var local := box.position + Vector3(box.size.x * 0.5, box.size.y * along, box.size.z * 0.5)
	return _weapon.global_transform * local


## Ribbon between consecutive blade samples: bright and opaque at the blade, fading to nothing at the tail.
func _draw_trail() -> void:
	var im := _trail.mesh as ImmediateMesh
	im.clear_surfaces()
	if _trail_pts.size() < 2:
		return
	im.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	for p in _trail_pts:
		var a := clampf(1.0 - p[2] / TRAIL_LIFE, 0.0, 1.0)
		im.surface_set_color(Color(1, 1, 1, a * 0.25))
		im.surface_add_vertex(p[0])
		im.surface_set_color(Color(1, 1, 1, a * 0.9))
		im.surface_add_vertex(p[1])
	im.surface_end()


func _trail_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.render_priority = 2
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.vertex_color_use_as_albedo = true
	m.albedo_color = Color(1, 1, 1, 1)
	return m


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
## from_pos is the attacker's position (used for blocking).
@rpc("any_peer", "call_local", "reliable")
func receive_damage(amount: int, from_pos: Vector3) -> void:
	if multiplayer.get_remote_sender_id() != 1:
		return
	if not is_multiplayer_authority() or _dead or _dodge_t > 0.0:
		return
	var to_attacker := from_pos - global_position
	to_attacker.y = 0.0
	if _blocking and to_attacker.length() > 0.01 and facing().dot(to_attacker.normalized()) > BLOCK_MIN_DOT:
		anim_name = &"Block_Hit"
		_lock_t = BLOCK_STUN
		block_seq += 1
		return
	# Armor: 50 armor halves damage; negative armor increases it.
	var reduced := amount * 50.0 / maxf(10.0, 50.0 + _armor)
	hp = max(hp - int(round(reduced)), 0)
	if hp == 0:
		_die()
	else:
		anim_name = &"Hit_A"
		_lock_t = HIT_STUN


func _die() -> void:
	_dead = true
	velocity = Vector3.ZERO
	anim_name = &"Death_A"
	await get_tree().create_timer(RESPAWN_TIME).timeout
	if not is_inside_tree():
		return
	hp = max_hp
	global_position = spawn_point
	_dead = false
	anim_name = &"Idle"
