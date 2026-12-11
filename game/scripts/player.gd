extends CharacterBody3D
## Player: isometric movement, dodge roll, a class-specific auto attack (left click) and ability (right click).
## Classes: Knight, Barbarian, Mage, Rogue, Archer (picked in the main menu). See CLASSES and the class sections below.
## Stats and class-ability upgrades come from the local Progress autoload.
## Each peer owns and simulates its own player (prototype: client-authoritative movement).
## The host resolves hits on enemies (main.gd); enemies damage players through receive_damage().

const FX := preload("res://scripts/combat_fx.gd")
const DEMON_MODEL := preload("res://scripts/demon_model.gd")
const CLAW_ANIM := &"1H_Melee_Attack_Slice_Horizontal"
const TAIL_ANIM := &"2H_Melee_Attack_Spin"

enum Cls { KNIGHT, BARBARIAN, MAGE, ROGUE, ARCHER }
## Replicated visual state of the current ability, so every peer draws the same effect.
enum Fx { NONE, CHARGING, CHARGED, DASH, SPIN }

const SPEED := 6.0
const DEMON_RUN_MULTIPLIER := 1.2
const DODGE_SPEED := 12.0     # dodge distance = speed x time = 2.4 m
const DODGE_TIME := 0.2
const DODGE_COOLDOWN := 0.8
const HIT_STUN := 0.3
const MAX_HP := 100           # base; the real max comes from Progress.stats().hp
const RESPAWN_TIME := 3.0     # practice room only; in campaign levels players are downed instead (revive.gd)
const CRIT_MULT := 1.5
const COMBAT_INPUTS: Array[StringName] = [&"attack", &"ability", &"dodge"]

## Downed / revive (rules and timings in revive.gd). down_state is replicated so every peer shows the body.
enum Down { UP, DOWNED, SKELETON, CORPSE }
const REVIVE := preload("res://scripts/revive.gd")
const REVIVE_INVULN := 1.5     # seconds of invulnerability after getting up
const STANDUP_SPEED := 2.0     # Lie_StandUp playback speed (2.33 s animation)
const SKELETON_MODEL := "res://assets/kaykit/skeletons/Skeleton_Minion.glb"
const SKELETON_POSE := &"Skeletons_Inactive_Floor_Pose"
const DOWN_COLOR := Color(1.0, 0.3, 0.25)
const BONES_COLOR := Color(0.8, 0.8, 0.75)

## Mana: max comes from Progress.stats().mana (base 100). Regenerates all the time.
const MANA_REGEN := 7.0       # per second

## One entry per class. model: KayKit character; weapon: the one weapon mesh kept visible (slash trail, hits);
## keep: other baked-in parts left visible. Every other part in WEAPON_PARTS is hidden.
const CLASSES := [
	{name = "Knight", model = "Knight", weapon = "1H_Sword", keep = ["Round_Shield"],
		desc = "Sword slash. Right click: block (Knight only). Raise it just before a hit to parry and stun."},
	{name = "Barbarian", model = "Barbarian", weapon = "2H_Axe", keep = [],
		desc = "Slow, heavy axe. 3-hit combo: sweep, chop, spin. Right click: whirlwind toward the cursor."},
	{name = "Mage", model = "Mage", weapon = "1H_Wand", keep = ["Spellbook"],
		desc = "Magic missiles. Right click: hold to charge a big missile, release after the flash."},
	{name = "Rogue", model = "Rogue", weapon = "Knife", keep = ["Knife_Offhand"],
		desc = "Fast knife slashes. Right click: dash through enemies, cutting them; untouchable while dashing."},
	{name = "Archer", model = "Rogue_Hooded", weapon = "2H_Crossbow", keep = [],
		desc = "Shoots arrows. Right click: 3 quick arrows; auto attacks pause briefly after."},
]
const WEAPON_PARTS := ["1H_Sword_Offhand", "Badge_Shield", "Rectangle_Shield", "Round_Shield", "Spike_Shield",
	"1H_Sword", "2H_Sword", "1H_Axe_Offhand", "Barbarian_Round_Shield", "1H_Axe", "2H_Axe", "Mug",
	"Spellbook", "Spellbook_open", "1H_Wand", "2H_Staff", "Knife_Offhand", "Knife", "1H_Crossbow",
	"2H_Crossbow", "Throwable"]
const LOOPING := [&"Idle", &"Running_A", &"Blocking", &"Spellcasting", &"2H_Melee_Attack_Spinning", &"2H_Melee_Idle", &"Unarmed_Idle"]

## Melee swings. curve: the weapon tip's angle (degrees, 0 = straight ahead, + = character's left) over
## animation time, sampled from the KayKit animations (tools/measure.gd). speed: playback speed; real time =
## animation time / speed. An enemy within `range` is hit when the sweep passes its angle; enemies within
## `inner` are hit mid-sweep. trail: animation time window when the slash trail is drawn.
enum Swing { KNIGHT_SLASH, ROGUE_SLASH, BARB_SWEEP, BARB_CHOP, BARB_SPIN }
const SWINGS := [
	{anim = &"1H_Melee_Attack_Slice_Horizontal", speed = 1.0, range = 2.6, inner = 0.8, trail = [0.20, 0.40],
		curve = [[0.20, 63.0], [0.25, 11.0], [0.30, -42.0], [0.35, -68.0], [0.40, -79.0]]},
	{anim = &"1H_Melee_Attack_Slice_Horizontal", speed = 1.7, range = 2.3, inner = 0.8, trail = [0.20, 0.40],
		curve = [[0.20, 51.0], [0.25, 0.0], [0.30, -47.0], [0.35, -69.0], [0.40, -79.0]]},
	# Side sweep with the axe.
	{anim = &"2H_Melee_Attack_Slice", speed = 1.0, range = 2.9, inner = 0.9, trail = [0.34, 0.60],
		curve = [[0.35, 89.0], [0.40, 22.0], [0.45, -12.0], [0.50, -23.0], [0.60, -36.0]]},
	# Vertical chop: lands in a narrow cone in front at ~0.83 s of the animation.
	{anim = &"2H_Melee_Attack_Chop", speed = 1.15, range = 3.0, inner = 0.9, trail = [0.68, 0.88],
		curve = [[0.80, 35.0], [0.86, -35.0]]},
	# Spin: long wind-up (0.6 s), then one full turn hitting all around.
	{anim = &"2H_Melee_Attack_Spin", speed = 1.0, range = 3.0, inner = 0.9, trail = [0.60, 1.25],
		curve = [[0.62, 180.0], [0.65, 83.0], [0.70, 20.0], [0.75, -33.0], [0.80, -74.0], [0.85, -107.0],
			[0.90, -134.0], [0.95, -157.0], [1.00, -180.0]]},
]
## Slash trail: a white ribbon left behind by the blade during the sweep only (nothing in the wind-up).
const TRAIL_LIFE := 0.16       # seconds a trail segment stays visible
const TRAIL_BASE := 0.35       # where the ribbon starts along the weapon (0 = grip end, 1 = tip)

