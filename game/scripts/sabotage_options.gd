extends PanelContainer
## An anchored choice panel shared by dungeon traps and active skill duration upgrades.

signal chosen(action: String, extra: int)
signal dismissed

const STYLE := preload("res://scripts/menu_style.gd")
const GLYPH := preload("res://scripts/ability_glyph.gd")
const RED := Color("f1777d")

var system: Node
var top_inset := 8.0
var _title: Label
var _row: HBoxContainer
var _extra: SpinBox
var _buttons := {}
var _anchor := Vector2.ZERO
var _above := false


func _ready() -> void:
	add_theme_stylebox_override("panel", STYLE.box(Color("210e16"), Color("853542"), 1, 6, 12))
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 7)
	add_child(body)
	var heading := HBoxContainer.new()
	body.add_child(heading)
	_title = STYLE.label(heading, "", STYLE.sans(true), 17, RED)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var close := Button.new()
	close.text = "×"
	close.tooltip_text = "Close options"
	close.focus_mode = Control.FOCUS_NONE
	heading.add_child(close)
	close.pressed.connect(func() -> void: dismissed.emit())
	var amount := HBoxContainer.new()
	body.add_child(amount)
	STYLE.label(amount, "Extra Evil Points", STYLE.sans(), 15)
	_extra = SpinBox.new()
	_extra.custom_minimum_size.x = 76
	amount.add_child(_extra)
	_row = HBoxContainer.new()
	_row.add_theme_constant_override("separation", 5)
	body.add_child(_row)
	hide()


func open_at(title: String, actions: Array, anchor: Vector2, above := false) -> void:
	_anchor = anchor
	_above = above
	_title.text = title
	for child in _row.get_children():
		_row.remove_child(child)
		child.queue_free()
	_buttons.clear()
	for action: String in actions:
		var button := Button.new()
		button.custom_minimum_size = Vector2(106, 88)
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.focus_mode = Control.FOCUS_NONE
		_row.add_child(button)
		var content := VBoxContainer.new()
		content.alignment = BoxContainer.ALIGNMENT_CENTER
		content.mouse_filter = Control.MOUSE_FILTER_IGNORE
		button.add_child(content)
		content.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		var glyph: Control = GLYPH.new()
		glyph.custom_minimum_size = Vector2(37, 37)
		glyph.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		glyph.mouse_filter = Control.MOUSE_FILTER_IGNORE
		content.add_child(glyph)
		glyph.update_icon(system.action_icon(action), RED, "", false)
		_label(content, system.action_label(action), 14)
		var price := _label(content, "", 13)
		_buttons[action] = {"button": button, "price": price}
		button.pressed.connect(func() -> void: chosen.emit(action, int(_extra.value)))
	_extra.set_value_no_signal(0)
	show()
	refresh()
	_place()


func _label(parent: Node, value: String, font_size: int) -> Label:
	var label := STYLE.label(parent, value, STYLE.sans(true), font_size)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label


func _process(_delta: float) -> void:
	if visible:
		refresh()
		_place()


func _place() -> void:
	size = get_combined_minimum_size()
	var limit := get_viewport_rect().size
	var corner := _anchor - Vector2(size.x * 0.5, size.y + 8.0) if _above else _anchor + Vector2(10, 10)
	var minimum := Vector2(8.0, top_inset)
	position = corner.clamp(minimum, (limit - size - Vector2(8, 8)).max(minimum))


func refresh() -> void:
	var cheapest := 9999
	for action in _buttons:
		cheapest = mini(cheapest, system.action_cost(action))
	_extra.max_value = maxi(0, system.points - cheapest)
	var extra := int(_extra.value)
	for action: String in _buttons:
		var option: Dictionary = _buttons[action]
		var cost: int = system.action_cost(action) + extra
		option.price.text = "%d EP" % cost
		option.button.disabled = cost > system.points or system.action_active(action)
		match action:
			"Random TP":
				option.button.tooltip_text = "Teleports up to %d players at least two rooms away." % (1 + extra)
			"Curse":
				option.button.tooltip_text = "Adds %d curses to whoever opens the chest." % (1 + extra)
			"Isolation":
				option.button.tooltip_text = "Seals the area for %ds and spawns enemies." % ceili(system.action_duration(action, extra))
			_:
				option.button.tooltip_text = "%s for %ds" % [action, ceili(system.action_duration(action, extra))]
