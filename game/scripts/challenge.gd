extends Node
## Challenge rooms and elites (child "Challenge" of Main).
## Walking into a "challenge" room (the big rubble rooms) seals it: gates drop into every doorway on
## every peer (players inside can't leave, players outside can't get in, enemy pathing treats the
## doorways as solid). The players inside at that moment are the participants. The host then sends
## WAVES mob waves (budget from level_gen.threat_budget for the participants, growing each wave, elites
## more likely later in the run). Clearing the last wave opens the gates and drops a per-participant
## chest in the middle. If every participant is down (or gone) for FAIL_DELAY seconds the challenge
## fails: the remaining wave is removed, the gates open, no chest, and the room is finished anyway
## (finish_room) so it never blocks the level. It can't be retried.
## Wave enemies are leashed (enemy.gd leash_room): while the room is sealed they only target players
## inside it. Elite deaths anywhere roll a very rare one-time "elite" chest (ELITE_MYTHIC_CHANCE).
##
## Contract:
##   handles(c) -> bool     host: true for "challenge" chunks (rooms.gd defers their clear and calls start)
##   start(c, inside)       host: party walked in
##   is_sealed(i), participants_of(i)   every peer
##   roll_elite(rng, region, visited) -> int   static: elite bits for normal-room spawns (rooms.gd may call it)
##   reset(), sync_to(peer_id)

const ENEMY := preload("res://scripts/enemy.gd")
const LEVEL_GEN := preload("res://scripts/level_gen.gd")
const DUNGEON := "res://assets/kaykit/dungeon/%s.glb"

const BASE_WAVES := 3              # waves = BASE_WAVES + region index, capped at MAX_WAVES
const MAX_WAVES := 5
const WAVE_GROWTH := 0.25          # each wave's budget is +25% over the previous one's base
const MIN_WAVE_BUDGET := 4         # at least two minions per wave
const WAVE_GAP := 2.5              # seconds between a wave dying and the next one rising
const FAIL_DELAY := 3.0            # every participant down (or out of the room) this long = failed
const SPAWN_AWAY := 7.0            # wave spawns keep this far from the participants (m)
const ELITE_BASE := 0.08           # challenge elite chance: base + per region + per visited site, capped
const ELITE_PER_REGION := 0.05
const ELITE_PER_SITE := 0.015
const ELITE_MAX := 0.5
const TWO_BUFF_CHANCE := 0.25      # from region index 1: chance an elite rolls two buffs
const ELITE_CHANCE_NORMAL := 0.05  # roll_elite() for normal rooms (region index >= 1 only), rooms.gd spawn_chunk
const ELITE_NORMAL_MIN_REGION := 1
const ELITE_MYTHIC_CHANCE := 0.03  # an elite's death drops a one-time "elite" chest (mythical relic pool)
const GATE_PIECE := "wall_gated"   # 4 m wide, 4 m tall, 1 m deep, built along x
const GATE_LOW_SCALE := 0.3        # south / east (camera side) gates are squashed so they never hide players
const GATE_COLOR := Color(1.0, 0.18, 0.1)

var main: Node
var elite_chance_override := -1.0   # tests: >= 0 forces the challenge elite chance
var mythic_chance := ELITE_MYTHIC_CHANCE
var elite_chests := 0               # host: elite chests rolled this session (tests)
var results := {}                   # host: room index -> "complete" / "failed"

var _sealed := {}        # every peer: room index -> participant peer ids (while sealed)
var _gates := {}         # every peer: room index -> Node3D holding the gate pieces, bodies and lights
var _runs := {}          # host: room index -> {participants, wave, waves, enemies, next_t, fail_t}
var _wave_text := {}     # every peer: room index -> "wave 2/4"
var _label: Label
var _gate_scene: PackedScene


func _ready() -> void:
	if main and main.has_signal("enemy_died"):
		main.enemy_died.connect(_on_enemy_died)


func reset() -> void:
	for i in _gates:
		if is_instance_valid(_gates[i]):
			_gates[i].queue_free()
	_gates.clear()
	_sealed.clear()
	_runs.clear()
	_wave_text.clear()
	results.clear()
	_update_label()


