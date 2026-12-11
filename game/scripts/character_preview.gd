extends SubViewportContainer
## Isolated 3D preview of a hero or Demon Berserk form.

const PLAYER_SCRIPT := preload("res://scripts/player.gd")
const DEMON_MODEL := preload("res://scripts/demon_model.gd")

var follow_cursor := false
var _viewport: SubViewport
var _pivot: Node3D
var _index := -1
var _demon := false


func _ready() -> void:
	stretch = true
	if custom_minimum_size == Vector2.ZERO:
		custom_minimum_size = Vector2(360, 360)
	_viewport = SubViewport.new()
	_viewport.own_world_3d = true
	_viewport.transparent_bg = true
	_viewport.msaa_3d = Viewport.MSAA_4X
	add_child(_viewport)
	var cam := Camera3D.new()
	cam.position = Vector3(0, 1.9, 6.0)
	cam.rotation_degrees = Vector3(-4, 0, 0)
	cam.fov = 40
	_viewport.add_child(cam)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-40, 30, 0)
	sun.light_energy = 1.3
	_viewport.add_child(sun)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.8, 0.72, 0.62)
	env.environment.ambient_light_energy = 0.7
	_viewport.add_child(env)
	_pivot = Node3D.new()
	_viewport.add_child(_pivot)


func show_character(index: int, demon := false) -> void:
	if index == _index and demon == _demon:
		return
	_index = index
	_demon = demon
	for c in _pivot.get_children():
		_pivot.remove_child(c)
		c.queue_free()
	var model: Node3D = PLAYER_SCRIPT.make_model(PLAYER_SCRIPT.Cls.BARBARIAN if demon else index)
	_pivot.add_child(model)
	if demon:
		DEMON_MODEL.apply_to(model)
	var anim: AnimationPlayer = model.find_child("AnimationPlayer", true, false)
	var idle := &"Unarmed_Idle" if demon else &"Idle"
	if anim and anim.has_animation(idle):
		anim.get_animation(idle).loop_mode = Animation.LOOP_LINEAR
		anim.play(idle)


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	if follow_cursor:
		var half := size * 0.5
		var mouse := get_local_mouse_position() - half
		var target_yaw := deg_to_rad(60.0) * clampf(mouse.x / maxf(half.x, 1.0), -1.0, 1.0)
		var target_pitch := deg_to_rad(8.0) * clampf(mouse.y / maxf(half.y, 1.0), -1.0, 1.0)
		var weight := 1.0 - exp(-10.0 * delta)
		_pivot.rotation.y = lerp_angle(_pivot.rotation.y, target_yaw, weight)
		_pivot.rotation.x = lerp_angle(_pivot.rotation.x, target_pitch, weight)
	else:
		_pivot.rotate_y(delta * 0.6)
