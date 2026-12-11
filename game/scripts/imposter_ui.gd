extends CanvasLayer
## Local effect feedback shared by the dungeon map and Imposter skill bar.

const STYLE := preload("res://scripts/menu_style.gd")

var system: Node
var _alert: Label
var _notice_left := 0.0


func _ready() -> void:
	layer = 21
	_alert = STYLE.label(self, "", STYLE.sans(true), 18, Color("ee737b"))
	_alert.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_alert.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_alert.offset_top = 101
	_alert.add_theme_color_override("font_outline_color", Color("26080d"))
	_alert.add_theme_constant_override("outline_size", 6)
	_alert.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_alert.mouse_filter = Control.MOUSE_FILTER_IGNORE
	clear()


func clear() -> void:
	_notice_left = 0.0
	_alert.hide()


func notice(message: String) -> void:
	_notice_left = 3.0
	_alert.text = message
	_alert.show()


func _process(delta: float) -> void:
	var main: Node = system.main
	if main.state != main.State.LEVEL or main.lobby_mode != "spy":
		clear()
		return
	_alert.offset_top = 55 if main.rooms.minimap.big else 101
	if _notice_left > 0.0:
		_notice_left -= delta
		return
	var blackout: bool = system.lights_out() and main.my_role != "spy"
	_alert.visible = blackout
	if blackout:
		_alert.text = "Lights Out  ·  %ds" % ceili(system.blackout_time)
