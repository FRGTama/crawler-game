extends SubViewportContainer
## Main menu 3D preview of the selected character (own world, slowly turning, idle animation).

const PLAYER_SCRIPT := preload("res://scripts/player.gd")

var _viewport: SubViewport
var _pivot: Node3D
var _index := -1


func _ready() -> void:
	stretch = true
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


func show_character(index: int) -> void:
	if index == _index:
		return
	_index = index
	for c in _pivot.get_children():
		_pivot.remove_child(c)
		c.queue_free()
	var model: Node3D = PLAYER_SCRIPT.make_model(index)
	_pivot.add_child(model)
	var anim: AnimationPlayer = model.find_child("AnimationPlayer", true, false)
	if anim and anim.has_animation(&"Idle"):
		anim.get_animation(&"Idle").loop_mode = Animation.LOOP_LINEAR
		anim.play(&"Idle")


func _process(delta: float) -> void:
	if is_visible_in_tree():
		_pivot.rotate_y(delta * 0.6)