# ---- Knight: sword + block / parry
const KNIGHT_DAMAGE := 25
const KNIGHT_COOLDOWN := 0.55
const BLOCK_SPEED_MULT := 0.4
const BLOCK_MIN_DOT := 0.0     # attacker must be in front: dot(facing, to_attacker) > this
const BLOCK_STUN := HIT_STUN / 2.0
const BLOCK_REDUCTION := 0.8   # a normal block stops 80% of the damage
const BLOCK_MANA := 4.0        # mana per blocked hit; with less mana the guard breaks (full damage)
const PARRY_WINDOW := 0.5      # block raised at most this long before a hit lands = parry
const PARRY_STUN := 5.0        # seconds the parried enemy is stunned

# ---- Barbarian: 3-hit combo + whirlwind
const BARB_COMBO := [Swing.BARB_SWEEP, Swing.BARB_CHOP, Swing.BARB_SPIN]
const BARB_DAMAGE := [30, 34, 40]
const BARB_COOLDOWN := [0.75, 0.95, 1.45]   # until the next attack can start
const BARB_LOCK := [0.6, 0.85, 1.3]         # movement slowed while swinging
const BARB_COMBO_WINDOW := 0.8               # next attack within this long after the cooldown keeps the combo
const WHIRL_TIME := 2.0
const WHIRL_SPEED := 4.5
const WHIRL_TICK := 0.33       # one hit on everything in reach every half turn
const WHIRL_RADIUS := 2.6
const WHIRL_DAMAGE := 11
const WHIRL_MANA := 35.0
const WHIRL_COOLDOWN := 7.0

# ---- Mage: magic missile + charged missile
const MISSILE_DAMAGE := 20
const MISSILE_COOLDOWN := 0.7
const CHARGE_TIME := 1.0       # hold this long to reach the threshold (flash)
const CHARGE_SPEED_MULT := 0.45
const CHARGE_MANA := 30.0      # paid on launch (needed to start charging)
const FIZZLE_MANA := 8.0       # paid when released early
const FIZZLE_COOLDOWN := 2.5
const BIG_MISSILE_DAMAGE := 60
const BIG_MISSILE_COOLDOWN := 1.0

# ---- Rogue: fast knife + dash
const ROGUE_DAMAGE := 15
const ROGUE_COOLDOWN := 0.32
const DASH_DISTANCE := 6.0
const DASH_TIME := 0.22
const DASH_DAMAGE := 30
const DASH_WIDTH := 1.2        # enemies this close to the dash line are hit
const DASH_MANA := 25.0
const DASH_COOLDOWN := 4.0

# ---- Archer: arrows + triple shot
const ARROW_DAMAGE := 18
const ARROW_COOLDOWN := 0.6
const ARROW_DELAY := 0.1       # draw time before the arrow leaves
const SHOOT_ANIM_SPEED := 1.6
const VOLLEY_COUNT := 3
const VOLLEY_GAP := 0.14
const VOLLEY_MANA := 20.0
const VOLLEY_COOLDOWN := 5.0
const VOLLEY_ATTACK_LOCK := 0.8  # auto attacks also wait this long after the volley

const ATTACKS := [
	["Sword Slash", "sword"],
	["Axe Combo", "axe"],
	["Magic Missile", "missile"],
	["Knife Slash", "dagger"],
	["Crossbow", "crossbow"],
]
const ABILITIES := [
	["Block / Parry", "shield", "Hold to block. Time the guard to parry and stun."],
	["Whirlwind", "whirl", "Spin toward the cursor and damage nearby enemies."],
	["Charged Missile", "charge", "Hold to charge, then release to fire an explosive missile."],
	["Dash", "dash", "Dash through enemies while invulnerable."],
	["Triple Shot", "volley", "Fire three projectiles in rapid succession."],
]

# Replicated (see Sync node in player.tscn).
var hp: int = MAX_HP:
	set(value):
		var took_damage := value < hp
		hp = value
		if took_damage and is_node_ready():
			_on_damaged()
var anim_name: StringName = &"Idle"
var attack_seq: int = 0:  # bumps every swing (count * 8 + swing) so other peers replay it and draw the trail
	set(value):
		attack_seq = value
		if is_node_ready() and value > 0 and not is_multiplayer_authority():
			_show_swing(value % 8)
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
		_update_tag()
var character: int = 0:  # class index into CLASSES, chosen in the main menu
	set(value):
		var changed := value != character
		character = value
		if changed and is_node_ready():
			_build_model()
		_update_tag()
var fx_state: int = Fx.NONE:
	set(value):
		var old := fx_state
		fx_state = value
		if is_node_ready() and value != old:
			_on_fx_changed(old)
var down_state: int = Down.UP:  # Down: downed (revivable) or skeleton; set by the owner
	set(value):
		var old := down_state
		down_state = value
		if is_node_ready() and value != old:
			_apply_down_visual(true)
var down_left: int = 0:  # whole seconds until a downed body turns into a skeleton (owner counts down)
	set(value):
		down_left = value
		if is_node_ready():
			_update_down_tag()
var has_feather := false  # owner holds a Phoenix Feather (host: party wipe check, feather revive check)
var has_purifier := false
var demon_damage_mult := 1.0
var demon_claw_mult := 1.0
var _demon_form := false

# Owner-only state.
var mana := 100.0
var max_mana := 100.0
var max_hp := MAX_HP
var spawn_point := Vector3.ZERO
var _dodge_t := 0.0
var _dodge_cd := 0.0
var _attack_cd := 0.0
var _ability_cd := 0.0
var _lock_t := 0.0
var _dodge_dir := Vector3.FORWARD
var _dead := false
var _blocking := false
var _block_started := 0.0     # seconds (engine time) when the block was raised
var _parry_used := false      # one parry per block: single target
var _combo := 0               # barbarian: next combo step
var _combo_expire := 0.0
var _whirl_t := 0.0
var _whirl_tick := 0.0
var _charge_t := 0.0
var _dash_t := 0.0
var _dash_dir := Vector3.FORWARD
var _volley_left := 0
var _volley_t := 0.0
var _blocked_combat_input := {}
# Multipliers from stats (owner only).
var _speed_mult := 1.0
var _dmg_mult := 1.0          # melee classes: damage + melee damage
var _proj_mult := 1.0         # archer: damage + bow damage; mage: damage + spell damage
var _crit := 0.05
var _aspd_mult := 1.0
var _armor := 0.0

