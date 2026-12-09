extends Node3D
## Arrow, magic missile or charged missile. Spawned on every peer by main.gd (_spawn_projectile) so everyone
## sees it fly; only the host's copy checks hits, then tells every peer to remove it (main.gd _end_projectile).
## Flies straight, stops at walls (physics layer 1), hits the first enemy it touches.

const FX := preload("res://scripts/combat_fx.gd")

enum Kind { ARROW, MISSILE, BIG_MISSILE }
## kind -> speed (m/s), hit radius (m, added to the enemy's 0.5 m body), max distance (m), explosion radius (0 = none)
const STATS := [
	{speed = 24.0, radius = 0.15, range = 20.0, blast = 0.0},
	{speed = 16.0, radius = 0.25, range = 16.0, blast = 0.0},
	{speed = 12.0, radius = 0.6, range = 18.0, blast = 2.2},
]
const HEIGHT := 1.1

var id := 0
var kind := Kind.ARROW
var dir := Vector3.FORWARD
var damage := 0
var shooter := 0           # peer id, for damage-weighted XP
var main: Node             # main.gd, host only (hit resolution)
var _travelled := 0.0
var _done := false


func setup(p_id: int, p_kind: int, origin: Vector3, p_dir: Vector3, p_damage: int, p_shooter: int) -> void:
	id = p_id
	kind = p_kind
	dir = Vector3(p_dir.x, 0.0, p_dir.z).normalized()
	damage = p_damage
	shooter = p_shooter
	position = Vector3(origin.x, HEIGHT, origin.z)


func _ready() -> void:
	look_at(global_position + dir, Vector3.UP)
	match kind:
		Kind.ARROW:
			_box(Vector3(0.05, 0.05, 0.75), Color(0.55, 0.38, 0.2), Vector3.ZERO)
			_box(Vector3(0.09, 0.09, 0.14), Color(0.85, 0.85, 0.9), Vector3(0, 0, -0.42))  # head (-Z is forward)
			_box(Vector3(0.16, 0.02, 0.16), Color(0.95, 0.95, 0.95), Vector3(0, 0, 0.32))  # fletching
		Kind.MISSILE:
			_orb(0.17, Color(0.65, 0.45, 1.0), 2.0)
		Kind.BIG_MISSILE:
			_orb(0.45, Color(0.8, 0.6, 1.0), 4.0)


func _physics_process(delta: float) -> void:
	if _done:
		return
	var st: Dictionary = STATS[kind]
	var step: float = st.speed * delta
	var from := global_position
	var to := from + dir * step
	if main != null:  # host: resolve hits along this step
		var q := PhysicsRayQueryParameters3D.create(from, to, 1)
		var wall := get_world_3d().direct_space_state.intersect_ray(q)
		if wall:
			to = wall.position
		var target := _first_enemy(from, to, st.radius + 0.5)
		if target:
			main.projectile_hit(self, target)
			return
		if wall:
			main.projectile_hit(self, null)
			return
	global_position = to
	_travelled += step
	if _travelled >= st.range:
		if main != null:
			main.projectile_hit(self, null)
		else:
			visible = false  # the host removes it shortly


## The enemy closest to `from` whose centre is within `reach` of the segment from -> to.
func _first_enemy(from: Vector3, to: Vector3, reach: float) -> Node3D:
	var best: Node3D = null
	var best_t := INF
	var seg := Vector2(to.x - from.x, to.z - from.z)
	var len2 := maxf(seg.length_squared(), 0.0001)
	for e in main.enemies.get_children():
		if e.is_dying():
			continue
		var rel := Vector2(e.global_position.x - from.x, e.global_position.z - from.z)
		var t := clampf(rel.dot(seg) / len2, 0.0, 1.0)
		if (rel - seg * t).length() <= reach and t < best_t:
			best_t = t
			best = e
	return best


## Every peer: impact effect, then remove.
func finish(at: Vector3) -> void:
	_done = true
	global_position = at
	var parent := get_parent() as Node3D
	if kind == Kind.BIG_MISSILE:
		FX.burst(parent, at, Color(0.85, 0.7, 1.0, 0.8), STATS[kind].blast * 2.0, 0.35)
	elif kind == Kind.MISSILE:
		FX.burst(parent, at, Color(0.7, 0.5, 1.0, 0.8), 0.8, 0.2)
	queue_free()


func _box(size: Vector3, color: Color, offset: Vector3) -> void:
	var m := MeshInstance3D.new()
	var b := BoxMesh.new()
	b.size = size
	m.mesh = b
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.emission_enabled = true
	mat.emission = color * 0.4
	m.material_override = mat
	m.position = offset
	add_child(m)


func _orb(radius: float, color: Color, light: float) -> void:
	var m := MeshInstance3D.new()
	var s := SphereMesh.new()
	s.radius = radius
	s.height = radius * 2.0
	m.mesh = s
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color
	m.material_override = mat
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(m)
	var core := MeshInstance3D.new()
	var cs := SphereMesh.new()
	cs.radius = radius * 0.55
	cs.height = radius * 1.1
	core.mesh = cs
	var cm := StandardMaterial3D.new()
	cm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	cm.albedo_color = Color.WHITE
	core.material_override = cm
	add_child(core)
	var l := OmniLight3D.new()
	l.light_color = color
	l.light_energy = light
	l.omni_range = 2.5 + radius * 4.0
	add_child(l)