func sync_to(peer: int) -> void:
	for i in _sealed:
		_set_sealed.rpc_id(peer, i, true, _sealed[i])
		if _wave_text.has(i):
			_show_wave.rpc_id(peer, i, _runs[i].wave if _runs.has(i) else 0, _runs[i].waves if _runs.has(i) else 0)


func handles(c: Dictionary) -> bool:
	return c.get("role", "") == "challenge"


func is_sealed(i: int) -> bool:
	return _sealed.has(i)


func participants_of(i: int) -> Array:
	if _runs.has(i):
		return _runs[i].participants.duplicate()
	return _sealed.get(i, []).duplicate()


## Elite chance in challenge rooms: grows with the region and with every site visited this run.
static func elite_chance(region: int, visited_count: int) -> float:
	return minf(ELITE_BASE + ELITE_PER_REGION * region + ELITE_PER_SITE * visited_count, ELITE_MAX)


## Random elite buff bits: one buff, or two different ones from region index 1 (TWO_BUFF_CHANCE).
static func elite_buffs(rng: RandomNumberGenerator, region: int) -> int:
	var n := 2 if region >= 1 and rng.randf() < TWO_BUFF_CHANCE else 1
	var pool: Array = ENEMY.ELITE_BUFFS.duplicate()
	var bits := 0
	for k in n:
		var b: int = pool[rng.randi() % pool.size()]
		pool.erase(b)
		bits |= b
	return bits


## Elite roll for a normal room's spawn (not challenge waves): ELITE_CHANCE_NORMAL from region index
## ELITE_NORMAL_MIN_REGION on, else 0. rooms.gd can pass the result to spawn_enemy's setup (e.elite = ...).
static func roll_elite(rng: RandomNumberGenerator, region: int, _visited: Array) -> int:
	if region < ELITE_NORMAL_MIN_REGION or rng.randf() >= ELITE_CHANCE_NORMAL:
		return 0
	return elite_buffs(rng, region)


# ---------------------------------------------------------------- host: running a challenge

func start(c: Dictionary, inside: Array) -> void:
	var i: int = c.id
	var participants: Array = []
	for p in main.players.get_children():
		if _alive(p) and main.arena.room_at(p.global_position) == i:
			participants.append(p.name.to_int())
	if participants.is_empty():  # nobody alive inside after all: behave like a normal room
		main.rooms.spawn_chunk(c, inside)
		main.rooms.finish_room(i)
		return
	participants.sort()
	var region: int = main.level_layout.region
	_runs[i] = {"participants": participants, "wave": 0, "waves": mini(BASE_WAVES + region, MAX_WAVES),
		"enemies": [], "next_t": WAVE_GAP, "fail_t": 0.0}
	_set_sealed.rpc(i, true, participants)
	_spawn_wave(i)


func _physics_process(delta: float) -> void:
	if _runs.is_empty() or not multiplayer.is_server() or main == null or main.state != main.State.LEVEL:
		return
	for i: int in _runs.keys():
		var run: Dictionary = _runs[i]
		if _fighting(i, run):
			run.fail_t = 0.0
		else:
			run.fail_t += delta
			if run.fail_t >= FAIL_DELAY:
				_fail(i)
				continue
		run.enemies = run.enemies.filter(func(e) -> bool:
			return is_instance_valid(e) and e.is_inside_tree() and not e.is_dying())
		if not run.enemies.is_empty():
			continue
		if run.wave >= run.waves:
			_complete(i)
			continue
		run.next_t -= delta
		if run.next_t <= 0.0:
			_spawn_wave(i)


func _alive(p: Node) -> bool:
	return p.hp > 0 and not p.is_dead()


## True while at least one participant is alive inside the room.
func _fighting(i: int, run: Dictionary) -> bool:
	for id: int in run.participants:
		var p: Node = main.players.get_node_or_null(str(id))
		if p and _alive(p) and main.arena.room_at(p.global_position) == i:
			return true
	return false


