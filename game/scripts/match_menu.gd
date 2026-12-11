extends CanvasLayer
## Local match menu. The multiplayer session keeps running while it is open.

const STYLE := preload("res://scripts/menu_style.gd")
const KEYBINDS := preload("res://scripts/keybind_settings.gd")
const BLOCKER := "match_menu"

var main: Node
var _root: Control
var _panel: PanelContainer
var _keybinds: Control
var _resume: Button
var _configure: Button
var _abandon: Button
var _music: HSlider
var _volume: HSlider


func _ready() -> void:
	layer = 60
	_root = Control.new()
	add_child(_root)
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	var shade := ColorRect.new()
	shade.color = Color(0, 0, 0, 0.65)
	_root.add_child(shade)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_panel = PanelContainer.new()
	_panel.add_theme_stylebox_override("panel", STYLE.box(Color("221a14"), STYLE.PANEL_BORDER, 1, 8, 24))
	_root.add_child(_panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	_panel.add_child(box)
	STYLE.label(box, "Match Menu", STYLE.cinzel(), 28, STYLE.GOLD_LIGHT)
	_resume = STYLE.button(box, "Resume", true, 19, 44)
	_resume.pressed.connect(close)
	_configure = STYLE.button(box, "Keybinds", false, 18, 42)
	_configure.pressed.connect(func() -> void:
		_panel.hide()
		_keybinds.open())
	_music = _slider(box, "Music")
	_volume = _slider(box, "Volume")
	_abandon = STYLE.button(box, "Abandon Match", false, 18, 42)
	_abandon.pressed.connect(func() -> void:
		close()
		main._leave.call_deferred())
	_keybinds = KEYBINDS.new()
	add_child(_keybinds)
	_keybinds.closed.connect(func() -> void:
		if is_open():
			_panel.show())
	get_viewport().size_changed.connect(_layout)
	_root.hide()
	_layout()


func _slider(parent: Node, title: String) -> HSlider:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	parent.add_child(row)
	var label := STYLE.label(row, title, STYLE.sans(), 18)
	label.custom_minimum_size.x = 65
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var slider := HSlider.new()
	slider.min_value = 0
	slider.max_value = 100
	slider.step = 1
	slider.value = 100
	slider.custom_minimum_size = Vector2(140, 30)
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(slider)
	var percentage := STYLE.label(row, "100%", STYLE.sans(), 16, STYLE.MUTED)
	percentage.custom_minimum_size.x = 42
	percentage.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	percentage.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.value_changed.connect(func(value: float) -> void: percentage.text = "%d%%" % roundi(value))
	return slider


func _layout() -> void:
	_panel.size = Vector2(410, _panel.get_combined_minimum_size().y)
	_panel.position = (get_viewport().get_visible_rect().size - _panel.size) / 2.0


func is_open() -> bool:
	return _root.visible


func open() -> void:
	main.ui_blockers[BLOCKER] = true
	main.ui_open = true
	_panel.show()
	_root.show()
	_layout()


func close() -> void:
	_root.hide()
	_keybinds.close()
	main.ui_blockers.erase(BLOCKER)
	main.ui_open = main.state == main.State.MAP or not main.ui_blockers.is_empty()


func _input(event: InputEvent) -> void:
	if not is_open() or _keybinds.visible:
		return
	if event.is_action_pressed("ui_cancel") and not event.is_echo():
		close()
	if event is InputEventKey:
		get_viewport().set_input_as_handled()
