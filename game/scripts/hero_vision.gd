extends CanvasLayer
## Local hero sight in Spy levels. Dungeon geometry casts shadows from the hero's position.
## HUD and menus stay above the shadow layer.

const EDGE_WIDTH := 0.15
const SHADOW_OPACITY := 0.68  # Keep floor, walls and doorways readable beyond direct sight.
const BLACKOUT_RADIUS := 2.5
const BLACKOUT_EDGE_WIDTH := 0.35
const EYE_HEIGHT := 1.2
const TRACE_LENGTH := 512.0   # Crosses the entire dungeon. Rays with no hit cast no shadow.
const RAY_COUNT := 512
const DEMON_WARNING_RADIUS := 6.0
const DEMON_VIGNETTE := """shader_type canvas_item;
render_mode unshaded;
uniform float strength = 0.0;
void fragment() {
	vec2 from_center = UV * 2.0 - 1.0;
	float edge = smoothstep(0.43, 1.1, length(from_center));
	COLOR = vec4(vec3(0.75, 0.012, 0.035), edge * strength * 0.67);
}
"""
const FOG_SHADER := """shader_type canvas_item;
render_mode unshaded;
uniform sampler2D horizon : filter_nearest, repeat_enable;
uniform vec2 viewport_size = vec2(1600.0, 900.0);
uniform vec2 origin = vec2(800.0, 450.0);
uniform vec2 world_x = vec2(1.0, 0.0);
uniform vec2 world_z = vec2(0.0, 1.0);
uniform float edge_width;
uniform float shadow_opacity = 0.68;
uniform float sight_radius = 0.0;
uniform bool blackout = false;
uniform float blackout_edge_width;
uniform bool screen_clip = false;
uniform vec2 screen_origin;
uniform vec2 screen_world_x;
uniform vec2 screen_world_z;
uniform vec2 screen_size;
void fragment() {
	vec2 q = UV * viewport_size - origin;
	float determinant = world_x.x * world_z.y - world_x.y * world_z.x;
	vec2 ground = vec2(q.x * world_z.y - q.y * world_z.x,
		world_x.x * q.y - world_x.y * q.x) / determinant;
	float angle = atan(ground.y, ground.x) / 6.28318530718;
	float half_sample = 0.5 / float(textureSize(horizon, 0).x);
	float obstacle = texture(horizon, vec2(angle + half_sample, 0.5)).r;
	float ground_distance = length(ground);
	float fog = 0.0;
	if (obstacle >= 0.0) {
		fog = smoothstep(obstacle, obstacle + edge_width, ground_distance);
	}
	if (blackout) {
		float darkness = smoothstep(sight_radius - blackout_edge_width, sight_radius, ground_distance);
		COLOR = vec4(vec3(0.0), max(fog * shadow_opacity, darkness));
	} else {
		float range_fog = sight_radius > 0.0 ? smoothstep(sight_radius - 0.2, sight_radius + 0.55, ground_distance) : 0.0;
		COLOR = vec4(vec3(0.018, 0.021, 0.028), max(fog * shadow_opacity, range_fog * 0.95));
	}
	if (screen_clip) {
		vec2 screen = screen_origin + screen_world_x * ground.x + screen_world_z * ground.y;
		if (any(lessThan(screen, vec2(0.0))) || any(greaterThanEqual(screen, screen_size))) {
			COLOR.a = max(COLOR.a, 0.95);
		}
	}
}
"""

var main: Node
var active := false
var mask: ColorRect
var material: ShaderMaterial
var _image: Image
var _texture: ImageTexture
var _ray_offsets := PackedVector3Array()
var _tracked := {}  # node -> its visibility before this local mask
var _radius := 0.0
var _vignette: ColorRect
var _vignette_material: ShaderMaterial
var _demon_warning := 0.0


func _ready() -> void:
	layer = 0  # Above the 3D world, below Main's HUD (layer 1) and Debug (layer 40).
	_image = Image.create(RAY_COUNT, 1, false, Image.FORMAT_RF)
	_image.fill(Color(-1.0, 0.0, 0.0))
	for i in RAY_COUNT:
		var angle := TAU * i / RAY_COUNT
		_ray_offsets.append(Vector3(cos(angle), 0, sin(angle)) * TRACE_LENGTH)
	_texture = ImageTexture.create_from_image(_image)
	var shader := Shader.new()
	shader.code = FOG_SHADER
	material = ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("horizon", _texture)
	material.set_shader_parameter("edge_width", EDGE_WIDTH)
	material.set_shader_parameter("shadow_opacity", SHADOW_OPACITY)
	material.set_shader_parameter("blackout_edge_width", BLACKOUT_EDGE_WIDTH)
	mask = ColorRect.new()
	mask.material = material
	mask.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(mask)
	mask.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mask.visible = false
	var vignette_shader := Shader.new()
	vignette_shader.code = DEMON_VIGNETTE
	_vignette_material = ShaderMaterial.new()
	_vignette_material.shader = vignette_shader
	_vignette = ColorRect.new()
	_vignette.material = _vignette_material
	_vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_vignette)
	_vignette.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_vignette.hide()


