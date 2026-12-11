extends Node3D
## Sacrificial revive altar. arena.gd places one in each "reviveshrine" area at shrine_pos(i) (plus a
## ~2.2 x 1.6 m collision box); revive.gd handles the sacrifice and calls pulse() on every peer when someone
## is raised. build() returns a Node3D centred on `pos`, front facing +z, carrying this script:
##   - a stone plinth and altar block (KayKit floor_foundation_allsides), a dark slab top with a blood basin,
##     blood running down the front and pooling on the plinth
##   - two short columns behind it with a sagging iron chain between them (links built from tori)
##   - skulls (KayKit skeleton head + jaw meshes) and bones, lit and melted candles (KayKit candles)
##   - a dim flickering red glow, a few embers rising from the basin, and a short label
## pulse(): red flash, basin flare, a burst of embers and a ring on the floor (the sacrifice).

const PIECE := "res://assets/kaykit/dungeon/%s.glb"
const SKULL_MODEL := "res://assets/kaykit/skeletons/Skeleton_Minion.glb"
const GROUP := "revive_altar"            # every altar node is in this group (revive.gd finds them)
const LABEL := "Sacrificial altar"
const GLOW_COLOR := Color(1.0, 0.16, 0.08)
const GLOW_ENERGY := 0.9                  # the steady red glow (dark rooms: a beacon, not a lamp)
const GLOW_RANGE := 5.5
const FLICKER := 0.22                     # +- share of GLOW_ENERGY
const PULSE_TIME := 1.4                   # s: the sacrifice flash fades over this
const PULSE_ENERGY := 7.0                 # glow energy at the peak of a pulse
const BEAM_HEIGHT := 4.0                  # the pillar of red light rising from the basin during a pulse
const BLOOD := Color(0.36, 0.01, 0.02)
const BLOOD_GLOW := Color(0.9, 0.05, 0.02)
const BONE := Color(0.86, 0.82, 0.7)
const IRON := Color(0.16, 0.15, 0.15)
const SLAB_TOP := 1.06
const CIRCLE_RADIUS := 2.5                # floor circle = revive.gd SHRINE_RANGE
const RUNES := 6                          # rune marks inside the circle                    # height of the altar's top surface
## Slab stone per region (subtle): grey keep, mossy marsh, pale capital.
const REGION_STONE := [Color(0.3, 0.28, 0.3), Color(0.26, 0.3, 0.26), Color(0.36, 0.34, 0.36)]

static var _skull_meshes: Array = []      # [head: Mesh, jaw: Mesh, offset: Vector3, height: float] (cached)

var _glow: OmniLight3D
var _basin_mat: StandardMaterial3D
var _embers: CPUParticles3D
var _burst: CPUParticles3D
var _ring: MeshInstance3D
var _ring_mat: StandardMaterial3D
var _beam: MeshInstance3D
var _beam_mat: StandardMaterial3D
var _t := 0.0
var _pulse_t := -1.0                      # time since the last pulse (< 0: none running)
var _candle_pairs: Array = []


## The altar for a revive shrine area at `pos` (floor level).
static func build(pos: Vector3, region: int) -> Node3D:
	var root: Node3D = load("res://scripts/altar.gd").new()
	root.name = "Altar"
	root.position = pos
	root.add_to_group(GROUP)
	root._assemble(region)
	return root


## Plays the sacrifice effect on `altar` (an altar node from build(); anything else is ignored).
static func pulse(altar: Node) -> void:
	if altar != null and altar.has_method("play_pulse"):
		altar.play_pulse()


## The altar nearest to `pos` among `tree`'s altars, or null.
static func nearest(tree: SceneTree, pos: Vector3) -> Node3D:
	var best: Node3D = null
	var best_d := INF
	for n in tree.get_nodes_in_group(GROUP):
		var d: float = (n as Node3D).global_position.distance_squared_to(pos)
		if d < best_d:
			best_d = d
			best = n
	return best