# Visuals (every peer).
var _anim: AnimationPlayer
var _played: StringName = &""
var _weapon: MeshInstance3D   # the visible weapon mesh (sword, axe, wand, knife or crossbow)
var _trail: MeshInstance3D    # white slash trail, world-space ribbon behind the blade
var _trail_pts: Array = []    # [base: Vector3, tip: Vector3, age: float], newest last
var _swing := 0               # Swing being drawn
var _swing_t := -1.0          # time since the current swing started; < 0 = no swing
var _orb: MeshInstance3D      # mage charge orb
var _orb_mat: StandardMaterial3D
var _fx_t := 0.0              # time since fx_state last changed
var _last_block_ms := -10000
var _clock := 0.0             # owner: game time in seconds (combo window, parry window)
var aim_override: Variant = null  # tests: aim at this ground point instead of the mouse
var _down_t := 0.0            # owner: seconds until the downed body becomes a skeleton
var _invuln_t := 0.0          # owner: no damage while > 0 (just got up)
var _down_tag: Label3D        # every peer: "DOWNED 1:45" / "Skeleton" above the body
var _down_ring: MeshInstance3D  # every peer: red ring on the floor = revive range
var _revive_disc: MeshInstance3D  # reviver's peer only: fills the ring while E is held
var _bones: Node3D            # every peer: skeleton model shown instead of the character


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
	_build_orb()
	_build_down_marker()
	_update_tag()
	_apply_down_visual(false)  # spawned already down (late joiner)
	if is_multiplayer_authority():
		# The owner places itself: spawn-time position from the host is not applied to owner-synced nodes.
		global_position = get_tree().current_scene.arena.player_spawn_point(get_index())
		display_name = Net.local_name
		character = Net.local_character
		Progress.changed.connect(_apply_stats)
		_apply_stats()
		hp = max_hp
		mana = max_mana
	spawn_point = global_position


func _update_tag() -> void:
	if is_node_ready():
		$NameTag.text = "Lv %d  %s" % [level, display_name]


func cls() -> int:
	return clampi(character, 0, CLASSES.size() - 1)


## Owner: apply the current stat card and relic totals.
func _apply_stats() -> void:
	var st := Progress.stats()
	level = Progress.level
	max_hp = maxi(1, int(st.get("hp", MAX_HP)))
	hp = mini(hp, max_hp)
	max_mana = maxf(10.0, st.get("mana", 100.0))
	mana = minf(mana, max_mana)
	_speed_mult = maxf(0.2, 1.0 + st.get("speed", 0.0) / 100.0)
	_dmg_mult = maxf(0.1, 1.0 + (st.get("dmg", 0.0) + st.get("melee", 0.0)) / 100.0)
	var school := "bow" if cls() == Cls.ARCHER else "spell"
	_proj_mult = maxf(0.1, 1.0 + (st.get("dmg", 0.0) + st.get(school, 0.0)) / 100.0)
	_crit = clampf(st.get("crit", 5.0) / 100.0, 0.0, 1.0)
	_aspd_mult = maxf(0.2, 1.0 + st.get("aspd", 0.0) / 100.0)
	_armor = st.get("armor", 0.0)
	has_feather = Progress.has_revive_relic()
	has_purifier = Progress.has_purifying_heart()
	demon_damage_mult = _dmg_mult * ability_power()
	demon_claw_mult = _dmg_mult * attack_power()


func _ui_open() -> bool:
	var main := get_tree().current_scene
	return main != null and (main.ui_open or not main.ui_blockers.is_empty())


## Input still reports a pressed action when a GUI control consumes its event. Only a press that
## reaches unhandled input can start combat, and a held menu press stays blocked until release.
func _input(event: InputEvent) -> void:
	if not is_multiplayer_authority():
		return
	for action: StringName in COMBAT_INPUTS:
		if event.is_action_pressed(action):
			_blocked_combat_input[action] = true


func _unhandled_input(event: InputEvent) -> void:
	if not is_multiplayer_authority() or _ui_open():
		return
	for action: StringName in COMBAT_INPUTS:
		if event.is_action_pressed(action):
			_blocked_combat_input.erase(action)


func _update_combat_input(ui: bool) -> void:
	for action: StringName in COMBAT_INPUTS:
		var pressed := Input.is_action_pressed(action) or Input.is_action_just_pressed(action)
		if not pressed:
			_blocked_combat_input.erase(action)
		elif ui:
			_blocked_combat_input[action] = true


## Dead, downed or a skeleton (true on every peer: the owner's flag, or the replicated state elsewhere).
func is_dead() -> bool:
	return _dead or down_state != Down.UP or hp <= 0


func is_downed() -> bool:
	return down_state == Down.DOWNED


func is_skeleton() -> bool:
	return down_state == Down.SKELETON


## A class's character model with every other baked-in weapon hidden (also used by the menu preview).
static func make_model(index: int) -> Node3D:
	var c: Dictionary = CLASSES[clampi(index, 0, CLASSES.size() - 1)]
	var scene: PackedScene = load("res://assets/kaykit/characters/%s.glb" % c.model)
	var model: Node3D = scene.instantiate()
	for part: String in WEAPON_PARTS:
		var node := model.find_child(part, true, false)
		if node is Node3D:
			node.visible = part == c.weapon or part in c.keep
	return model


func _build_model() -> void:
	for c in $Visual.get_children():
		$Visual.remove_child(c)
		c.queue_free()
	_played = &""
	var form := Cls.BARBARIAN if _demon_form else cls()
	var model := make_model(form)
	$Visual.add_child(model)
	_weapon = null if _demon_form else model.find_child(CLASSES[form].weapon, true, false) as MeshInstance3D
	$NameTag.position.y = 3.55 if _demon_form else 3.1
	if _demon_form:
		DEMON_MODEL.apply_to(model)
	_anim = model.find_child("AnimationPlayer", true, false)
	if _anim:
		for loop_name: StringName in LOOPING:
			if _anim.has_animation(loop_name):
				_anim.get_animation(loop_name).loop_mode = Animation.LOOP_LINEAR


