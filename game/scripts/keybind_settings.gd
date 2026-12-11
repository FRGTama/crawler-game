extends Control
## Changes are staged until Apply succeeds.

signal closed

const STYLE := preload("res://scripts/menu_style.gd")

var _draft := {}
var _buttons := {}
var _listening := ""
var _message: Label
var _panel: PanelContainer


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	z_index = 100
	var shade := ColorRect.new()
	shade.color = Color(0, 0, 0, 0.78)
	add_child(shade)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_panel = PanelContainer.new()
	_panel.add_theme_stylebox_override("panel", STYLE.box(Color("221a14"), STYLE.GOLD, 1, 8, 20))
	add_child(_panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	_panel.add_child(box)
	STYLE.label(box, "Keybinds", STYLE.cinzel(), 28, STYLE.GOLD_LIGHT)
	STYLE.label(box, "Click a binding, then press a key or mouse button. Esc cancels. Backspace clears.", STYLE.sans(), 16)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	var rows := VBoxContainer.new()
	rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rows.add_theme_constant_override("separation", 5)
	scroll.add_child(rows)
	for action: String in Inputs.LABELS:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		rows.add_child(row)
		var label := STYLE.label(row, Inputs.LABELS[action], STYLE.sans(), 18)
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var button := STYLE.button(row, "", false, 15, 33)
		button.custom_minimum_size.x = 180
		button.focus_mode = Control.FOCUS_NONE
		button.pressed.connect(_listen.bind(action))
		_buttons[action] = button
	_message = STYLE.label(box, "", STYLE.sans(), 16, STYLE.GOLD_LIGHT)
	_message.custom_minimum_size.y = 22
	_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 10)
	box.add_child(footer)
	var reset := STYLE.button(footer, "Restore Defaults", false, 16, 40)
	reset.pressed.connect(func() -> void:
		_stop_listening()
		_draft = Inputs.defaults()
		_message.text = "Defaults restored. Click Apply to save."
		_refresh())
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(spacer)
	var cancel := STYLE.button(footer, "Cancel", false, 16, 40)
	cancel.pressed.connect(close)
	var apply := STYLE.button(footer, "Apply", true, 16, 40)
	apply.pressed.connect(_apply)
	get_viewport().size_changed.connect(_fit)
	hide()


func open() -> void:
	_draft = Inputs.bindings.duplicate(true)
	_message.text = ""
	_stop_listening()
	_refresh()
	_fit()
	show()


func close() -> void:
	_stop_listening()
	hide()
	closed.emit()


func _fit() -> void:
	var viewport_size := get_viewport_rect().size
	_panel.position = Vector2(0, 0)
	_panel.size = Vector2(minf(760, viewport_size.x - 32), minf(760, viewport_size.y - 32))
	_panel.position = (viewport_size - _panel.size) / 2.0


func _listen(action: String) -> void:
	_listening = action
	_message.text = "Press a binding for %s. Esc cancels. Backspace clears." % Inputs.LABELS[action]
	_refresh()


func _stop_listening() -> void:
	_listening = ""


func _refresh() -> void:
	for action: String in _buttons:
		_buttons[action].text = "Press a key…" if action == _listening else Inputs.binding_text(_draft[action])


func _assign(code: int) -> void:
	if code != 0:
		for action: String in _draft:
			if action != _listening and _draft[action] == code:
				_message.text = "%s is already assigned to %s. Choose another binding." % [Inputs.binding_text(code), Inputs.LABELS[action]]
				return
	_draft[_listening] = code
	_stop_listening()
	_message.text = "Click Apply to save your keybinds."
	_refresh()


func _apply() -> void:
	var error := Inputs.save_bindings(_draft)
	if error != OK:
		_message.text = "Could not save keybinds (%s). Try Apply again." % error_string(error)
		return
	close()


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var key: int = event.physical_keycode if event.physical_keycode != 0 else event.keycode
		if key == KEY_ESCAPE:
			if _listening.is_empty():
				close()
			else:
				_stop_listening()
				_message.text = ""
				_refresh()
		elif not _listening.is_empty():
			_assign(0 if key == KEY_BACKSPACE else key)
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed and not _listening.is_empty():
		_assign(-event.button_index)
		get_viewport().set_input_as_handled()
