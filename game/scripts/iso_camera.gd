extends Camera3D
## Fixed-angle isometric camera (orthographic, 45 degree yaw) that follows a target.

const NORMAL_SIZE := 24.0
const SPY_HERO_SIZE := 16.0  # 1.5x closer: heroes see less of the level; the imposter keeps normal coverage.

@export var distance := 40.0
@export var follow_speed := 6.0

var target: Node3D


func _ready() -> void:
	projection = PROJECTION_ORTHOGONAL
	size = NORMAL_SIZE
	rotation_degrees = Vector3(-35.264, 45.0, 0.0)
	near = 0.1
	far = 200.0
	_snap(Vector3.ZERO)


func _process(delta: float) -> void:
	if target and is_instance_valid(target) and target.is_inside_tree():
		var goal := target.global_position + global_basis.z * distance
		global_position = global_position.lerp(goal, clampf(follow_speed * delta, 0.0, 1.0))


func apply_view(mode: String, role: String, in_level: bool) -> void:
	size = SPY_HERO_SIZE if mode == "spy" and role != "spy" and in_level else NORMAL_SIZE


func _snap(point: Vector3) -> void:
	global_position = point + global_basis.z * distance
