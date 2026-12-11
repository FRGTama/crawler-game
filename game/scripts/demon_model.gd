extends RefCounted
## Rigid low-poly armor and anatomy attached to the existing Barbarian animation rig.

const BODY := Color("441017")
const SKIN := Color("9a2429")
const ARMOR := Color("281016")
const BONE := Color("b54838")
const MEMBRANE := Color("5d1723")
const EMBER := Color("ff472e")


static func apply_to(model: Node3D) -> void:
	model.scale *= 1.24
	var flesh := _material(SKIN)
	var hide := _material(BODY)
	var armor := _material(ARMOR)
	var bone := _material(BONE)
	var glow := _material(EMBER, 1.15)
	var wing := _material(MEMBRANE)
	wing.cull_mode = BaseMaterial3D.CULL_DISABLED
	for mesh: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		if mesh.name in [&"Barbarian_Head", &"Barbarian_Hat", &"Barbarian_Cape", &"2H_Axe"]:
			mesh.hide()
		elif String(mesh.name).begins_with("Barbarian_Arm"):
			mesh.material_override = flesh
		else:
			mesh.material_override = hide
	var rig := model.find_child("Skeleton3D", true, false) as Skeleton3D
	_build_head(_attach(rig, &"head", "DemonSkull"), hide, bone, armor, glow)
	_build_back(_attach(rig, &"chest", "DemonArmor"), hide, armor, bone, wing, glow)
	_build_tail(_attach(rig, &"hips", "DemonTail"), hide, bone)
	_build_claws(_attach(rig, &"hand.l", "LeftClaws"), hide, bone)
	_build_claws(_attach(rig, &"hand.r", "RightClaws"), hide, bone)


static func _attach(rig: Skeleton3D, bone: StringName, part_name: String) -> BoneAttachment3D:
	var part := BoneAttachment3D.new()
	part.name = part_name
	part.bone_name = bone
	rig.add_child(part)
	return part


static func _build_head(head: Node3D, hide: Material, bone: Material, armor: Material, glow: Material) -> void:
	_facet(head, Vector3(0.0, 0.40, -0.025), Vector3(0.85, 0.75, 0.79), hide)
	_facet(head, Vector3(0.0, 0.16, 0.145), Vector3(0.58, 0.32, 0.58), armor)
	_facet(head, Vector3(0.0, 0.29, 0.295), Vector3(0.24, 0.22, 0.26), bone)
	for side in [-1, 1]:
		_facet(head, Vector3(side * 0.31, 0.24, 0.24), Vector3(0.24, 0.27, 0.32), bone)
		var socket := _box(head, Vector3(side * 0.19, 0.41, 0.331), Vector3(0.27, 0.125, 0.075), armor)
		socket.rotation.z = side * 0.23
		_box(socket, Vector3(0.0, -0.013, 0.046), Vector3(0.191, 0.046, 0.03), glow)
		var brow := _box(head, Vector3(side * 0.205, 0.48, 0.324), Vector3(0.28, 0.075, 0.115), bone)
		brow.rotation.z = side * 0.24
		_segment(head, Vector3(side * 0.14, 0.218, 0.391), Vector3(side * 0.115, 0.064, 0.43), 0.047, 0.0, bone)
		var base := Vector3(side * 0.30, 0.59, -0.025)
		var lower := Vector3(side * 0.46, 0.78, -0.071)
		var upper := Vector3(side * 0.56, 0.99, -0.20)
		var tip := Vector3(side * 0.55, 1.19, -0.35)
		_taper(head, [base, lower, upper, tip], [0.15, 0.115, 0.072, 0.0], bone)


static func _build_back(chest: Node3D, hide: Material, armor: Material, bone: Material, wing: Material, glow: Material) -> void:
	_facet(chest, Vector3(0.0, 0.115, 0.34), Vector3(0.69, 0.43, 0.24), armor)
	_box(chest, Vector3(0.0, 0.15, 0.462), Vector3(0.123, 0.123, 0.034), glow).rotation.z = PI * 0.25
	for side in [-1, 1]:
		_facet(chest, Vector3(side * 0.45, 0.20, 0.04), Vector3(0.44, 0.34, 0.52), hide)
		_segment(chest, Vector3(side * 0.47, 0.22, 0.04), Vector3(side * 0.65, 0.48, -0.03), 0.13, 0.0, bone)
		_segment(chest, Vector3(side * 0.44, 0.17, -0.10), Vector3(side * 0.52, 0.37, -0.25), 0.10, 0.0, bone)
		var root := Vector3(side * 0.16, 0.19, -0.24)
		var elbow := Vector3(side * 0.68, 0.65, -0.43)
		var tip := Vector3(side * 1.13, 0.35, -0.53)
		var lower := Vector3(side * 0.80, -0.24, -0.55)
		var middle := Vector3(side * 0.52, -0.12, -0.49)
		_tri(chest, root, elbow, middle, wing)
		_tri(chest, elbow, tip, middle, wing)
		_tri(chest, tip, lower, middle, wing)
		_segment(chest, root, elbow, 0.075, 0.047, hide)
		_segment(chest, elbow, tip, 0.05, 0.009, bone)
		_segment(chest, elbow, lower, 0.04, 0.002, hide)
		_segment(chest, elbow, middle, 0.031, 0.001, hide)
		_segment(chest, elbow, elbow + Vector3(side * 0.04, 0.13, -0.04), 0.055, 0.0, bone)