func _sync_demon_form() -> void:
	var main := get_tree().current_scene
	if main == null or main.get("imposter") == null:
		return
	var active: bool = main.imposter.is_berserk(name.to_int())
	if active == _demon_form:
		return
	_demon_form = active
	_build_model()
	_trail_pts.clear()
	_swing_t = -1.0
	if is_multiplayer_authority():
		_cancel_charge()
		_end_dash()
		_whirl_t = 0.0
		_volley_left = 0
		_blocking = false
		fx_state = Fx.NONE
		_ability_cd = 0.0
		_attack_cd = 0.0
		if not is_dead():
			anim_name = &"Unarmed_Idle" if active else &"Idle"


func _physics_process(delta: float) -> void:
	_sync_demon_form()
	if is_multiplayer_authority():
		_local_control(delta)
	# Play each requested animation once; one-shots (attack, death) hold their last frame.
	if _anim and anim_name != _played and _anim.has_animation(anim_name):
		_anim.play(anim_name, 0.12, _anim_speed(anim_name))
		_played = anim_name


## Playback speed for an animation, so every peer plays a class's sped-up moves at the same rate.
func _anim_speed(a: StringName) -> float:
	if _demon_form and a == TAIL_ANIM:
		return 2.45
	if _demon_form and a == CLAW_ANIM:
		return 1.5
	if a == SWINGS[Swing.ROGUE_SLASH].anim and cls() == Cls.ROGUE:
		return SWINGS[Swing.ROGUE_SLASH].speed
	if a == SWINGS[Swing.BARB_CHOP].anim:
		return SWINGS[Swing.BARB_CHOP].speed
	if a == &"2H_Ranged_Shoot":
		return SHOOT_ANIM_SPEED
	if a == &"Lie_StandUp":
		return STANDUP_SPEED
	return 1.0


# ---------------------------------------------------------------- owner control

func _local_control(delta: float) -> void:
	_clock += delta
	_attack_cd -= delta
	_dodge_cd -= delta
	_ability_cd -= delta
	_lock_t -= delta
	_invuln_t -= delta
	if _dead:
		_tick_down(delta)
		return
	mana = minf(max_mana, mana + MANA_REGEN * delta)
	var dir := _input_direction()
	var ui := _ui_open()
	_update_combat_input(ui)
	if ui:
		_cancel_charge()
	var ability_down := not _blocked_combat_input.has(&"ability") and Input.is_action_pressed("ability")
	var ability_pressed := not _blocked_combat_input.has(&"ability") and Input.is_action_just_pressed("ability")
	_tick_volley(delta)

	if _dash_t > 0.0:
		_dash_t -= delta
		velocity = _dash_dir * (DASH_DISTANCE / DASH_TIME)
		if _dash_t <= 0.0:
			_end_dash()
	elif _whirl_t > 0.0:
		_tick_whirl(delta)
	elif _dodge_t > 0.0:
		_dodge_t -= delta
		velocity = _dodge_dir * DODGE_SPEED
	else:
		var c := cls()
		# Knight block (hold). Raising it starts the parry window.
		var was_blocking := _blocking
		_blocking = not _demon_form and c == Cls.KNIGHT and ability_down and (_lock_t <= 0.0 or was_blocking)
		if _blocking and not was_blocking:
			_block_started = _now()
			_parry_used = false
		# Mage charge (hold, release to fire).
		if c == Cls.MAGE and not _demon_form:
			_tick_charge(delta, ability_down, ability_pressed)
		if not _blocked_combat_input.has(&"dodge") and Input.is_action_just_pressed("dodge") and _dodge_cd <= 0.0:
			_cancel_charge()
			_blocking = false
			_dodge_dir = dir if dir.length() > 0.1 else facing()
			_dodge_t = DODGE_TIME
			_dodge_cd = _rank_cooldown(DODGE_COOLDOWN, &"dodge")
			_lock_t = DODGE_TIME
			_face(_dodge_dir)
			anim_name = &"Dodge_Forward"
		elif ability_pressed and (_demon_form or (c != Cls.KNIGHT and c != Cls.MAGE)):
			_use_ability()
		elif not _blocked_combat_input.has(&"attack") and not _blocking and not _charging() and Input.is_action_pressed("attack") and _attack_cd <= 0.0:
			_attack()
		var speed := run_speed() * (0.3 if _lock_t > 0.0 else 1.0)
		if _blocking:
			speed *= BLOCK_SPEED_MULT
		elif _charging():
			speed = SPEED * _speed_mult * CHARGE_SPEED_MULT
		if _dash_t > 0.0 or _whirl_t > 0.0:
			pass  # the ability just started; it sets its own velocity next frame
		else:
			velocity = dir * speed
		if _blocking:
			_face_mouse()  # hold the shield toward the cursor
			if _lock_t <= 0.0:
				anim_name = &"Blocking"
		elif _charging():
			_face_mouse()
			if _lock_t <= 0.0:
				anim_name = &"Spellcasting"
		elif _lock_t <= 0.0 and _dash_t <= 0.0 and _whirl_t <= 0.0:
			if dir.length() > 0.1:
				_face(dir)
				anim_name = &"Running_A"
			else:
				anim_name = &"Unarmed_Idle" if _demon_form else (&"2H_Melee_Idle" if c == Cls.BARBARIAN else &"Idle")
	velocity.y = 0.0
	move_and_slide()
	position.y = 0.0


func _now() -> float:
	return _clock


func run_speed() -> float:
	return SPEED * _speed_mult * (DEMON_RUN_MULTIPLIER if _demon_form else 1.0)


## Left click (hold to keep attacking).
func _attack() -> void:
	_face_mouse()
	if _demon_form:
		_attack_cd = 0.55
		_lock_t = 0.32
		_demon_attack(false)
		return
	match cls():
		Cls.KNIGHT:
			_attack_cd = KNIGHT_COOLDOWN / _aspd_mult
			_lock_t = 0.45
			_melee(Swing.KNIGHT_SLASH, KNIGHT_DAMAGE)
		Cls.ROGUE:
			_attack_cd = ROGUE_COOLDOWN / _aspd_mult
			_lock_t = 0.25
			_melee(Swing.ROGUE_SLASH, ROGUE_DAMAGE)
		Cls.BARBARIAN:
			if _now() > _combo_expire:
				_combo = 0
			var step := _combo
			_combo = (_combo + 1) % BARB_COMBO.size()
			var cd: float = BARB_COOLDOWN[step] / _aspd_mult
			_attack_cd = cd
			_combo_expire = _now() + cd + BARB_COMBO_WINDOW
			_lock_t = BARB_LOCK[step]
			_melee(BARB_COMBO[step], BARB_DAMAGE[step])
		Cls.MAGE:
			_attack_cd = MISSILE_COOLDOWN / _aspd_mult
			_lock_t = 0.3
			anim_name = &"Spellcast_Shoot"
			_replay(&"Spellcast_Shoot")
			_fire(1, MISSILE_DAMAGE * attack_power(), 0.12)
		Cls.ARCHER:
			_attack_cd = ARROW_COOLDOWN / _aspd_mult
			_lock_t = 0.3
			_shoot_arrow(ARROW_DAMAGE * attack_power())


