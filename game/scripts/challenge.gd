extends Node
## Challenge areas and elites (child "Challenge" of Main).
## Walking into a "challenge" area (the big rubble areas) seals it: gates rise over every opening on every
## peer, one gate piece per opening tile (wide openings get wide gates), one collision body per opening
## (players inside can't leave, players outside can't get in, enemy pathing treats the openings as solid).
## Each peer nudges its own player off the gate line (participants inwards, everyone else outwards), so
## nobody ends up stuck inside a gate. The players inside at that moment are the participants. The host
## then sends waves (BASE_WAVES + turn / TURNS_PER_WAVE, max MAX_WAVES; budget from level_gen.threat_budget
## for the participants and main.run_turn, growing each wave; elites more likely every turn). Clearing the last wave opens the gates and drops a per-participant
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
##   roll_elite(rng, turn) -> int   static: elite bits for normal-area spawns (rooms.gd calls it)
##   elite_chance(turn), elite_buffs(rng, turn), wave_count(turn)   static
## Wave spawn RNG mixes in main.run_turn: same turn -> same waves, a later visit -> new mobs.
##   reset(), sync_to(peer_id)

const ENEMY := preload("res://scripts/enemy.gd")
const LEVEL_GEN := preload("res://scripts/level_gen.gd")
const DUNGEON := "res://assets/kaykit/dungeon/%s.glb"

const BASE_WAVES := 3              # waves = BASE_WAVES + turn / TURNS_PER_WAVE, capped at MAX_WAVES
const TURNS_PER_WAVE := 4          # turn 0-3: 3 waves, 4-7: 4, 8+: 5
const MAX_WAVES := 5
const WAVE_GROWTH := 0.25          # each wave's budget is +25% over the previous one's base
const MIN_WAVE_BUDGET := 4         # at least two minions per wave
const WAVE_GAP := 2.5              # seconds between a wave dying and the next one rising
const FAIL_DELAY := 3.0            # every participant down (or out of the room) this long = failed
const SPAWN_AWAY := 7.0            # wave spawns keep this far from the participants (m)
const ELITE_BASE := 0.08           # challenge elite chance: base + per turn, capped (turn 10: 33%)
const ELITE_PER_TURN := 0.025
const ELITE_MAX := 0.5
const TWO_BUFF_CHANCE := 0.25      # from turn TWO_BUFF_MIN_TURN: chance an elite rolls two buffs
const TWO_BUFF_MIN_TURN := 4
const ELITE_CHANCE_NORMAL := 0.05  # roll_elite() for normal areas, from turn ELITE_NORMAL_MIN_TURN on (rooms.gd spawn_chunk)
const ELITE_NORMAL_MIN_TURN := 4
const GATE_CLEAR := 1.1            # m: players are nudged this far off a gate line when it rises (half gate + body + margin)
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


## Elite chance in challenge areas: grows with every turn of the run (main.run_turn).
static func elite_chance(turn: int) -> float:
	return minf(ELITE_BASE + ELITE_PER_TURN * maxi(turn, 0), ELITE_MAX)


## Number of waves in a challenge area at this turn.
static func wave_count(turn: int) -> int:
	return mini(BASE_WAVES + maxi(turn, 0) / TURNS_PER_WAVE, MAX_WAVES)


## Wave spawn RNG seed: same level, area, wave and turn -> same mobs; a later visit rerolls them.
static func wave_seed(level_seed: int, i: int, wave: int, turn: int) -> int:
	return hash([level_seed, i, "challenge", wave, turn])


## Random elite buff bits: one buff, or two different ones from turn TWO_BUFF_MIN_TURN (TWO_BUFF_CHANCE).
static func elite_buffs(rng: RandomNumberGenerator, turn: int) -> int:
	var n := 2 if turn >= TWO_BUFF_MIN_TURN and rng.randf() < TWO_BUFF_CHANCE else 1
	var pool: Array = ENEMY.ELITE_BUFFS.duplicate()
	var bits := 0
	for k in n:
		var b: int = pool[rng.randi() % pool.size()]
		pool.erase(b)
		bits |= b
	return bits