func _process(delta: float) -> void:
	_t += delta
	var e := GLOW_ENERGY * (1.0 + FLICKER * (0.6 * sin(_t * 7.3) + 0.4 * sin(_t * 17.1 + 1.3)))
	var basin := 1.2 + 0.25 * sin(_t * 3.1)
	if _pulse_t >= 0.0:
		_pulse_t += delta
		var k := 1.0 - _pulse_t / PULSE_TIME
		if k <= 0.0:
			_pulse_t = -1.0
			_ring.visible = false
			_beam.visible = false
		else:
			var f := k * k
			e += PULSE_ENERGY * f
			basin += 6.0 * f
			var s := 0.4 + 3.2 * (1.0 - k)
			_ring.scale = Vector3(s, 1.0, s)
			_ring_mat.albedo_color.a = 0.85 * k
			_beam_mat.albedo_color.a = 0.55 * f
			_beam.scale = Vector3(1.0 + 0.6 * (1.0 - k), 1.0, 1.0 + 0.6 * (1.0 - k))
	_glow.light_energy = e
	_basin_mat.emission_energy_multiplier = basin


## Every peer: flash, flare and a burst of embers (someone was just raised here).
func play_pulse() -> void:
	_pulse_t = 0.0
	_ring.visible = true
	_beam.visible = true
	_burst.restart()
	_burst.emitting = true


# ---------------------------------------------------------------- construction

