extends VBoxContainer
## Bottom-centre HUD for combat skills and the Imposter's active sabotages.

const GLYPH := preload("res://scripts/ability_glyph.gd")
const STYLE := preload("res://scripts/menu_style.gd")
const OPTIONS := preload("res://scripts/sabotage_options.gd")
const DEMON := Color("ec645c")
const FRAME := Color("584431")
const CAST_CONTEXT := "sabotage_duration"
const ACTIVE := [
	{"action": "Lights Out", "binding": "lights_out"},
	{"action": "Demon Berserk", "binding": "demon_berserk"},
]

var _slots: Array[AbilitySlot] = []
var _row: HBoxContainer
var _points: Label
var _cast_options: Control
var _imposter: Node
var _spy := false


func _ready() -> void:
	name = "AbilityHUD"
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	offset_left = -174.0
	offset_right = 174.0
	offset_top = -119.0
	offset_bottom = -13.0
	grow_vertical = Control.GROW_DIRECTION_BEGIN
	alignment = BoxContainer.ALIGNMENT_END
	add_theme_constant_override("separation", 4)

	_points = STYLE.label(self, "", STYLE.sans(true), 14, STYLE.GOLD_LIGHT)
	_points.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_points.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_theme_stylebox_override("panel", STYLE.box(Color("171218"), FRAME, 1, 5, 5))
	add_child(panel)

	_row = HBoxContainer.new()
	_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_row.add_theme_constant_override("separation", 6)
	panel.add_child(_row)


func _fit_slots(count: int) -> void:
	if _slots.size() == count:
		return
	while _slots.size() > count:
		var excess: AbilitySlot = _slots.pop_back()
		_row.remove_child(excess)
		excess.queue_free()
	while _slots.size() < count:
		var slot := AbilitySlot.new()
		slot.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_row.add_child(slot)
		slot.sabotage_requested.connect(_use_sabotage_slot)
		_slots.append(slot)
	var half_width := maxf(119.0, 59.0 * count)
	offset_left = -half_width
	offset_right = half_width


func update_player(player: Node) -> void:
	var main := get_tree().current_scene
	var in_play: bool = is_instance_valid(player) and main != null and (
		main.state in [main.State.LEVEL, main.State.PRACTICE] or
		(main.state == main.State.LOBBY and not main._launching and
			not main.ui_blockers.has("war_table") and not main.hero_select.is_open()))
	visible = in_play and not main.rooms.minimap.big
	if not in_play:
		_spy = false
		close_cast_options()
		return
	_imposter = main.imposter
	_spy = _imposter.local_spy_view()
	if not _spy or player.is_dead():
		close_cast_options()
	var data: Array = player.ability_hud_state()
	if _spy:
		for skill in ACTIVE:
			var action: String = skill.action
			var time_left: float = _imposter.blackout_time if action == "Lights Out" else _imposter.demon_time
			var cost: int = _imposter.action_cost(action)
			var key := Inputs.action_text(skill.binding)
			data.append({
				"name": action, "action": action, "icon": _imposter.action_icon(action), "seconds": time_left,
				"key": "%s  ·  %d EP" % [key, cost], "short_ep": _imposter.points < cost,
				"hint": "%s for %ds. Click or press %s to cast. Right-click to spend extra EP for more time." %
					[action, ceili(_imposter.action_duration(action, 0)), key]
			})
	_fit_slots(data.size())
	var accent: Color = DEMON if player._demon_form else STYLE.HEROES[player.cls()].color2
	var points := Progress.ability_points
	for i in _slots.size():
		_slots[i].show_action(data[i], DEMON if data[i].has("action") else accent, points > 0, player.is_dead())
	var totals: PackedStringArray = []
	if _spy:
		totals.append("%d Evil Points" % _imposter.points)
	if points > 0:
		totals.append("%d skill point%s" % [points, "" if points == 1 else "s"])
	_points.text = "  ·  ".join(totals)
	_points.visible = not totals.is_empty()


func _allow_cast() -> bool:
	if not _spy:
		return false
	var main: Node = _imposter.main
	main.loot.minimize_stat_choice()
	return not main.ui_blockers.keys().any(func(blocker: String) -> bool: return blocker != CAST_CONTEXT)


func _cast(action: String, extra: int) -> void:
	if _allow_cast():
		_imposter.request_action.rpc_id(1, action, -1, extra)


