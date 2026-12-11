extends Control
## Shared picker for chest rewards and level-up stat cards. Select with a click or 1 / 2 / 3.

signal picked(card: Dictionary)
signal minimized_changed(minimized: bool)

const R := preload("res://scripts/rewards.gd")
const STYLE := preload("res://scripts/menu_style.gd")
const GLYPH := preload("res://scripts/ability_glyph.gd")
const CARD_SIZE := Vector2(236, 346)
const MENU_SIZE := Vector2(804, 454)
const BG := Color("111b22")

var cards: Array = []
var _panels: Array = []
var _title: Label
var _row: HBoxContainer
var _toggle: Button
var _content: Control
var minimized := false


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false
	_content = Control.new()
	_content.size = MENU_SIZE
	_content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_content)
	var box := VBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	box.add_theme_constant_override("separation", 14)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_content.add_child(box)
	_title = STYLE.label(box, "", STYLE.cinzel(), 19, STYLE.GOLD_LIGHT)
	_title.add_theme_color_override("font_outline_color", Color.BLACK)
	_title.add_theme_constant_override("outline_size", 5)
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_row = HBoxContainer.new()
	_row.name = "Cards"
	_row.add_theme_constant_override("separation", 20)
	_row.alignment = BoxContainer.ALIGNMENT_CENTER
	_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_row)
	_toggle = STYLE.button(box, "⌄  Minimize", false, 16, 42)
	_toggle.custom_minimum_size.x = 180
	for state in ["normal", "hover", "pressed", "focus"]:
		var fill := Color("18516a") if state == "normal" else Color("236e87")
		_toggle.add_theme_stylebox_override(state, STYLE.box(fill, Color("77bdd2"), 1, 5, 8))
	_toggle.focus_mode = Control.FOCUS_NONE
	_toggle.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_toggle.pressed.connect(func() -> void:
		set_minimized(not minimized)
		minimized_changed.emit(minimized))


func _ready() -> void:
	get_viewport().size_changed.connect(_layout)
	_layout()


func _layout() -> void:
	var viewport_size := get_viewport_rect().size
	var available_height := viewport_size.y - 200.0
	var fit := clampf(minf((viewport_size.x - 32) / MENU_SIZE.x, available_height / MENU_SIZE.y), 0.0, 1.0)
	_content.scale = Vector2.ONE * fit
	_content.position = Vector2((viewport_size.x - MENU_SIZE.x * fit) / 2.0, 68.0 + (available_height - MENU_SIZE.y * fit) / 2.0)
	if minimized:
		_content.position.y = viewport_size.y - 160.0 - _toggle.size.y * fit


## Show `offer` (Array of card dicts from rewards.gd roll()).
func open(offer: Array, heading := "Choose your reward", can_minimize := false) -> void:
	cards = offer
	_title.text = heading
	_toggle.visible = can_minimize
	set_minimized(false)
	for p in _panels:
		_row.remove_child(p)
		p.queue_free()
	_panels.clear()
	for i in cards.size():
		var p := _card(i, cards[i])
		_row.add_child(p)
		_panels.append(p)
	visible = true
	_layout()


func is_open() -> bool:
	return visible


func close() -> void:
	visible = false
	cards = []


func set_minimized(value: bool) -> void:
	minimized = value
	_title.visible = not value
	_row.visible = not value
	_toggle.text = "⌃  Show choices" if value else "⌄  Minimize"
	if is_inside_tree():
		_layout()


func pick(index: int) -> void:
	if not visible or minimized or index < 0 or index >= cards.size():
		return
	var card: Dictionary = cards[index]
	close()
	picked.emit(card)


func _card(i: int, c: Dictionary) -> PanelContainer:
	var col := R.card_color(c)
	var p := PanelContainer.new()
	p.custom_minimum_size = CARD_SIZE
	p.mouse_filter = Control.MOUSE_FILTER_STOP
	p.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var sb := StyleBoxFlat.new()
	sb.bg_color = BG
	sb.border_color = col.darkened(0.25)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(20)
	sb.shadow_color = Color(0, 0, 0, 0.55)
	sb.shadow_size = 12
	p.add_theme_stylebox_override("panel", sb)
	var hover := sb.duplicate() as StyleBoxFlat
	hover.bg_color = BG.lerp(col, 0.08)
	hover.border_color = col.lightened(0.15)
	hover.shadow_color = Color(col, 0.22)
	p.mouse_entered.connect(func() -> void: p.add_theme_stylebox_override("panel", hover))
	p.mouse_exited.connect(func() -> void: p.add_theme_stylebox_override("panel", sb))
	p.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
			pick(i))
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 14)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(v)
	var icon := GLYPH.new()
	icon.custom_minimum_size = Vector2(72, 72)
	icon.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	icon.update_icon(_card_icon(c), col.lightened(0.15), "", false)
	v.add_child(icon)
	var title := STYLE.label(v, R.card_title(c), STYLE.cinzel(), 21, STYLE.TEXT)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var kind := STYLE.label(v, R.card_kind(c), STYLE.sans(true), 14, col)
	kind.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var line := ColorRect.new()
	line.color = Color(col, 0.45)
	line.custom_minimum_size = Vector2(68, 1)
	line.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	v.add_child(line)
	var desc := STYLE.label(v, R.card_desc(c), STYLE.sans(), 18, Color("d2d9dc"))
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	desc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var key := STYLE.label(v, "[%s]" % Inputs.action_text("reward_%d" % (i + 1)), STYLE.sans(), 14, STYLE.MUTED)
	key.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	for n in v.get_children():
		if n is Control:
			n.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return p


func _card_icon(card: Dictionary) -> String:
	match card.type:
		"gold":
			return "curse"
		"xp":
			return "whirl"
		"stat":
			return {"vitality": "shield", "might": "sword", "swiftness": "dash", "iron_skin": "shield",
				"focus": "charge", "precision": "crossbow", "frenzy": "claws"}.get(card.id, "curse")
		_:
			return "berserk" if R.RELICS[card.id].get("curse", false) else "curse"


func _input(event: InputEvent) -> void:
	if not visible or minimized:
		return
	if event.is_action_pressed("ui_cancel") and not event.is_echo():
		set_minimized(true)
		minimized_changed.emit(true)
		return
	if event.is_pressed() and not event.is_echo():
		var idx := -1
		for i in 3:
			if event.is_action_pressed("reward_%d" % (i + 1)):
				idx = i
		if idx >= 0:
			pick(idx)
			get_viewport().set_input_as_handled()
		elif event.is_action("interact"):
			get_viewport().set_input_as_handled()