func _assemble(region: int) -> void:
	var stone := _mat(REGION_STONE[clampi(region, 0, REGION_STONE.size() - 1)], 0.95)
	var blood := _mat(BLOOD, 0.25)
	blood.metallic_specular = 0.8
	# Plinth and altar block (KayKit foundation stone, squashed).
	_piece("floor_foundation_allsides", Vector3(0, 0, -0.2), Vector3(1.0, 0.1, 0.72))
	_piece("wall_half", Vector3(-0.8, 0.2, -0.2), Vector3(0.8, 0.2, 0.92))
	# Slab top, slightly overhanging, with a carved rim around the basin.
	_box(Vector3(1.86, 0.1, 1.08), Vector3(0, SLAB_TOP - 0.05, -0.2), stone)
	var rim := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 0.36
	torus.outer_radius = 0.5
	torus.rings = 24
	torus.ring_segments = 8
	rim.mesh = torus
	rim.scale = Vector3(1, 0.6, 0.8)
	rim.position = Vector3(0, SLAB_TOP + 0.02, -0.2)
	rim.material_override = stone
	add_child(rim)
	_basin_mat = _mat(BLOOD, 0.15)
	_basin_mat.emission_enabled = true
	_basin_mat.emission = BLOOD_GLOW
	_basin_mat.emission_energy_multiplier = 1.2
	var basin := _cyl(0.4, 0.04, Vector3(0, SLAB_TOP + 0.01, -0.2), _basin_mat)
	basin.scale = Vector3(1, 1, 0.8)
	# A groove from the basin to the front edge, blood running down the front and pooling on the plinth.
	_box(Vector3(0.08, 0.02, 0.3), Vector3(0.0, SLAB_TOP + 0.005, 0.18), _basin_mat)
	var drip := _mat(BLOOD, 0.25)
	drip.emission_enabled = true
	drip.emission = BLOOD_GLOW
	drip.emission_energy_multiplier = 0.35
	_box(Vector3(0.12, 0.62, 0.03), Vector3(0.0, SLAB_TOP - 0.31, 0.27), drip)
	_box(Vector3(0.07, 0.36, 0.03), Vector3(-0.3, SLAB_TOP - 0.18, 0.27), drip)
	_box(Vector3(0.06, 0.7, 0.03), Vector3(0.44, SLAB_TOP - 0.35, 0.27), drip)
	var pool := _cyl(0.42, 0.015, Vector3(0.05, 0.205, 0.44), blood)
	pool.scale = Vector3(1.25, 1, 0.5)
	_cyl(0.16, 0.015, Vector3(-0.52, 0.205, 0.46), blood)
	# Columns behind with a chain between them.
	for x in [-0.82, 0.82]:
		_piece("column", Vector3(x, 0.2, -0.78), Vector3(0.72, 1.45, 0.72))
	for x in [-0.82, 0.82]:
		_skull(Vector3(x, 2.23, -0.78), 0.32, 30.0 if x < 0 else -10.0)
	var iron := _mat(IRON, 0.5)
	iron.metallic = 0.7
	_chain(Vector3(-0.82, 2.18, -0.78), Vector3(0.82, 2.18, -0.78), 0.42, iron)
	_chain(Vector3(-0.82, 2.1, -0.66), Vector3(-0.58, SLAB_TOP + 0.08, -0.56), 0.05, iron)
	_chain(Vector3(0.82, 2.1, -0.66), Vector3(0.6, SLAB_TOP + 0.08, -0.56), 0.05, iron)
	# Skulls: two on the slab, a pile at the front-left foot, one at the right; bones scattered.
	var bone := _mat(BONE, 0.7)
	_skull(Vector3(-0.62, SLAB_TOP, -0.05), 0.3, 25.0)
	_skull(Vector3(0.66, SLAB_TOP, -0.42), 0.26, -30.0)
	_skull(Vector3(-0.95, 0.2, 0.42), 0.3, 40.0)
	_skull(Vector3(-1.2, 0.0, 0.62), 0.27, -10.0)
	_skull(Vector3(-0.98, 0.42, 0.5), 0.24, 70.0, -18.0)
	_skull(Vector3(1.12, 0.0, 0.62), 0.28, -50.0)
	_bone(Vector3(-0.55, 0.22, 0.52), 0.5, 70.0, bone)
	_bone(Vector3(0.78, 0.22, 0.48), 0.42, -20.0, bone)
	_bone(Vector3(0.95, 0.02, 0.85), 0.46, 35.0, bone)
	_bone(Vector3(0.35, SLAB_TOP, -0.55), 0.36, 80.0, bone)
	# Candles: on the slab corners and at the foot, melted ones among them.
	_candle(Vector3(-0.72, SLAB_TOP, -0.52), 0.55)
	_candle(Vector3(-0.5, SLAB_TOP, -0.6), 0.55, true)
	_piece("candle_melted", Vector3(0.74, SLAB_TOP, -0.12), Vector3.ONE * 0.5)
	_candle(Vector3(0.62, SLAB_TOP, 0.05), 0.5, true)
	for shift in [Vector3.ZERO, Vector3(0.08, 0.0, 0.13), Vector3(-0.11, 0.0, 0.06)]:
		_candle(Vector3(1.05, 0.2, 0.25) + shift, 0.55, true)
	_candle(Vector3(-1.32, 0.0, 0.2), 0.75)
	_piece("candle_melted", Vector3(1.35, 0.0, 0.35), Vector3.ONE * 0.6)
	# Glow, embers, the pulse burst and floor ring, label.
	_glow = OmniLight3D.new()
	_glow.light_color = GLOW_COLOR
	_glow.light_energy = GLOW_ENERGY
	_glow.omni_range = GLOW_RANGE
	_glow.omni_attenuation = 1.4
	_glow.position = Vector3(0, 1.7, 0.2)
	add_child(_glow)
	_embers = _particles(10, 1.8, 0.0, Vector3(0, SLAB_TOP + 0.05, -0.2), 0.3, 0.5, 1.0, 0.05)
	_embers.emitting = true
	_burst = _particles(80, 1.2, 0.9, Vector3(0, SLAB_TOP + 0.1, -0.2), 0.35, 2.0, 4.5, 0.11)
	_burst.one_shot = true
	_burst.emitting = false
	_ring_mat = _mat(BLOOD_GLOW, 1.0)
	_ring_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_ring_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_ring = MeshInstance3D.new()
	var rt := TorusMesh.new()
	rt.inner_radius = 0.9
	rt.outer_radius = 1.0
	rt.rings = 40
	rt.ring_segments = 4
	_ring.mesh = rt
	_ring.position = Vector3(0, 0.06, -0.2)
	_ring.material_override = _ring_mat
	_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ring.visible = false
	add_child(_ring)
	_beam_mat = _ring_mat.duplicate()
	_beam_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_beam_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_beam = MeshInstance3D.new()
	var bc := CylinderMesh.new()
	bc.top_radius = 0.15
	bc.bottom_radius = 0.42
	bc.height = BEAM_HEIGHT
	bc.radial_segments = 16
	bc.cap_top = false
	bc.cap_bottom = false
	_beam.mesh = bc
	_beam.position = Vector3(0, SLAB_TOP + BEAM_HEIGHT / 2.0, -0.2)
	_beam.material_override = _beam_mat
	_beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_beam.visible = false
	add_child(_beam)
	# A carved circle on the floor: the area where living players can make the sacrifice.
	var circle := MeshInstance3D.new()
	var ct := TorusMesh.new()
	ct.inner_radius = CIRCLE_RADIUS - 0.1
	ct.outer_radius = CIRCLE_RADIUS
	ct.rings = 64
	ct.ring_segments = 4
	circle.mesh = ct
	circle.scale = Vector3(1, 0.1, 1)
	circle.position = Vector3(0, 0.05, 0)
	var cm := _mat(Color(0.6, 0.04, 0.03, 0.7), 1.0)
	cm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	cm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	circle.material_override = cm
	circle.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(circle)
	for k in RUNES:
		var a := TAU * k / RUNES + PI / RUNES
		var rune := _box(Vector3(0.36, 0.012, 0.1), Vector3(cos(a), 0.0, sin(a)) * (CIRCLE_RADIUS - 0.32) + Vector3(0, 0.03, 0), cm)
		rune.rotation.y = -a + (0.5 if k % 2 == 0 else -0.5)
		rune.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var label := Label3D.new()
	label.text = LABEL
	label.font_size = 40
	label.pixel_size = 0.011
	label.outline_size = 12
	label.outline_modulate = Color(0.08, 0.0, 0.0)
	label.modulate = Color(1.0, 0.42, 0.36)
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.position = Vector3(0, 2.9, -0.3)
	add_child(label)