func _roll_crit(base: float, mult: float) -> int:
	var dmg := base * mult
	if randf() < _crit:
		dmg *= CRIT_MULT
	return int(round(dmg))


## Starts a melee swing locally, then asks the host to resolve hits once the sweep begins.
func _melee(swing: int, base_damage: int) -> void:
	anim_name = SWINGS[swing].anim
	attack_seq = (attack_seq / 8 + 1) * 8 + swing
	_show_swing(swing)
	await get_tree().create_timer(swing_start(swing)).timeout
	if not _dead and is_inside_tree():
		get_tree().current_scene.request_melee.rpc_id(1, global_position, facing(), _roll_crit(base_damage * attack_power(), _dmg_mult), swing)


## Projectile toward the cursor after `delay` (cast / draw time). kind: 0 arrow, 1 missile, 2 big missile.
func _fire(kind: int, base_damage: float, delay: float) -> void:
	if delay > 0.0:
		await get_tree().create_timer(delay).timeout
	if _dead or not is_inside_tree():
		return
	_face_mouse()
	var origin := global_position + Vector3(0, 1.1, 0) + facing() * 0.7
	get_tree().current_scene.request_projectile.rpc_id(1, kind, origin, facing(), _roll_crit(base_damage, _proj_mult))


func _shoot_arrow(damage: float) -> void:
	anim_name = &"2H_Ranged_Shoot"
	_replay(&"2H_Ranged_Shoot")
	_fire(0, damage, ARROW_DELAY)


## Restarts an animation even if it is already the current one (back-to-back shots).
func _replay(a: StringName) -> void:
	if _anim and _anim.has_animation(a):
		_anim.play(a, 0.05, _anim_speed(a))
		_anim.seek(0.0, true)
		_played = a


## Right click for the Barbarian, Rogue and Archer (Knight block and Mage charge are held, see above).
func _use_ability() -> void:
	if _ability_cd > 0.0:
		return
	if _demon_form:
		_ability_cd = 4.0
		_lock_t = 0.55
		_attack_cd = maxf(_attack_cd, _lock_t)
		_demon_attack(true)
		return
	match cls():
		Cls.ARCHER:
			if mana < VOLLEY_MANA:
				return
			mana -= VOLLEY_MANA
			_ability_cd = ability_cooldown(VOLLEY_COOLDOWN)
			_volley_left = VOLLEY_COUNT
			_volley_t = 0.0
			_attack_cd = maxf(_attack_cd, VOLLEY_GAP * VOLLEY_COUNT + VOLLEY_ATTACK_LOCK)
		Cls.ROGUE:
			if mana < DASH_MANA:
				return
			mana -= DASH_MANA
			_ability_cd = ability_cooldown(DASH_COOLDOWN)
			_start_dash()
		Cls.BARBARIAN:
			if mana < WHIRL_MANA or _lock_t > 0.0:
				return
			mana -= WHIRL_MANA
			_ability_cd = ability_cooldown(WHIRL_COOLDOWN)
			_whirl_t = WHIRL_TIME
			_whirl_tick = 0.15
			_combo = 0
			fx_state = Fx.SPIN
			anim_name = &"2H_Melee_Attack_Spinning"


func _demon_attack(tail_whip: bool) -> void:
	play_demon_attack(tail_whip)
	get_tree().current_scene.imposter.request_demon_strike.rpc_id(1, tail_whip, facing())


func play_demon_attack(tail_whip: bool) -> void:
	if not _demon_form:
		return
	var animation := TAIL_ANIM if tail_whip else CLAW_ANIM
	anim_name = animation
	_replay(animation)
	if tail_whip:
		var tail := $Visual.find_child("TailWhip", true, false) as Node3D
		if tail == null:
			return
		var whip := tail.create_tween()
		whip.tween_property(tail, "rotation:y", -0.57, 0.15)
		whip.tween_property(tail, "rotation:y", 0.83, 0.16).set_trans(Tween.TRANS_CUBIC)
		whip.parallel().tween_property(tail, "scale:z", 2.55, 0.16).set_trans(Tween.TRANS_CUBIC)
		whip.tween_property(tail, "rotation:y", 0.0, 0.22)
		whip.parallel().tween_property(tail, "scale:z", 1.0, 0.22)


# ---- Archer volley: VOLLEY_COUNT arrows, VOLLEY_GAP apart, each aimed at the cursor.
func _tick_volley(delta: float) -> void:
	if _volley_left <= 0:
		return
	_volley_t -= delta
	if _volley_t <= 0.0:
		_volley_left -= 1
		_volley_t = VOLLEY_GAP
		_lock_t = maxf(_lock_t, 0.2)
		_shoot_arrow(ARROW_DAMAGE * ability_power())


# ---- Rogue dash: straight line toward the cursor, stops at walls, passes through enemies.
func _start_dash() -> void:
	_face_mouse()
	_dash_dir = facing()
	var from := global_position
	var to := from + _dash_dir * DASH_DISTANCE
	var q := PhysicsRayQueryParameters3D.create(from + Vector3.UP * 0.6, to + Vector3.UP * 0.6, 1)
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	if hit:
		to = Vector3(hit.position.x, 0, hit.position.z) - _dash_dir * 0.5
	var dist := maxf(0.0, (to - from).length())
	_dash_t = maxf(0.02, DASH_TIME * dist / DASH_DISTANCE)
	collision_mask = 1  # walls only: run through enemies
	_blocking = false
	_volley_left = 0
	fx_state = Fx.DASH
	anim_name = &"Dodge_Forward"
	get_tree().current_scene.request_dash.rpc_id(1, from, to, DASH_WIDTH, _roll_crit(DASH_DAMAGE * ability_power(), _dmg_mult), _dash_t)


func _end_dash() -> void:
	_dash_t = 0.0
	collision_mask = 5
	fx_state = Fx.NONE
	_lock_t = 0.1


