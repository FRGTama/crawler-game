extends Control
const STYLE := preload("res://scripts/menu_style.gd")

var _icon := ""
var _ink := Color.WHITE
var _badge := ""
var _running := false


func update_icon(icon: String, ink: Color, badge: String, running: bool) -> void:
	if icon == _icon and ink == _ink and badge == _badge and running == _running:
		return
	_icon = icon
	_ink = ink
	_badge = badge
	_running = running
	queue_redraw()


func _draw() -> void:
	var frame := Rect2(Vector2(0.5, 0.5), size - Vector2.ONE)
	var border := _ink if _running else _ink.darkened(0.45)
	draw_rect(frame, Color("2a2027").lerp(_ink, 0.11))
	draw_rect(frame, border, false, 1.0)
	draw_line(Vector2(5, 3), Vector2(size.x - 5, 3), border, 1.0)
	draw_set_transform(size * 0.5 - Vector2(20, 20))
	_draw_icon()
	draw_set_transform(Vector2.ZERO)
	if _badge != "":
		draw_rect(frame.grow(-1), Color(0.04, 0.02, 0.04, 0.67))
		var font := STYLE.sans(true)
		var width := font.get_string_size(_badge, HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x
		draw_string(font, Vector2((size.x - width) * 0.5, size.y * 0.5 + 5), _badge,
			HORIZONTAL_ALIGNMENT_LEFT, -1, 15, STYLE.TEXT)


func _draw_icon() -> void:
	match _icon:
		"sword", "dagger":
			var tip := Vector2(31, 8) if _icon == "sword" else Vector2(27, 12)
			draw_colored_polygon(PackedVector2Array([Vector2(15, 22), tip, tip + Vector2(-2, 8), Vector2(19, 26)]), _ink)
			_trace([Vector2(12, 20), Vector2(21, 29)])
			_trace([Vector2(16, 25), Vector2(10, 31)], 3.0)
		"axe":
			_trace([Vector2(11, 32), Vector2(25, 10)], 3.0)
			draw_colored_polygon(PackedVector2Array([Vector2(22, 10), Vector2(29, 9), Vector2(33, 12),
				Vector2(31, 21), Vector2(25, 20), Vector2(21, 17)]), _ink)
		"missile", "charge":
			var radius := 5.0 if _icon == "missile" else 8.0
			draw_circle(Vector2(22, 18), radius, _ink, true, -1, true)
			draw_circle(Vector2(22, 18), radius + 2, _ink, false, 1.0, true)
			_trace([Vector2(11, 30), Vector2(17, 24)])
			_trace([Vector2(17, 32), Vector2(22, 26)], 1.3)
		"crossbow", "volley":
			var count := 3 if _icon == "volley" else 1
			for i in count:
				var x := (i - (count - 1) * 0.5) * 7.0
				_arrow(Vector2(20 + x, 28 + absf(x) * 0.25), Vector2.UP.rotated(x * 0.018), 15)
			if _icon == "crossbow":
				_trace([Vector2(8, 17), Vector2(12, 24), Vector2(20, 27), Vector2(28, 24), Vector2(32, 17)])
		"shield":
			var rim := PackedVector2Array([Vector2(10, 10), Vector2(30, 10), Vector2(28, 24), Vector2(20, 32),
				Vector2(12, 24), Vector2(10, 10)])
			draw_colored_polygon(rim.slice(0, 5), Color(_ink, 0.38))
			draw_polyline(rim, _ink, 2.0, true)
			_trace([Vector2(20, 13), Vector2(20, 27)], 1.4)
		"whirl":
			draw_arc(Vector2(20, 20), 11, 0.1, TAU - 0.5, 20, _ink, 2, true)
			draw_arc(Vector2(20, 20), 6, 0.8, TAU, 18, _ink, 1.6, true)
			draw_circle(Vector2(20, 20), 2.2, _ink, true, -1, true)
		"tail":
			_trace([Vector2(8, 29), Vector2(11, 34), Vector2(20, 34), Vector2(28, 28), Vector2(30, 20),
				Vector2(24, 15), Vector2(19, 16), Vector2(17, 21)], 2.6)
			draw_colored_polygon(PackedVector2Array([Vector2(12, 19), Vector2(17, 27), Vector2(22, 21)]), _ink)
		"dash":
			_arrow(Vector2(8, 20), Vector2.RIGHT, 23)
			_arrow(Vector2(11, 27), Vector2.RIGHT, 13)
		"warp":
			draw_arc(Vector2(20, 20), 12, 0.55, 5.6, 24, _ink, 2, true)
			draw_arc(Vector2(20, 20), 7, 2.3, 7.0, 18, _ink, 1.7, true)
			_arrow(Vector2(15, 23), Vector2(1, -0.6).normalized(), 13)
		"curse":
			_trace([Vector2(20, 6), Vector2(33, 20), Vector2(20, 34), Vector2(7, 20), Vector2(20, 6)])
			_trace([Vector2(13, 19), Vector2(20, 24), Vector2(27, 19)])
			draw_circle(Vector2(20, 17), 3, _ink)
		"lockout":
			draw_rect(Rect2(9, 18, 22, 15), _ink, false, 2.4)
			draw_arc(Vector2(20, 18), 7, PI, TAU, 14, _ink, 2.4, true)
			_trace([Vector2(20, 24), Vector2(20, 29)], 2.3)
		"lights_out":
			draw_colored_polygon(PackedVector2Array([Vector2(18, 10), Vector2(24, 15), Vector2(21, 22), Vector2(15, 20)]), _ink)
			_trace([Vector2(14, 25), Vector2(26, 25), Vector2(26, 32), Vector2(14, 32), Vector2(14, 25)])
			_trace([Vector2(8, 30), Vector2(32, 8)], 2.6)
		"berserk":
			_trace([Vector2(11, 25), Vector2(10, 14), Vector2(6, 7), Vector2(15, 12), Vector2(20, 16),
				Vector2(25, 12), Vector2(34, 7), Vector2(30, 14), Vector2(29, 25), Vector2(20, 33), Vector2(11, 25)], 2.4)
			_trace([Vector2(13, 21), Vector2(17, 23)])
			_trace([Vector2(23, 23), Vector2(27, 21)])
		"claws":
			for i in 3:
				var start := Vector2(10 + 6 * i, 30)
				_trace([start, start + Vector2(2, -10), start + Vector2(9, -20)], 2.6)


func _trace(points: Array, width := 2.0) -> void:
	draw_polyline(PackedVector2Array(points), _ink, width, true)


func _arrow(at: Vector2, direction: Vector2, length: float) -> void:
	var tip := at + direction * length
	var side := direction.orthogonal() * 4.0
	var neck := tip - direction * 5.0
	_trace([at, tip])
	_trace([neck - side, tip, neck + side])