func _spawn_wave(i: int) -> void:
	var run: Dictionary = _runs[i]
	run.wave += 1
	run.next_t = WAVE_GAP
	var c: Dictionary = main.level_layout.chunks[i]
	var region: int = main.level_layout.region
	var base: int = LEVEL_GEN.threat_budget(c.threat, region, run.participants.size())
	var budget := maxi(int(round(base * (1.0 + WAVE_GROWTH * (run.wave - 1)))), MIN_WAVE_BUDGET)
	var away: Array = []
	for id: int in run.participants:
		var p: Node3D = main.players.get_node_or_null(str(id))
		if p:
			away.append(p.global_position)
	var points: Array[Vector3] = main.arena.room_spawn_points(i, away, SPAWN_AWAY)
	if points.size() < 4:
		points = main.arena.room_spawn_points(i, away, 3.0)
	if points.is_empty():
		points = main.arena.room_spawn_points(i, [], 0.0)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([main.level_seed, i, "challenge", run.wave])
	var chance := elite_chance(region, main.run_visited.size()) if elite_chance_override < 0.0 else elite_chance_override
	var n := 0
	while budget >= 2 and not points.is_empty():
		var kind := rng.randi() % 3
		var price: int = ENEMY.cost(kind)
		if price > budget:
			kind = 0
			price = 2
		var buffs := elite_buffs(rng, region) if rng.randf() < chance else 0
		var p: Vector3 = points[rng.randi() % points.size()]
		points.erase(p)
		var e: Node3D = main.spawn_enemy(kind, main.arena.free_point_near(p, n, 0.9), func(en: Node3D) -> void:
			en.elite = buffs
			en.leash_room = i)
		main.rooms.track(i, e)
		run.enemies.append(e)
		budget -= price
		n += 1
	main._announce.rpc("Challenge: wave %d/%d" % [run.wave, run.waves])
	_show_wave.rpc(i, run.wave, run.waves)


func _complete(i: int) -> void:
	var run: Dictionary = _runs[i]
	_runs.erase(i)
	results[i] = "complete"
	_set_sealed.rpc(i, false, [])
	main._announce.rpc("Challenge complete! The gates open")
	if main.loot and main.loot.has_method("spawn_chest"):
		main.loot.spawn_chest(main.arena.room_center(i), "challenge", true, run.participants)
	main.rooms.finish_room(i)


func _fail(i: int) -> void:
	var run: Dictionary = _runs[i]
	_runs.erase(i)
	results[i] = "failed"
	for e in run.enemies:
		if is_instance_valid(e) and e.get_parent() == main.enemies:
			main.enemies.remove_child(e)
			e.queue_free()
	_set_sealed.rpc(i, false, [])
	main._announce.rpc("Challenge failed. The gates open")
	main.rooms.finish_room(i)  # done without a reward: the room never blocks the level


## Host: an enemy died. Elites roll the rare one-time elite chest.
func _on_enemy_died(e: Node3D) -> void:
	if not multiplayer.is_server() or not e.has_method("is_elite") or not e.is_elite():
		return
	if randf() < mythic_chance and main.loot and main.loot.has_method("spawn_chest"):
		elite_chests += 1
		main.loot.spawn_chest(e.global_position, "elite")


# ---------------------------------------------------------------- every peer: gates and HUD

## Host -> everyone: seal (gates up, doorways solid) or unseal room i.
@rpc("authority", "call_local", "reliable")
func _set_sealed(i: int, sealed: bool, participants: Array) -> void:
	var arena: Node = main.arena
	if i < 0 or i >= arena.rooms.size():
		return
	var outside: Array = []
	for pair in arena.room_doorways(i):
		outside.append(pair[0])
	if sealed:
		if _sealed.has(i):
			return
		_sealed[i] = participants
		_build_gates(i)
		arena.set_tiles_solid(outside, true)
	else:
		_sealed.erase(i)
		_wave_text.erase(i)
		arena.set_tiles_solid(outside, false)
		if _gates.has(i):
			_open_gates(_gates[i])
			_gates.erase(i)
	_update_label()