# ---- Barbarian whirlwind: spin for WHIRL_TIME, moving toward the cursor, hitting everything around.
func _tick_whirl(delta: float) -> void:
	_whirl_t -= delta
	_whirl_tick -= delta
	var aim: Variant = _mouse_ground_point()
	var move := Vector3.ZERO
	if aim != null:
		var to: Vector3 = aim - global_position
		to.y = 0.0
		if to.length() > 0.6:
			move = to.normalized()
	velocity = move * WHIRL_SPEED * _speed_mult
	if _whirl_tick <= 0.0:
		_whirl_tick += WHIRL_TICK
		get_tree().current_scene.request_area.rpc_id(1, global_position, WHIRL_RADIUS, _roll_crit(WHIRL_DAMAGE * ability_power(), _dmg_mult))
	if _whirl_t <= 0.0:
		_whirl_t = 0.0
		fx_state = Fx.NONE
		_lock_t = 0.25
		anim_name = &"2H_Melee_Idle"


# ---- Mage charged missile
func _charging() -> bool:
	return fx_state == Fx.CHARGING or fx_state == Fx.CHARGED


func _tick_charge(delta: float, down: bool, pressed: bool) -> void:
	if not _charging():
		if pressed and _ability_cd <= 0.0 and mana >= CHARGE_MANA:
			_charge_t = 0.0
			fx_state = Fx.CHARGING
		return
	_charge_t += delta
	if fx_state == Fx.CHARGING and _charge_t >= CHARGE_TIME:
		fx_state = Fx.CHARGED  # flash: ready to release
	if not down:
		if fx_state == Fx.CHARGED:
			mana -= CHARGE_MANA
			_ability_cd = ability_cooldown(BIG_MISSILE_COOLDOWN)
			fx_state = Fx.NONE
			_lock_t = 0.35
			anim_name = &"Spellcast_Shoot"
			_replay(&"Spellcast_Shoot")
			_fire(2, BIG_MISSILE_DAMAGE * ability_power(), 0.1)
		else:
			_cancel_charge()


## Released (or dodged) before launching: the missile fizzles, a little mana is lost, short cooldown.
func _cancel_charge() -> void:
	if not _charging():
		return
	mana = maxf(0.0, mana - FIZZLE_MANA)
	_ability_cd = FIZZLE_COOLDOWN
	fx_state = Fx.NONE


func attack_power() -> float:
	return 1.0 + 0.10 * Progress.skill_rank(&"attack")


func ability_power() -> float:
	return 1.0 + 0.12 * Progress.skill_rank(&"ability")


func ability_cooldown(base: float) -> float:
	return _rank_cooldown(base, &"ability")


func _rank_cooldown(base: float, skill: StringName) -> float:
	return base * (0.55 + 0.45 / (1.0 + 0.25 * Progress.skill_rank(skill)))


func _block_mana() -> float:
	return BLOCK_MANA / ability_power()


func _block_damage_taken() -> float:
	return (1.0 - BLOCK_REDUCTION) / ability_power()


func ability_hud_state() -> Array[Dictionary]:
	var c := cls()
	var primary: Array = ATTACKS[c] if not _demon_form else ["Claw Sweep", "claws"]
	var active: Array = ABILITIES[c] if not _demon_form else ["Tail Whip", "tail", "Sweep your tail around you to hit enemies up to 6.5 m away."]
	var costs := [_block_mana(), WHIRL_MANA, CHARGE_MANA, DASH_MANA, VOLLEY_MANA]
	var mana_cost: float = costs[c] if not _demon_form else 0.0
	var mana_text := ""
	if mana_cost > 0.0:
		mana_text = "  %.1f mana per blocked hit." % mana_cost if c == Cls.KNIGHT else "  %d mana." % roundi(mana_cost)
	var running := _blocking or _charging() or _whirl_t > 0.0 or _dash_t > 0.0 or _volley_left > 0
	var ability_upgrade := "Increase base ability damage and shorten cooldown."
	if _demon_form:
		ability_upgrade = "Increase Tail Whip damage."
	elif c == Cls.KNIGHT:
		ability_upgrade = "Reduce mana cost and damage taken while blocking."
	return [
		{"skill": &"attack", "upgrade": "Increase basic attack damage by 10% of base per rank.",
			"name": primary[0], "icon": primary[1], "key": Inputs.action_text("attack"), "seconds": _attack_cd, "hint": "Hold to repeat your basic attack."},
		{"skill": &"ability", "upgrade": ability_upgrade, "name": active[0], "icon": active[1], "key": Inputs.action_text("ability"), "seconds": _ability_cd,
			"hint": active[2] + mana_text, "running": running, "charged": fx_state == Fx.CHARGED,
			"short_mana": mana < mana_cost},
	]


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


# ---------------------------------------------------------------- reactions (every peer)

## Runs on every peer when hp drops: white flash, and the stagger animation restarts even on back-to-back hits.
## A blocked hit (block_seq just changed) keeps the block reaction instead.
func _on_damaged() -> void:
	FX.flash($Visual, self)
	if Time.get_ticks_msec() - _last_block_ms < 150:
		return
	if hp > 0 and _anim and _anim.has_animation(&"Hit_A") and fx_state != Fx.SPIN:
		_anim.play(&"Hit_A", 0.05)
		_anim.seek(0.0, true)
		_played = &"Hit_A"


func _on_blocked() -> void:
	_last_block_ms = Time.get_ticks_msec()
	if _anim and _anim.has_animation(&"Block_Hit"):
		_anim.play(&"Block_Hit", 0.05)
		_anim.seek(0.0, true)
		_played = &"Block_Hit"


func _on_fx_changed(old: int) -> void:
	_fx_t = 0.0
	if fx_state == Fx.CHARGED:
		# Threshold reached: bright flash on the orb and the mage, so the player knows to release.
		FX.flash($Visual, self, 0.3)
		FX.burst(self, _orb.position, Color(0.85, 0.75, 1.0), 1.6)
	elif old == Fx.CHARGING and fx_state == Fx.NONE:
		FX.burst(self, _orb.position, Color(0.45, 0.4, 0.55), 0.6)  # fizzle puff


## Host -> owner: XP for a kill (see main.gd award_xp).
@rpc("any_peer", "call_local", "reliable")
func gain_xp(amount: int) -> void:
	if multiplayer.get_remote_sender_id() != 1 or not is_multiplayer_authority():
		return
	Progress.add_xp(amount)


## Restarts the swing animation; the slash trail follows the blade once the sweep begins.
func _show_swing(swing: int) -> void:
	swing = clampi(swing, 0, SWINGS.size() - 1)
	var a: StringName = SWINGS[swing].anim
	if _anim and _anim.has_animation(a):
		_anim.play(a, 0.08, SWINGS[swing].speed)
		_anim.seek(0.0, true)
		_played = a
	_swing = swing
	_swing_t = 0.0