func _use_sabotage_slot(action: String, options: bool, at: Vector2) -> void:
	if not options:
		_cast(action, 0)
		return
	if not _allow_cast() or _imposter.action_active(action):
		return
	if _cast_options == null:
		_cast_options = OPTIONS.new()
		_cast_options.system = _imposter
		get_parent().add_child(_cast_options)
		_cast_options.chosen.connect(_cast)
		_cast_options.dismissed.connect(close_cast_options)
	_cast_options.open_at(action, [action], at, true)
	_imposter.main.ui_blockers[CAST_CONTEXT] = true
	_imposter.main.ui_open = true


func close_cast_options() -> void:
	if _cast_options == null or not _cast_options.visible:
		return
	_cast_options.hide()
	var main: Node = _imposter.main
	main.ui_blockers.erase(CAST_CONTEXT)
	main.ui_open = main.state == main.State.MAP or not main.ui_blockers.is_empty()


func _unhandled_input(event: InputEvent) -> void:
	if _cast_options != null and _cast_options.visible and event.is_action_pressed("ui_cancel"):
		close_cast_options()
		get_viewport().set_input_as_handled()
	elif _spy and not event.is_echo():
		for skill in ACTIVE:
			if event.is_action_pressed(skill.binding):
				_cast(skill.action, 0)
				get_viewport().set_input_as_handled()
				return


class AbilitySlot extends VBoxContainer:
	signal sabotage_requested(action: String, options: bool, at: Vector2)
	var _name: Label
	var _key: Label
	var _glyph: Control
	var _upgrade: Button
	var _skill := &""
	var _action := ""
	var _dead := false


	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_STOP
		add_theme_constant_override("separation", 1)
		_upgrade = STYLE.button(self, "+", true, 20, 23)
		_upgrade.custom_minimum_size.x = 34
		_upgrade.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		_upgrade.focus_mode = Control.FOCUS_NONE
		for state in ["normal", "hover", "pressed", "disabled"]:
			var frame := _upgrade.get_theme_stylebox(state).duplicate() as StyleBoxFlat
			frame.content_margin_top = 0
			frame.content_margin_bottom = 0
			_upgrade.add_theme_stylebox_override(state, frame)
		_upgrade.pressed.connect(func() -> void: Progress.upgrade_skill(_skill))
		_upgrade.hide()
		_glyph = GLYPH.new()
		_glyph.custom_minimum_size = Vector2(40, 40)
		_glyph.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		_glyph.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_glyph)
		_name = STYLE.label(self, "", STYLE.sans(true), 15)
		_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_name.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_key = STYLE.label(self, "", STYLE.sans(), 12, STYLE.MUTED)
		_key.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_key.mouse_filter = Control.MOUSE_FILTER_IGNORE


	func show_action(data: Dictionary, color: Color, can_spend: bool, dead: bool) -> void:
		_skill = data.get("skill", &"")
		_action = data.get("action", "")
		_dead = dead
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if not _action.is_empty() and not dead else Control.CURSOR_ARROW
		var rank := Progress.skill_rank(_skill)
		_name.text = data.name
		_key.text = "%s  ·  Rank %d" % [data.key, rank] if not _skill.is_empty() else data.key
		_upgrade.visible = can_spend and not _skill.is_empty()
		_upgrade.tooltip_text = data.get("upgrade", "")
		tooltip_text = data.hint
		var status := ""
		if dead:
			status = "Down"
		elif data.get("charged", false):
			status = "Cast"
		elif not data.get("running", false):
			if data.seconds > 0.0:
				status = str(ceili(data.seconds)) if data.seconds >= 1.0 else "%.1f" % data.seconds
			elif data.get("short_mana", false):
				status = "Mana"
		var ink := color.darkened(0.32) if data.get("short_ep", false) and status.is_empty() else color
		_glyph.update_icon(data.icon, ink, status, data.get("running", false))


	func _gui_input(event: InputEvent) -> void:
		if _dead or _action.is_empty() or not event is InputEventMouseButton or not event.pressed:
			return
		if event.button_index == MOUSE_BUTTON_LEFT or event.button_index == MOUSE_BUTTON_RIGHT:
			sabotage_requested.emit(_action, event.button_index == MOUSE_BUTTON_RIGHT, get_global_rect().get_center())
			accept_event()
