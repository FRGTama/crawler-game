extends Control
## Reward card picker (loot.gd opens it on the peer that opened / claimed a chest).
## Three big cards with a tier-coloured border: type line, title, description. Click a card or press
## 1 / 2 / 3. There is no way to close it without picking (Esc is swallowed so the host does not retreat).

signal picked(card: Dictionary)

const R := preload("res://scripts/rewards.gd")
const CARD_SIZE := Vector2(250, 330)
const BG := Color(0.07, 0.07, 0.09, 0.96)

var cards: Array = []
var _panels: Array = []
var _title: Label


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.6)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 18)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.add_child(box)
	_title = Label.new()
	_title.add_theme_font_size_override("font_size", 30)
	_title.add_theme_color_override("font_color", Color(1, 0.85, 0.45))
	_title.add_theme_color_override("font_outline_color", Color.BLACK)
	_title.add_theme_constant_override("outline_size", 8)
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_title)
	var row := HBoxContainer.new()
	row.name = "Cards"
	row.add_theme_constant_override("separation", 24)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(row)
	var hint := Label.new()
	hint.text = "Click a card or press 1 / 2 / 3"
	hint.modulate = Color(1, 1, 1, 0.7)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(hint)


## Show `offer` (Array of card dicts from rewards.gd roll()).
func open(offer: Array, heading := "Choose your reward") -> void:
	cards = offer
	_title.text = heading
	var row: HBoxContainer = find_child("Cards", true, false)
	for p in _panels:
		p.queue_free()
	_panels.clear()
	for i in cards.size():
		var p := _card(i, cards[i])
		row.add_child(p)
		_panels.append(p)
	visible = true


func is_open() -> bool:
	return visible


func pick(index: int) -> void:
	if not visible or index < 0 or index >= cards.size():
		return
	var card: Dictionary = cards[index]
	visible = false
	cards = []
	picked.emit(card)


func _card(i: int, c: Dictionary) -> PanelContainer:
	var col := R.card_color(c)
	var p := PanelContainer.new()
	p.custom_minimum_size = CARD_SIZE
	p.mouse_filter = Control.MOUSE_FILTER_STOP
	p.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var sb := StyleBoxFlat.new()
	sb.bg_color = BG
	sb.border_color = col
	sb.set_border_width_all(4)
	sb.set_corner_radius_all(10)
	sb.set_content_margin_all(16)
	sb.shadow_color = Color(col, 0.35)
	sb.shadow_size = 10
	p.add_theme_stylebox_override("panel", sb)
	var hover := sb.duplicate() as StyleBoxFlat
	hover.bg_color = BG.lerp(col, 0.18)
	hover.set_border_width_all(6)
	p.mouse_entered.connect(func() -> void: p.add_theme_stylebox_override("panel", hover))
	p.mouse_exited.connect(func() -> void: p.add_theme_stylebox_override("panel", sb))
	p.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
			pick(i))
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(v)
	var key := Label.new()
	key.text = "[%d]" % (i + 1)
	key.modulate = Color(1, 1, 1, 0.55)
	v.add_child(key)
	var kind := Label.new()
	kind.text = R.card_kind(c)
	kind.add_theme_color_override("font_color", col)
	kind.add_theme_font_size_override("font_size", 16)
	v.add_child(kind)
	var title := Label.new()
	title.text = R.card_title(c)
	title.add_theme_font_size_override("font_size", 26)
	title.add_theme_color_override("font_color", col.lerp(Color.WHITE, 0.35))
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(title)
	var line := ColorRect.new()
	line.color = Color(col, 0.6)
	line.custom_minimum_size = Vector2(0, 2)
	v.add_child(line)
	var desc := Label.new()
	desc.text = R.card_desc(c)
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	desc.add_theme_font_size_override("font_size", 17)
	v.add_child(desc)
	for n in v.get_children():
		if n is Control:
			n.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return p


func _input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var k: int = event.physical_keycode if event.physical_keycode != 0 else event.keycode
		var idx := -1
		match k:
			KEY_1, KEY_KP_1:
				idx = 0
			KEY_2, KEY_KP_2:
				idx = 1
			KEY_3, KEY_KP_3:
				idx = 2
		if idx >= 0:
			pick(idx)
			get_viewport().set_input_as_handled()
		elif event.is_action("ui_cancel") or event.is_action("interact"):
			get_viewport().set_input_as_handled()  # must pick: Esc / E do nothing here