## Elite roll for a normal area's spawn (not challenge waves): ELITE_CHANCE_NORMAL from turn
## ELITE_NORMAL_MIN_TURN on, else 0. rooms.gd passes the result to spawn_enemy's setup (e.elite = ...).
static func roll_elite(rng: RandomNumberGenerator, turn: int) -> int:
	if turn < ELITE_NORMAL_MIN_TURN or rng.randf() >= ELITE_CHANCE_NORMAL:
		return 0
	return elite_buffs(rng, turn)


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
	_runs[i] = {"participants": participants, "wave": 0, "waves": wave_count(main.run_turn),
		"enemies": [], "next_t": WAVE_GAP, "fail_t": 0.0, "turn": main.run_turn}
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
	var turn: int = run.turn
	var base: int = main.rooms.budget_for(c)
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
	rng.seed = wave_seed(main.level_seed, i, run.wave, turn)
	var chance := elite_chance(turn) if elite_chance_override < 0.0 else elite_chance_override
	var n := 0
	while budget >= 2 and not points.is_empty():
		var kind := rng.randi() % 3
		var price: int = ENEMY.cost(kind)
		if price > budget:
			kind = 0
			price = 2
		var buffs := elite_buffs(rng, turn) if rng.randf() < chance else 0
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
		main.loot.spawn_chest(main.arena.room_center(i), "challenge", true, run.participants, main.rooms.budget_for(main.level_layout.chunks[i]), i)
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

## Host -> everyone: seal (gates up, opening tiles solid) or unseal area i.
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
		_clear_gates(i, participants)
		arena.set_tiles_solid(outside, true)
	else:
		_sealed.erase(i)
		_wave_text.erase(i)
		arena.set_tiles_solid(outside, false)
		if _gates.has(i):
			_open_gates(_gates[i])
			_gates.erase(i)
	_update_label()


## Gate pieces (wall_gated per opening tile), one collision body and one red light per opening (a contiguous
## run of opening tiles on one edge line, see arena.room_openings). Gates sit on the area's edge, like walls.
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
	var k := 0
	for op: Dictionary in arena.room_openings(i):
		var d: Vector2i = op.dir
		var x_facing := d.x != 0  # opening in an east / west edge: the gate runs along z
		var low := d == Vector2i(0, 1) or d == Vector2i(1, 0)  # south / east: camera side
		var centre := Vector3.ZERO
		for pair in op.pairs:
			var m: Vector3 = (arena.tile_pos(pair[0]) + arena.tile_pos(pair[1])) / 2.0
			centre += m / op.pairs.size()
			var g: Node3D = _gate_scene.instantiate()
			g.position = m
			g.rotation_degrees.y = 90.0 if x_facing else 0.0
			if low:
				g.scale.y = GATE_LOW_SCALE
			root.add_child(g)
			_overlay(g, glow)
		var length: float = op.pairs.size() * tile
		var body := StaticBody3D.new()
		body.name = "Gate_%d" % k
		k += 1
		body.collision_layer = 1 | arena.VISION_BLOCKER_LAYER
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
		light.omni_range = 6.0 + length * 0.25
		light.position = centre + Vector3(0, 1.6, 0) - Vector3(d.x, 0, d.y) * 1.2  # inside the area
		root.add_child(light)
	# Gates rise out of the floor.
	for g in root.get_children():
		if g is Node3D and not (g is StaticBody3D) and not (g is OmniLight3D):
			var y: float = g.position.y
			g.position.y = y - 4.0
			g.create_tween().tween_property(g, "position:y", y, 0.35).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_BACK)


## Every peer: if the local player stands on a gate line as it rises, nudge them GATE_CLEAR m off it: participants
## into the area, everyone else out of it (players own their movement, so each peer moves its own).
func _clear_gates(i: int, participants: Array) -> void:
	var me: Node3D = main.players.get_node_or_null(str(multiplayer.get_unique_id())) if main.get("players") else null
	if me == null:
		return
	var arena: Node = main.arena
	var inside: bool = me.name.to_int() in participants
	for op: Dictionary in arena.room_openings(i):
		var n := Vector3(op.dir.x, 0, op.dir.y)  # outwards
		for pair in op.pairs:
			var edge: Vector3 = (arena.tile_pos(pair[0]) + arena.tile_pos(pair[1])) / 2.0
			var rel := me.global_position - edge
			rel.y = 0.0
			var depth := rel.dot(n)  # > 0: outside the area
			var lateral := (rel - n * depth).length()
			if lateral > arena.TILE / 2.0 + 0.5 or absf(depth) >= GATE_CLEAR:
				continue
			var want := -GATE_CLEAR if inside else GATE_CLEAR
			me.global_position += n * (want - depth)
			return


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