func _candle(at: Vector3, candle_scale: float, thin := false) -> void:
	var piece := "candle_thin" if thin else "candle"
	var unlit := _piece(piece, at, Vector3.ONE * candle_scale)
	var lit := _piece(piece + "_lit", at, Vector3.ONE * candle_scale)
	unlit.hide()
	_candle_pairs.append([unlit, lit])


func set_candles_lit(lit: bool) -> void:
	for pair in _candle_pairs:
		pair[0].visible = not lit
		pair[1].visible = lit


func _piece(piece: String, pos: Vector3, scl := Vector3.ONE, rot_y_deg := 0.0) -> Node3D:
	var scene: PackedScene = load(PIECE % piece)
	if scene == null:
		return null
	var n: Node3D = scene.instantiate()
	n.position = pos
	n.scale = scl
	n.rotation_degrees.y = rot_y_deg
	add_child(n)
	return n


func _mat(color: Color, roughness: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = roughness
	return m


func _box(size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	var b := BoxMesh.new()
	b.size = size
	m.mesh = b
	m.position = pos
	m.material_override = mat
	add_child(m)
	return m


func _cyl(radius: float, height: float, pos: Vector3, mat: Material) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	var c := CylinderMesh.new()
	c.top_radius = radius
	c.bottom_radius = radius
	c.height = height
	c.radial_segments = 24
	c.rings = 1
	m.mesh = c
	m.position = pos + Vector3(0, height / 2.0, 0)
	m.material_override = mat
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(m)
	return m


## Iron links from a to b, sagging `sag` m in the middle (alternate links turned 90 degrees).
func _chain(a: Vector3, b: Vector3, sag: float, mat: Material) -> void:
	var link := TorusMesh.new()
	link.inner_radius = 0.035
	link.outer_radius = 0.065
	link.rings = 10
	link.ring_segments = 5
	var n := maxi(3, int(a.distance_to(b) / 0.1))
	var prev := a
	for k in range(1, n + 1):
		var t := float(k) / n
		var p := a.lerp(b, t) + Vector3(0, -sag * 4.0 * t * (1.0 - t), 0)
		var mid := (prev + p) / 2.0
		var dir := (p - prev).normalized()
		var m := MeshInstance3D.new()
		m.mesh = link
		m.material_override = mat
		# Torus lies in its local XZ plane: stretch it along the chain and stand every other link up.
		var up := Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.9 else Vector3.FORWARD
		var basis := Basis.looking_at(dir, up)  # -z along the chain
		if k % 2 == 0:
			basis = basis * Basis(Vector3(0, 0, 1), PI / 2.0)
		m.transform = Transform3D(basis * Basis.from_scale(Vector3(0.8, 1.0, 1.3)), mid)
		add_child(m)
		prev = p


## A skull (KayKit skeleton head and jaw) sitting on the surface at `pos`, `size` m tall.
func _skull(pos: Vector3, size: float, yaw_deg: float, tilt_deg := 0.0) -> void:
	if _skull_meshes.is_empty():
		_skull_meshes = _load_skull()
	if _skull_meshes.is_empty():
		return
	var holder := Node3D.new()
	holder.position = pos
	holder.rotation_degrees = Vector3(tilt_deg, yaw_deg, 0)
	var s: float = size / _skull_meshes[3]
	holder.scale = Vector3.ONE * s
	add_child(holder)
	for k in 2:
		var m := MeshInstance3D.new()
		m.mesh = _skull_meshes[k]
		m.position = _skull_meshes[2]
		holder.add_child(m)


## [head mesh, jaw mesh, offset that puts the skull's bottom centre at the origin, height] or [].
static func _load_skull() -> Array:
	var scene: PackedScene = load(SKULL_MODEL)
	if scene == null:
		return []
	var inst := scene.instantiate()
	var head: MeshInstance3D = inst.find_child("Skeleton_Minion_Head", true, false)
	var jaw: MeshInstance3D = inst.find_child("Skeleton_Minion_Jaw", true, false)
	var out: Array = []
	if head != null and jaw != null:
		var box := head.mesh.get_aabb().merge(jaw.mesh.get_aabb())
		var bottom := Vector3(box.get_center().x, box.position.y, box.get_center().z)
		out = [head.mesh, jaw.mesh, -bottom, box.size.y]
	inst.free()
	return out


## A bone lying on the surface at `pos`: a shaft with knobbed ends.
func _bone(pos: Vector3, length: float, yaw_deg: float, mat: Material) -> void:
	var holder := Node3D.new()
	holder.position = pos + Vector3(0, 0.04, 0)
	holder.rotation_degrees.y = yaw_deg
	add_child(holder)
	var shaft := MeshInstance3D.new()
	var c := CylinderMesh.new()
	c.top_radius = 0.028
	c.bottom_radius = 0.028
	c.height = length
	c.radial_segments = 8
	shaft.mesh = c
	shaft.rotation_degrees.z = 90.0
	shaft.material_override = mat
	holder.add_child(shaft)
	var knob := SphereMesh.new()
	knob.radius = 0.045
	knob.height = 0.09
	knob.radial_segments = 8
	knob.rings = 4
	for x in [-length / 2.0, length / 2.0]:
		for z in [-0.03, 0.03]:
			var m := MeshInstance3D.new()
			m.mesh = knob
			m.position = Vector3(x, 0, z)
			m.material_override = mat
			holder.add_child(m)


## Glowing ember particles rising from `pos`.
func _particles(amount: int, life: float, explosive: float, pos: Vector3, radius: float, v_min: float,
		v_max: float, size: float) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.amount = amount
	p.lifetime = life
	p.explosiveness = explosive
	p.position = pos
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = radius
	p.direction = Vector3.UP
	p.spread = 25.0 if explosive < 0.5 else 40.0
	p.gravity = Vector3(0, 0.4, 0) if explosive < 0.5 else Vector3(0, -2.0, 0)
	p.initial_velocity_min = v_min
	p.initial_velocity_max = v_max
	p.scale_amount_min = 0.6
	p.scale_amount_max = 1.3
	var fade := Gradient.new()
	fade.set_color(0, Color(1.0, 0.55, 0.2, 1.0))
	fade.set_color(1, Color(0.8, 0.05, 0.02, 0.0))
	p.color_ramp = fade
	var quad := SphereMesh.new()
	quad.radius = size / 2.0
	quad.height = size
	quad.radial_segments = 6
	quad.rings = 3
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.vertex_color_use_as_albedo = true
	quad.material = m
	p.mesh = quad
	add_child(p)
	return p
