extends Node3D
## The tavern's stationary target. It reports damage without taking damage or awarding loot.

var last_damage := 0
var _frame: Node3D
var _number: Label3D
var _hit_animation: Tween


func _ready() -> void:
	_frame = Node3D.new()
	add_child(_frame)
	var wood := Color("63422b")
	var straw := Color("d3aa5c")
	var leather := Color("975539")
	_block(Vector3(1.25, 0.1, 0.55), Vector3(0, 0.05, 0), wood)
	_block(Vector3(0.15, 0.1, 1.1), Vector3(0, 0.06, 0), wood)
	_block(Vector3(0.18, 2.0, 0.18), Vector3(0, 1, 0), wood)
	_block(Vector3(0.22, 0.2, 1.55), Vector3(0, 1.65, 0), wood)
	_block(Vector3(0.44, 0.64, 0.65), Vector3(0, 1.49, 0), leather)
	_block(Vector3(0.38, 0.34, 0.34), Vector3(0, 2.07, 0), straw).rotation_degrees.x = 12
	for side in [-1.0, 1.0]:
		_block(Vector3(0.3, 0.27, 0.26), Vector3(0, 1.64, side * 0.69), straw)
	_target_ring(0.34, -0.26, Color("e6c48b"))
	_target_ring(0.23, -0.29, Color("833337"))
	_target_ring(0.12, -0.32, Color("e6c48b"))
	var body := StaticBody3D.new()
	body.collision_layer = 4
	body.collision_mask = 0
	var collider := CollisionShape3D.new()
	var shape := CylinderShape3D.new()
	shape.radius = 0.43
	shape.height = 2.0
	collider.shape = shape
	collider.position.y = 1.0
	body.add_child(collider)
	add_child(body)
	_label("Training Dummy", Vector3(0, 2.57, 0), Color("efd6a7"), 43)
	_number = _label("", Vector3(0, 2.95, 0), Color("ffd479"), 56)
	_number.hide()


func show_hit(damage: int) -> void:
	last_damage = damage
	if _hit_animation and _hit_animation.is_valid():
		_hit_animation.kill()
	_number.text = "%d" % damage
	_number.position.y = 2.95
	_number.modulate.a = 1.0
	_number.show()
	_frame.rotation_degrees.z = -12
	_hit_animation = create_tween().set_parallel()
	_hit_animation.tween_property(_frame, "rotation_degrees:z", 0.0, 0.42).set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)
	_hit_animation.tween_property(_number, "position:y", 3.7, 0.72)
	_hit_animation.tween_property(_number, "modulate:a", 0.0, 0.32).set_delay(0.4)
	_hit_animation.chain().tween_callback(_number.hide)


func _target_ring(radius: float, x: float, color: Color) -> void:
	var disk := CylinderMesh.new()
	disk.top_radius = radius
	disk.bottom_radius = radius
	disk.height = 0.035
	disk.radial_segments = 10
	_mesh(disk, Vector3(x, 1.49, 0), color).rotation_degrees.z = 90
	_mesh(disk, Vector3(-x, 1.49, 0), color).rotation_degrees.z = 90


func _block(size: Vector3, at: Vector3, color: Color) -> MeshInstance3D:
	var block := BoxMesh.new()
	block.size = size
	return _mesh(block, at, color)


func _mesh(mesh: PrimitiveMesh, at: Vector3, color: Color) -> MeshInstance3D:
	var model := MeshInstance3D.new()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mesh.material = mat
	model.mesh = mesh
	model.position = at
	_frame.add_child(model)
	return model


func _label(value: String, at: Vector3, color: Color, font_size: int) -> Label3D:
	var label := Label3D.new()
	label.text = value
	label.position = at
	label.modulate = color
	label.font_size = font_size
	label.pixel_size = 0.01
	label.outline_size = 12
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	add_child(label)
	return label