static func _build_claws(hand: Node3D, hide: Material, bone: Material) -> void:
	_facet(hand, Vector3(0.0, 0.09, 0.0), Vector3(0.28, 0.22, 0.27), hide)
	for finger in [-1, 0, 1]:
		var root := Vector3(finger * 0.082, 0.133, 0.02)
		var bend := Vector3(finger * 0.099, 0.256, 0.04)
		var tip := Vector3(finger * 0.107, 0.385 - absf(finger) * 0.035, -0.055)
		_taper(hand, [root, bend, tip], [0.052, 0.038, 0.0], bone)


static func _build_tail(hips: Node3D, hide: Material, bone: Material) -> void:
	var tail := Node3D.new()
	tail.name = "TailWhip"
	hips.add_child(tail)
	var base := Vector3(0.0, 0.11, -0.22)
	var lower := Vector3(-0.03, -0.12, -0.64)
	var bend := Vector3(0.15, -0.17, -1.00)
	var end := Vector3(0.35, 0.035, -1.19)
	_taper(tail, [base, lower, bend, end], [0.145, 0.105, 0.071, 0.025], hide)
	var tip_direction := (end - bend).normalized()
	_taper(tail, [end - tip_direction * 0.08, end + tip_direction * 0.035, end + tip_direction * 0.255],
		[0.055, 0.135, 0.0], bone)


static func _material(color: Color, light := 0.0) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.88
	if light > 0.0:
		material.emission_enabled = true
		material.emission = color
		material.emission_energy_multiplier = light
	return material


static func _mesh(parent: Node3D, mesh: Mesh, at: Vector3, material: Material) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	part.mesh = mesh
	part.material_override = material
	part.position = at
	parent.add_child(part)
	return part


static func _box(parent: Node3D, at: Vector3, size: Vector3, material: Material) -> MeshInstance3D:
	var box := BoxMesh.new()
	box.size = size
	return _mesh(parent, box, at, material)


static func _facet(parent: Node3D, at: Vector3, size: Vector3, material: Material) -> void:
	var mesh := SphereMesh.new()
	mesh.radial_segments = 7
	mesh.rings = 2
	_mesh(parent, mesh, at, material).scale = size


static func _segment(parent: Node3D, a: Vector3, b: Vector3, start: float, end: float, material: Material) -> void:
	var mesh := CylinderMesh.new()
	mesh.bottom_radius = start
	mesh.top_radius = end
	mesh.height = a.distance_to(b)
	mesh.radial_segments = 5
	mesh.rings = 0
	var part := _mesh(parent, mesh, (a + b) * 0.5, material)
	part.quaternion = Quaternion(Vector3.UP, (b - a).normalized())


## Connect cross-sections through each bend so the horns and tail remain solid when viewed close up.
static func _taper(parent: Node3D, points: Array[Vector3], radii: Array[float], material: Material) -> void:
	const SIDES := 5
	var rings: Array[PackedVector3Array] = []
	for i in points.size():
		var tangent := (points[mini(i + 1, points.size() - 1)] - points[maxi(0, i - 1)]).normalized()
		var across := tangent.cross(Vector3.LEFT).normalized()
		var up := tangent.cross(across)
		var ring := PackedVector3Array()
		for side in SIDES:
			var angle := TAU * side / SIDES
			ring.append(points[i] + (across * cos(angle) + up * sin(angle)) * radii[i])
		rings.append(ring)
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	surface.set_smooth_group(-1)
	for i in range(1, rings.size()):
		for side in SIDES:
			var next := (side + 1) % SIDES
			_add_triangle(surface, rings[i - 1][side], rings[i][side], rings[i - 1][next])
			if radii[i] > 0.0:
				_add_triangle(surface, rings[i - 1][next], rings[i][side], rings[i][next])
	surface.generate_normals()
	_mesh(parent, surface.commit(), Vector3.ZERO, material)


static func _tri(parent: Node3D, a: Vector3, b: Vector3, c: Vector3, material: Material) -> void:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_triangle(surface, a, b, c)
	surface.generate_normals()
	_mesh(parent, surface.commit(), Vector3.ZERO, material)


static func _add_triangle(surface: SurfaceTool, a: Vector3, b: Vector3, c: Vector3) -> void:
	surface.add_vertex(a)
	surface.add_vertex(b)
	surface.add_vertex(c)
