extends RefCounted
## Shared combat visuals: hitbox zones on the ground, the white hit flash, bursts and stun stars.
## Zones are built from the same numbers the hit checks use, so what you see is what hits.


## Flat sector in front of an entity (+Z is forward), plus an optional full disc of inner_radius.
## min_dot is the cosine of the half-angle, the same value the hit check compares against.
static func sector_mesh(radius: float, min_dot: float, inner_radius := 0.0, segments := 28) -> ArrayMesh:
	var half := acos(clampf(min_dot, -1.0, 1.0))
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in segments:
		var a0 := -half + 2.0 * half * i / segments
		var a1 := -half + 2.0 * half * (i + 1) / segments
		st.add_vertex(Vector3.ZERO)
		st.add_vertex(Vector3(sin(a0), 0.0, cos(a0)) * radius)
		st.add_vertex(Vector3(sin(a1), 0.0, cos(a1)) * radius)
	if inner_radius > 0.0:
		for i in segments:
			var b0 := TAU * i / segments
			var b1 := TAU * (i + 1) / segments
			st.add_vertex(Vector3.ZERO)
			st.add_vertex(Vector3(sin(b0), 0.0, cos(b0)) * inner_radius)
			st.add_vertex(Vector3(sin(b1), 0.0, cos(b1)) * inner_radius)
	return st.commit()


static func zone_material(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.no_depth_test = true
	m.albedo_color = color
	m.render_priority = 1
	return m


## Creates a hidden zone under `parent` (follows its rotation).
static func make_zone(parent: Node3D, radius: float, min_dot: float, inner_radius: float, color: Color) -> MeshInstance3D:
	var zone := MeshInstance3D.new()
	zone.mesh = sector_mesh(radius, min_dot, inner_radius)
	zone.material_override = zone_material(color)
	zone.position.y = 0.08
	zone.visible = false
	zone.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(zone)
	return zone


## Briefly overlays every mesh under `root` with white.
static func flash(root: Node, host: Node, duration := 0.14, strength := 0.9) -> void:
	var meshes: Array[MeshInstance3D] = []
	_collect_meshes(root, meshes)
	if meshes.is_empty():
		return
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(1, 1, 1, strength)
	for m in meshes:
		m.material_overlay = mat
	if host.has_meta("flash_tween"):
		var old: Tween = host.get_meta("flash_tween")
		if old and old.is_valid():
			old.kill()
	var tween := host.create_tween()
	host.set_meta("flash_tween", tween)
	tween.tween_property(mat, "albedo_color:a", 0.0, duration)
	tween.tween_callback(func() -> void:
		for m in meshes:
			if is_instance_valid(m) and m.material_overlay == mat:
				m.material_overlay = null)


static func _collect_meshes(node: Node, out: Array[MeshInstance3D]) -> void:
	if node is MeshInstance3D:
		out.append(node)
	for c in node.get_children():
		_collect_meshes(c, out)


## Expanding, fading glow sphere at `local_pos` under `parent` (mage charge flash, fizzle, missile impact).
static func burst(parent: Node3D, local_pos: Vector3, color: Color, size := 1.0, duration := 0.3) -> void:
	var m := MeshInstance3D.new()
	var s := SphereMesh.new()
	s.radius = 0.5
	s.height = 1.0
	s.radial_segments = 16
	s.rings = 8
	m.mesh = s
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = color
	m.material_override = mat
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	m.position = local_pos
	m.scale = Vector3.ONE * size * 0.3
	parent.add_child(m)
	var tw := m.create_tween().set_parallel(true)
	tw.tween_property(m, "scale", Vector3.ONE * size, duration).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_QUAD)
	tw.tween_property(mat, "albedo_color:a", 0.0, duration)
	tw.chain().tween_callback(m.queue_free)


## Three small yellow stars circling above an entity's head (stunned). Hidden until shown.
static func make_stars(parent: Node3D, local_pos: Vector3) -> Node3D:
	var ring := Node3D.new()
	ring.position = local_pos
	ring.visible = false
	ring.set_script(_SPIN_SCRIPT)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(1.0, 0.88, 0.3)
	mat.no_depth_test = true
	mat.render_priority = 3
	for i in 3:
		var star := MeshInstance3D.new()
		var p := PrismMesh.new()
		p.size = Vector3(0.22, 0.22, 0.06)
		star.mesh = p
		star.material_override = mat
		star.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var a := TAU * i / 3.0
		star.position = Vector3(cos(a), 0.0, sin(a)) * 0.45
		ring.add_child(star)
	parent.add_child(ring)
	return ring


const _SPIN_SCRIPT := preload("res://scripts/spin.gd")