## Real time (seconds) from the start of the swing until the sweep begins / ends.
static func swing_start(swing: int) -> float:
	return SWINGS[swing].curve[0][0] / SWINGS[swing].speed


static func swing_end(swing: int) -> float:
	return SWINGS[swing].curve[-1][0] / SWINGS[swing].speed


## Real time into the swing when the sweep reaches `angle`, or -1 if the sweep never covers it.
static func swing_time_for(swing: int, angle: float) -> float:
	var curve: Array = SWINGS[swing].curve
	for i in range(1, curve.size()):
		var a: Array = curve[i - 1]
		var b: Array = curve[i]
		if angle <= maxf(a[1], b[1]) and angle >= minf(a[1], b[1]):
			var t: float = a[0] if is_equal_approx(a[1], b[1]) else lerpf(a[0], b[0], (a[1] - angle) / (a[1] - b[1]))
			return t / SWINGS[swing].speed
	return -1.0


func _process(delta: float) -> void:
	_fx_t += delta
	var recording := fx_state == Fx.SPIN
	if _swing_t >= 0.0:
		_swing_t += delta
		var tr: Array = SWINGS[_swing].trail
		var sp: float = SWINGS[_swing].speed
		recording = recording or (_swing_t >= tr[0] / sp and _swing_t <= tr[1] / sp + 0.03)
		if _swing_t > tr[1] / sp + TRAIL_LIFE + 0.05:
			_swing_t = -1.0
	if recording and _weapon:
		_trail_pts.append([_blade_point(TRAIL_BASE), _blade_point(1.0), 0.0])
	elif fx_state == Fx.DASH:
		# Dash streak: a ghostly sheet from hip to head along the path.
		_trail_pts.append([global_position + Vector3.UP * 0.4, global_position + Vector3.UP * 1.7, 0.0])
	for p in _trail_pts:
		p[2] += delta
	var life := 0.3 if fx_state == Fx.DASH else TRAIL_LIFE
	while not _trail_pts.is_empty() and _trail_pts[0][2] > life:
		_trail_pts.pop_front()
	_draw_trail(life)
	_update_orb()


## A point along the weapon in world space (0 = grip end, 1 = tip), from the mesh's long axis.
func _blade_point(along: float) -> Vector3:
	var box := _weapon.get_aabb()
	var local := box.position + Vector3(box.size.x * 0.5, box.size.y * along, box.size.z * 0.5)
	return _weapon.global_transform * local


## Ribbon between consecutive samples: bright and opaque at the blade, fading to nothing at the tail.
func _draw_trail(life: float) -> void:
	var im := _trail.mesh as ImmediateMesh
	im.clear_surfaces()
	if _trail_pts.size() < 2:
		return
	im.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	for p in _trail_pts:
		var a := clampf(1.0 - p[2] / life, 0.0, 1.0)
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


## Mage charge orb in front of the wand: grows while charging, flashes white then pulses once charged.
func _build_orb() -> void:
	_orb = MeshInstance3D.new()
	var s := SphereMesh.new()
	s.radius = 0.5
	s.height = 1.0
	s.radial_segments = 16
	s.rings = 8
	_orb.mesh = s
	_orb_mat = StandardMaterial3D.new()
	_orb_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_orb_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_orb_mat.albedo_color = Color(0.6, 0.45, 1.0, 0.85)
	_orb.material_override = _orb_mat
	_orb.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_orb.position = Vector3(0, 1.3, 0.95)
	_orb.visible = false
	add_child(_orb)


func _update_orb() -> void:
	var on := _charging()
	_orb.visible = on
	if not on:
		return
	if fx_state == Fx.CHARGING:
		var f := clampf(_fx_t / CHARGE_TIME, 0.0, 1.0)
		_orb.scale = Vector3.ONE * lerpf(0.2, 0.7, f)
		_orb_mat.albedo_color = Color(0.55, 0.4, 0.95, 0.6 + 0.25 * f)
	else:
		var pulse := 0.5 + 0.5 * sin(_fx_t * 14.0)
		_orb.scale = Vector3.ONE * (0.9 if _fx_t < 0.15 else 0.72 + 0.06 * pulse)
		_orb_mat.albedo_color = Color.WHITE if _fx_t < 0.15 else Color(0.8, 0.7, 1.0, 0.95).lerp(Color.WHITE, pulse * 0.5)


func _mouse_ground_point() -> Variant:
	if aim_override != null:
		return aim_override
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
## from_pos is the attacker's position (blocking), attacker its node name (parry stun).
@rpc("any_peer", "call_local", "reliable")
func receive_damage(amount: int, from_pos: Vector3, attacker: String = "") -> void:
	if multiplayer.get_remote_sender_id() != 1:
		return
	if not is_multiplayer_authority() or _dead or _dodge_t > 0.0 or _dash_t > 0.0 or _invuln_t > 0.0:
		return
	var to_attacker := from_pos - global_position
	to_attacker.y = 0.0
	var front := to_attacker.length() > 0.01 and facing().dot(to_attacker.normalized()) > BLOCK_MIN_DOT
	var blocked := false
	if _blocking and front:
		if not _parry_used and _now() - _block_started <= PARRY_WINDOW:
			# Parry: no damage, the attacker is stunned. Only one per block (single target).
			_parry_used = true
			anim_name = &"Block_Attack"
			_replay(&"Block_Attack")
			_lock_t = 0.25
			if attacker != "":
				get_tree().current_scene.request_stun.rpc_id(1, attacker, PARRY_STUN)
			return
		var cost := _block_mana()
		if mana >= cost:
			mana -= cost
			blocked = true
	# Armor: 50 armor halves damage; negative armor increases it. A block stops 80% of what is left.
	var reduced := amount * 50.0 / maxf(10.0, 50.0 + _armor)
	if blocked:
		reduced *= _block_damage_taken()
		block_seq += 1
		anim_name = &"Block_Hit"
		_lock_t = BLOCK_STUN
	hp = max(hp - maxi(1, int(round(reduced))), 0)
	if hp == 0:
		_die()
	elif not blocked and fx_state != Fx.SPIN:
		anim_name = &"Hit_A"
		_lock_t = HIT_STUN


## Out of HP. Campaign levels: knocked down (revivable, see revive.gd). Practice room: respawn after 3 s.
func _die() -> void:
	_dead = true
	_cancel_charge()
	_whirl_t = 0.0
	_volley_left = 0
	if _dash_t > 0.0:
		_end_dash()
	_blocking = false
	_dodge_t = 0.0
	fx_state = Fx.NONE
	velocity = Vector3.ZERO
	anim_name = &"Death_A"
	if _in_level():
		_go_down()
		return
	await get_tree().create_timer(RESPAWN_TIME).timeout
	if not is_inside_tree():
		return
	hp = max_hp
	mana = max_mana
	global_position = spawn_point
	_dead = false
	anim_name = &"Idle"