func _me() -> Node3D:
	return main.players.get_node_or_null(str(multiplayer.get_unique_id())) if main.players else null


func refresh() -> void:
	var enabled: bool = main.state == main.State.LEVEL and main.lobby_mode == "spy" and main.my_role != "spy"
	var me := _me()
	enabled = enabled and me != null
	if active and not enabled:
		_restore()
	active = enabled
	mask.visible = active


func reset() -> void:
	_restore()
	active = false
	mask.visible = false
	_demon_warning = 0.0
	_vignette.hide()
	_image.fill(Color(-1.0, 0.0, 0.0))
	_texture.update(_image)


func _restore() -> void:
	for node in _tracked:
		if is_instance_valid(node):
			node.visible = _tracked[node]
	_tracked.clear()


func _process(delta: float) -> void:
	refresh()
	var me := _me() if active else null
	var warning := 0.0
	if me and not me.is_dead() and main.my_role == "hero" and main.imposter.demon_peer > 0:
		var demon := main.players.get_node_or_null(str(main.imposter.demon_peer)) as Node3D
		if demon and not demon.is_dead():
			var distance := me.global_position.distance_to(demon.global_position)
			warning = 1.0 - smoothstep(1.25, DEMON_WARNING_RADIUS, distance)
	_demon_warning = move_toward(_demon_warning, warning, delta * (5.0 if warning > _demon_warning else 3.0))
	_vignette.visible = active and _demon_warning > 0.0
	if _vignette.visible:
		_vignette_material.set_shader_parameter("strength", _demon_warning)
	if not active:
		return
	var camera: Camera3D = main.cam
	var centre := me.global_position
	var origin := camera.unproject_position(centre)
	material.set_shader_parameter("viewport_size", get_viewport().get_visible_rect().size)
	material.set_shader_parameter("origin", origin)
	material.set_shader_parameter("world_x", camera.unproject_position(centre + Vector3.RIGHT) - origin)
	material.set_shader_parameter("world_z", camera.unproject_position(centre + Vector3.BACK) - origin)
	var blackout: bool = main.imposter.lights_out()
	material.set_shader_parameter("sight_radius", BLACKOUT_RADIUS if blackout else _radius)
	material.set_shader_parameter("blackout", blackout)


func _sight_radius() -> float:
	if main.imposter.lights_out():
		return BLACKOUT_RADIUS
	var curses: int = Progress.relic_counts().get("blood_veil", 0)
	return maxf(2.5, 8.0 - curses * 1.5) if curses > 0 else 0.0


func can_see_on_screen(point: Vector3) -> bool:
	var camera: Camera3D = main.cam
	if camera.is_position_behind(point):
		return false
	return get_viewport().get_visible_rect().has_point(camera.unproject_position(point)) and can_see(point)


func can_see(point: Vector3) -> bool:
	if not active:
		return true
	var me := _me()
	if me == null:
		return false
	var start := me.global_position + Vector3.UP * EYE_HEIGHT
	var end := Vector3(point.x, start.y, point.z)
	if _radius > 0.0 and start.distance_squared_to(end) > _radius * _radius:
		return false
	if start.is_equal_approx(end):
		return true
	var ray := PhysicsRayQueryParameters3D.create(start, end, main.arena.VISION_BLOCKER_LAYER)
	return main.get_world_3d().direct_space_state.intersect_ray(ray).is_empty()


func _physics_process(_delta: float) -> void:
	if not active:
		return
	var me := _me()
	if me == null:
		return
	_radius = _sight_radius()
	var start := me.global_position + Vector3.UP * EYE_HEIGHT
	var space: PhysicsDirectSpaceState3D = main.get_world_3d().direct_space_state
	var ray := PhysicsRayQueryParameters3D.create(start, start, main.arena.VISION_BLOCKER_LAYER)
	for i in RAY_COUNT:
		ray.to = start + _ray_offsets[i]
		var hit := space.intersect_ray(ray)
		var obstacle := -1.0 if hit.is_empty() else start.distance_to(hit.position)
		_image.set_pixel(i, 0, Color(obstacle, 0, 0))
	_texture.update(_image)
	# Hide entire actors and chests, including their floating labels, so tall models cannot peek through
	# the near side of the projected fog. Visibility stays local; simulation and networking continue.
	var nodes: Array = main.players.get_children() + main.enemies.get_children()
	for chest in main.loot._chests.values():
		nodes.append(chest.node)
	for old in _tracked.keys():
		if not is_instance_valid(old):
			_tracked.erase(old)
	for node in nodes:
		if not is_instance_valid(node):
			continue
		if not _tracked.has(node):
			_tracked[node] = node.visible
		node.visible = _tracked[node] and (node == me or can_see(node.global_position))
