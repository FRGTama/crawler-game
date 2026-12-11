extends CanvasLayer
## Local character sheet. Stat values and loot come from the player's current run.

const STYLE := preload("res://scripts/menu_style.gd")
const REWARDS := preload("res://scripts/rewards.gd")
const PREVIEW := preload("res://scripts/character_preview.gd")
const PLAYER := preload("res://scripts/player.gd")
const CONTEXT := "character_menu"
const PANEL_INK := Color("171317")
const CURSE_RED := Color("fa777c")
const STATS := [
	["hp", "Health"], ["mana", "Mana"], ["armor", "Armor"], ["dmg", "Damage bonus"],
	["crit", "Critical chance"], ["aspd", "Attack speed bonus"], ["speed", "Run speed"],
	["melee", "Melee bonus"], ["spell", "Spell bonus"], ["bow", "Bow bonus"]
]

var main: Node
var _root: ColorRect
var _name: Label
var _class_name: Label
var _level: Label
var _close_button: Button
var _relic_count: Label
var _relic_list: VBoxContainer
var _preview: SubViewportContainer
var _player: Node3D
var _values := {}
var _rendered_relics: Variant


func _ready() -> void:
	layer = 35
	_root = ColorRect.new()
	_root.color = Color(0.055, 0.035, 0.035, 0.78)
	add_child(_root)
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var center := CenterContainer.new()
	_root.add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var frame := PanelContainer.new()
	frame.add_theme_stylebox_override("panel", STYLE.box(Color("1c1517"), Color("7f6146"), 1, 8, 18))
	center.add_child(frame)
	var shell := VBoxContainer.new()
	shell.add_theme_constant_override("separation", 12)
	frame.add_child(shell)
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	shell.add_child(header)
	_name = STYLE.label(header, "", STYLE.cinzel(), 26, STYLE.GOLD_LIGHT)
	_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_level = STYLE.label(header, "", STYLE.sans(true), 16, STYLE.MUTED)
	_level.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var back := STYLE.button(header, "Close [%s]" % Inputs.action_text("character_menu"), false, 14, 30)
	_close_button = back
	back.focus_mode = Control.FOCUS_NONE
	back.pressed.connect(close)
	var body := HBoxContainer.new()
	body.add_theme_constant_override("separation", 10)
	shell.add_child(body)
	_build_stats(_column(body, 188))
	_build_preview(_column(body, 245))
	_build_relics(_column(body, 265))
	Progress.changed.connect(_refresh)
	_root.hide()


func _column(parent: Node, width: float) -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(width, 306)
	panel.add_theme_stylebox_override("panel", STYLE.box(PANEL_INK, STYLE.PANEL_BORDER, 1, 5, 12))
	parent.add_child(panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	panel.add_child(column)
	return column


func _build_stats(column: VBoxContainer) -> void:
	STYLE.label(column, "Stats", STYLE.cinzel(), 18, STYLE.GOLD_LIGHT)
	for stat in STATS:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 9)
		column.add_child(row)
		var title := STYLE.label(row, stat[1], STYLE.sans(), 16, STYLE.MUTED)
		title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var value := STYLE.label(row, "", STYLE.sans(true), 16)
		value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		_values[stat[0]] = value


func _build_preview(column: VBoxContainer) -> void:
	_class_name = STYLE.label(column, "", STYLE.cinzel(), 19, STYLE.GOLD_LIGHT)
	_class_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_preview = PREVIEW.new()
	_preview.follow_cursor = true
	_preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_preview.custom_minimum_size = Vector2(215, 255)
	_preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(_preview)


func _build_relics(column: VBoxContainer) -> void:
	var title := HBoxContainer.new()
	column.add_child(title)
	var name := STYLE.label(title, "Relics", STYLE.cinzel(), 18, STYLE.GOLD_LIGHT)
	name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_relic_count = STYLE.label(title, "", STYLE.sans(), 15, STYLE.MUTED)
	_relic_count.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.custom_minimum_size = Vector2(0, 250)
	column.add_child(scroll)
	_relic_list = VBoxContainer.new()
	_relic_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_relic_list.add_theme_constant_override("separation", 7)
	scroll.add_child(_relic_list)


func is_open() -> bool:
	return _root.visible


func show_for(player: Node3D) -> void:
	_player = player
	_close_button.text = "Close [%s]" % Inputs.action_text("character_menu")
	main.ui_blockers[CONTEXT] = true
	main.ui_open = true
	_root.show()
	_refresh()


func close() -> void:
	_root.hide()
	_player = null
	main.ui_blockers.erase(CONTEXT)
	main.ui_open = main.state == main.State.MAP or not main.ui_blockers.is_empty()


func _input(event: InputEvent) -> void:
	if not is_open() or not event is InputEventKey:
		return
	if event.is_action_pressed("character_menu") or event.is_action_pressed("ui_cancel"):
		close()
	# Movement still polls Input, while the menu owns keyboard shortcuts and clicks.
	get_viewport().set_input_as_handled()


func _process(_delta: float) -> void:
	if not is_open():
		return
	if not is_instance_valid(_player):
		close()
		return
	_preview.show_character(_player.cls(), _player._demon_form)
	_class_name.text = "Demon Berserk" if _player._demon_form else PLAYER.CLASSES[_player.cls()].name
	_values.hp.text = "%d / %d" % [_player.hp, _player.max_hp]
	_values.mana.text = "%d / %d" % [roundi(_player.mana), roundi(_player.max_mana)]
	_values.speed.text = "%.1f m/s" % _player.run_speed()


func _refresh() -> void:
	if not is_open() or not is_instance_valid(_player):
		return
	_name.text = _player.display_name
	_level.text = "Level %d   ·   %d Gold" % [Progress.level, Progress.gold]
	var stats := Progress.stats()
	for stat in ["dmg", "crit", "aspd", "melee", "spell", "bow"]:
		var value := roundi(stats.get(stat, 0.0))
		_values[stat].text = "%d%%" % value if stat == "crit" or value <= 0 else "+%d%%" % value
	_values.armor.text = str(roundi(stats.get("armor", 0.0)))
	_refresh_relics()


func _refresh_relics() -> void:
	var counts := Progress.relic_counts()
	if counts == _rendered_relics:
		return
	_rendered_relics = counts
	_relic_count.text = str(Progress.relics.size())
	for node in _relic_list.get_children():
		_relic_list.remove_child(node)
		node.queue_free()
	if counts.is_empty():
		STYLE.label(_relic_list, "No relics collected yet.", STYLE.sans(), 16, STYLE.MUTED)
		return
	for id in counts:
		var relic: Dictionary = REWARDS.RELICS[id]
		var cursed: bool = relic.get("curse", false)
		var color: Color = CURSE_RED if cursed else REWARDS.TIER_COLORS[relic.tier]
		var card := PanelContainer.new()
		card.add_theme_stylebox_override("panel", STYLE.box(Color("231a20"), color.darkened(0.45), 1, 4, 8))
		_relic_list.add_child(card)
		var text := VBoxContainer.new()
		text.add_theme_constant_override("separation", 2)
		card.add_child(text)
		var copies: int = counts[id]
		var display := str(relic.name) + (" ×%d" % copies if copies > 1 else "")
		var heading := STYLE.label(text, display, STYLE.sans(true), 17, color.lightened(0.22))
		heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		var kind: String = "Cursed" if cursed else REWARDS.TIER_NAMES[relic.tier]
		STYLE.label(text, kind, STYLE.sans(), 14, color)
		var reason := STYLE.label(text, str(relic.desc).trim_prefix("Cursed: "), STYLE.sans(), 15, STYLE.TEXT)
		reason.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