func _in_level() -> bool:
	var main := get_tree().current_scene
	return main != null and main.get("arena") != null and main.arena.is_level()


func _revive_system() -> Node:
	var main := get_tree().current_scene
	return main.get("revive") if main != null else null


# ---------------------------------------------------------------- downed / revive (owner)

func _go_down() -> void:
	var rv := _revive_system()
	_down_t = rv.revive_window if rv != null else REVIVE.REVIVE_WINDOW
	down_left = ceili(_down_t)
	down_state = Down.DOWNED


## Owner: the downed countdown. Spy bodies remain intact until siphoned.
func _tick_down(delta: float) -> void:
	velocity = Vector3.ZERO
	if down_state != Down.DOWNED:
		return
	_down_t -= delta
	down_left = maxi(0, ceili(_down_t))
	if _down_t <= 0.0:
		down_state = Down.CORPSE if get_tree().current_scene.lobby_mode == "spy" else Down.SKELETON


## Host -> owner: get up with hp_frac of max HP and `invuln` s of invulnerability (teammate, altar or Phoenix
## Feather). If `move`, stand at `at` (in front of the sacrificial altar). The host has already validated the
## revive (revive.gd).
@rpc("any_peer", "call_local", "reliable")
func stand_up(hp_frac: float, move: bool, at: Vector3, invuln: float) -> void:
	if multiplayer.get_remote_sender_id() != 1 or not is_multiplayer_authority():
		return
	revive_self(hp_frac, move, at, invuln)


## Owner: get up now (stand_up, or a Phoenix Feather raising yourself).
func revive_self(hp_frac: float, move := false, at := Vector3.ZERO, invuln := REVIVE_INVULN) -> void:
	if not _dead or down_state == Down.UP:
		return
	if move:
		global_position = at
		velocity = Vector3.ZERO
		rotation.y = 0.0  # face away from the altar
	hp = clampi(roundi(max_hp * hp_frac), 1, max_hp)
	_dead = false
	down_state = Down.UP
	down_left = 0
	_invuln_t = invuln
	_lock_t = 2.33 / STANDUP_SPEED
	anim_name = &"Lie_StandUp"


func is_invulnerable() -> bool:
	return _invuln_t > 0.0


# ---------------------------------------------------------------- downed / skeleton visuals (every peer)

func _build_down_marker() -> void:
	_down_tag = Label3D.new()
	_down_tag.name = "DownTag"
	_down_tag.position = Vector3(0, 2.3, 0)
	_down_tag.pixel_size = 0.01
	_down_tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_down_tag.no_depth_test = true
	_down_tag.font_size = 44
	_down_tag.outline_size = 12
	_down_tag.modulate = DOWN_COLOR
	_down_tag.visible = false
	add_child(_down_tag)
	_down_ring = _floor_ring(REVIVE.REVIVE_RANGE, 0.08, Color(DOWN_COLOR, 0.75))
	_down_ring.name = "DownRing"
	add_child(_down_ring)
	_revive_disc = MeshInstance3D.new()
	var disc := CylinderMesh.new()
	disc.top_radius = 1.0
	disc.bottom_radius = 1.0
	disc.height = 0.02
	disc.radial_segments = 32
	_revive_disc.mesh = disc
	_revive_disc.material_override = _flat_material(Color(1.0, 0.85, 0.35, 0.35))
	_revive_disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_revive_disc.position = Vector3(0, 0.04, 0)
	_revive_disc.visible = false
	add_child(_revive_disc)


func _floor_ring(radius: float, width: float, color: Color) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	var t := TorusMesh.new()
	t.inner_radius = radius - width
	t.outer_radius = radius
	t.rings = 48
	t.ring_segments = 6
	m.mesh = t
	m.scale = Vector3(1, 0.15, 1)
	m.position = Vector3(0, 0.05, 0)
	m.material_override = _flat_material(color)
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	m.visible = false
	return m


func _flat_material(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = color
	return mat


## Shows the current down_state: marker and ring while downed, the skeleton model once the window ran out.
## puff: a small burst when the state changes live (not when a late joiner spawns the node).
func _apply_down_visual(puff: bool) -> void:
	var down := down_state != Down.UP
	collision_layer = 0 if down else 2  # bodies on the floor don't block hallways
	_down_tag.visible = down
	_down_ring.visible = down_state == Down.DOWNED
	if down_state != Down.DOWNED:
		_revive_disc.visible = false
	var skeleton := down_state == Down.SKELETON
	if skeleton and _bones == null:
		_bones = (load(SKELETON_MODEL) as PackedScene).instantiate()
		_bones.name = "Bones"
		add_child(_bones)
		var ap: AnimationPlayer = _bones.find_child("AnimationPlayer", true, false)
		if ap and ap.has_animation(SKELETON_POSE):
			ap.play(SKELETON_POSE)
		if puff:
			FX.burst(self, Vector3(0, 0.5, 0), Color(0.75, 0.75, 0.7, 0.8), 2.2, 0.6)
	elif not skeleton and _bones != null:
		_bones.queue_free()
		_bones = null
	$Visual.visible = not skeleton
	if puff and down_state == Down.UP:
		FX.burst(self, Vector3(0, 1.0, 0), Color(1.0, 0.9, 0.5, 0.8), 2.0, 0.5)
		_played = &""  # replay the stand-up animation on this peer
	_update_down_tag()


func _update_down_tag() -> void:
	if _down_tag == null:
		return
	if down_state == Down.SKELETON:
		_down_tag.text = "Skeleton"
		_down_tag.modulate = BONES_COLOR
	elif down_state == Down.CORPSE:
		_down_tag.text = "Fallen"
		_down_tag.modulate = DOWN_COLOR
	else:
		_down_tag.text = "DOWNED  %d:%02d" % [down_left / 60, down_left % 60]
		_down_tag.modulate = DOWN_COLOR


## Reviver's peer: fill the ring while E is held (0..1); < 0 hides it.
func set_revive_progress(f: float) -> void:
	_revive_disc.visible = f >= 0.0 and down_state == Down.DOWNED
	if _revive_disc.visible:
		var r := REVIVE.REVIVE_RANGE * clampf(f, 0.05, 1.0)
		_revive_disc.scale = Vector3(r, 1.0, r)