## Gate pieces (wall_gated per doorway tile), one collision body per opening (a side of the room) and
## a red light per opening. Gates sit on the room's edge, like the walls.
func _build_gates(i: int) -> void:
	var arena: Node = main.arena
	var tile: float = arena.TILE
	if _gate_scene == null:
		_gate_scene = load(DUNGEON % GATE_PIECE)
	var root := Node3D.new()
	root.name = "Gates%d" % i
	add_child(root)
	_gates[i] = root
	var glow := StandardMaterial3D.new()
	glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	glow.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glow.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	glow.albedo_color = Color(GATE_COLOR, 0.35)
	var sides := {}  # outward direction -> edge midpoints
	for pair in arena.room_doorways(i):
		var d: Vector2i = pair[0] - pair[1]
		var mid: Vector3 = (arena.tile_pos(pair[0]) + arena.tile_pos(pair[1])) / 2.0
		if not sides.has(d):
			sides[d] = []
		sides[d].append(mid)
	for d: Vector2i in sides:
		var mids: Array = sides[d]
		var x_facing := d.x != 0  # opening in an east / west wall: the gate runs along z
		var low := d == Vector2i(0, 1) or d == Vector2i(1, 0)  # south / east: camera side
		var lo: Vector3 = mids[0]
		var hi: Vector3 = mids[0]
		for m: Vector3 in mids:
			var g: Node3D = _gate_scene.instantiate()
			g.position = m
			g.rotation_degrees.y = 90.0 if x_facing else 0.0
			if low:
				g.scale.y = GATE_LOW_SCALE
			root.add_child(g)
			_overlay(g, glow)
			lo = Vector3(minf(lo.x, m.x), 0, minf(lo.z, m.z))
			hi = Vector3(maxf(hi.x, m.x), 0, maxf(hi.z, m.z))
		var centre := (lo + hi) / 2.0
		var length := (hi.z - lo.z if x_facing else hi.x - lo.x) + tile
		var body := StaticBody3D.new()
		body.name = "Gate_%d_%d" % [d.x, d.y]
		body.collision_layer = 1
		body.collision_mask = 0
		var shape := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(1.0, 4.0, length) if x_facing else Vector3(length, 4.0, 1.0)
		shape.shape = box
		body.add_child(shape)
		body.position = centre + Vector3(0, 2.0, 0)
		body.add_to_group("challenge_gates")
		root.add_child(body)
		var light := OmniLight3D.new()
		light.light_color = GATE_COLOR
		light.light_energy = 1.8
		light.omni_range = 6.0
		light.position = centre + Vector3(0, 1.6, 0) - Vector3(d.x, 0, d.y) * 1.2  # inside the room
		root.add_child(light)
	# Gates rise out of the floor.
	for g in root.get_children():
		if g is Node3D and not (g is StaticBody3D) and not (g is OmniLight3D):
			var y: float = g.position.y
			g.position.y = y - 4.0
			g.create_tween().tween_property(g, "position:y", y, 0.35).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_BACK)


## Unseal: collision goes at once, the gates sink into the floor and are freed.
func _open_gates(root: Node3D) -> void:
	if not is_instance_valid(root):
		return
	for n in root.get_children():
		if n is StaticBody3D or n is OmniLight3D:
			n.queue_free()
	var tw := root.create_tween()
	tw.tween_property(root, "position:y", -4.2, 0.7).set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_QUAD)
	tw.tween_callback(root.queue_free)


func _overlay(node: Node, mat: Material) -> void:
	if node is MeshInstance3D:
		node.material_overlay = mat
	for c in node.get_children():
		_overlay(c, mat)


@rpc("authority", "call_local", "reliable")
func _show_wave(i: int, wave: int, waves: int) -> void:
	if not _sealed.has(i):
		return
	_wave_text[i] = "wave %d/%d" % [wave, waves] if wave > 0 else "sealed"
	_update_label()


## Top-centre HUD line while any challenge room is sealed.
func _update_label() -> void:
	if _label == null:
		if main == null or main.get("ui_layer") == null or _sealed.is_empty():
			return
		_label = Label.new()
		_label.name = "ChallengeLabel"
		_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_label.add_theme_font_size_override("font_size", 20)
		_label.add_theme_color_override("font_color", Color(1.0, 0.55, 0.45))
		_label.add_theme_color_override("font_outline_color", Color(0.1, 0.02, 0.02))
		_label.add_theme_constant_override("outline_size", 6)
		_label.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
		_label.position.y = 64.0
		_label.grow_horizontal = Control.GROW_DIRECTION_BOTH
		main.ui_layer.add_child(_label)
	var parts: Array[String] = []
	for i in _sealed:
		parts.append("%s: %s" % [main.level_layout.chunks[i].name, _wave_text.get(i, "sealed")] if not main.level_layout.is_empty() else _wave_text.get(i, "sealed"))
	_label.text = "Challenge  ·  " + "  ·  ".join(parts)
	_label.visible = not _sealed.is_empty()
