extends Node3D
## Floating enemy health bar. Hidden until damaged; fades out SHOW_TIME seconds after the last hit.
## Always faces the (fixed-angle) camera and draws on top of walls.

const WIDTH := 1.3
const HEIGHT := 0.16
const SHOW_TIME := 2.0
const FADE_TIME := 0.35

var _fill: MeshInstance3D
var _bg_mat: StandardMaterial3D
var _fill_mat: StandardMaterial3D
var _t := 0.0


func _ready() -> void:
	_bg_mat = _material(Color(0.08, 0.06, 0.05, 0.85), 2)
	_fill_mat = _material(Color(0.88, 0.2, 0.17, 1.0), 3)
	var bg := MeshInstance3D.new()
	var bg_quad := QuadMesh.new()
	bg_quad.size = Vector2(WIDTH + 0.08, HEIGHT + 0.08)
	bg.mesh = bg_quad
	bg.material_override = _bg_mat
	add_child(bg)
	_fill = MeshInstance3D.new()
	var fill_quad := QuadMesh.new()
	fill_quad.size = Vector2(WIDTH, HEIGHT)
	_fill.mesh = fill_quad
	_fill.material_override = _fill_mat
	_fill.position.z = 0.01
	add_child(_fill)
	visible = false


## Shows the bar at `fraction` (0..1) and restarts the fade timer.
func show_value(fraction: float) -> void:
	var f := clampf(fraction, 0.0, 1.0)
	_fill.scale.x = maxf(f, 0.001)
	_fill.position.x = -WIDTH * (1.0 - f) / 2.0
	_t = SHOW_TIME + FADE_TIME
	visible = true


func _process(delta: float) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam:
		global_basis = cam.global_basis
	if not visible:
		return
	_t -= delta
	var a := clampf(_t / FADE_TIME, 0.0, 1.0)
	_bg_mat.albedo_color.a = 0.85 * a
	_fill_mat.albedo_color.a = a
	if _t <= 0.0:
		visible = false


func _material(color: Color, priority: int) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.no_depth_test = true
	m.albedo_color = color
	m.render_priority = priority
	return m
