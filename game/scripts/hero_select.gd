extends Node
## Separate character selection window and the shared run loading screen.

signal pick_requested(cls: int)
signal xp_mode_requested(mode: int)
signal closed

const S := preload("res://scripts/menu_style.gd")
const PLAYER_SCRIPT := preload("res://scripts/player.gd")
const CHARACTER_PREVIEW := preload("res://scripts/character_preview.gd")
const GLYPH := preload("res://scripts/ability_glyph.gd")
const LOAD_TIME := 3.5

var ui: Window
var loading: Control
var _cards: Array[Button] = []
var _hero_name: Label
var _hero_role: Label
var _hero_line: Label
var _selection_status: Label
var _picker_preview: SubViewportContainer
var _attack_name: Label
var _attack_description: Label
var _attack_icon: Control
var _ability_name: Label
var _ability_description: Label
var _ability_icon: Control
var _xp_row: HBoxContainer
var _xp_btn: OptionButton
var _window_content: Control
const PICKER_SIZE := Vector2(1120, 760)

# Loading screen refs
var _load_eyebrow: Label
var _load_title: Label
var _load_body: Label
var _load_goals: VBoxContainer
var _load_route: HBoxContainer
var _load_bar: ProgressBar
var _load_tip: Label
var _load_card: PanelContainer
var _load_preview: SubViewportContainer
var _load_t := 0.0


func _ready() -> void:
	_build_ui()
	_build_loading()


func is_open() -> bool:
	return ui.visible


func enter() -> void:
	ui.popup_centered_clamped(Vector2i(1120, 760), 0.88)


func exit() -> void:
	ui.hide()


func refresh(state: Dictionary, _mode: String, me: int, _countdown: int) -> void:
	var mine: Dictionary = state.get(me, {"cls": -1, "ready": false})
	var selected: int = mine.cls
	var cls := selected if selected >= 0 else Net.local_character
	var hero: Dictionary = S.HEROES[cls]
	var attack: Array = PLAYER_SCRIPT.ATTACKS[cls]
	var ability: Array = PLAYER_SCRIPT.ABILITIES[cls]
	_hero_name.text = PLAYER_SCRIPT.CLASSES[cls].name
	_hero_name.add_theme_color_override("font_color", hero.color2)
	_hero_role.text = hero.role
	_hero_line.text = hero.line
	_attack_name.text = "%s  ·  %s" % [attack[0], Inputs.action_text("attack")]
	_attack_description.text = hero.line.get_slice(". ", 0) + "."
	_attack_icon.update_icon(attack[1], hero.color2, "", false)
	_ability_name.text = "%s  ·  %s" % [ability[0], Inputs.action_text("ability")]
	_ability_description.text = ability[2]
	_ability_icon.update_icon(ability[1], hero.color2, "", false)
	_picker_preview.show_character(cls)
	_selection_status.text = "Cancel ready at the War Table to change character." if mine.ready else (
		"Select a character, then ready up at the War Table." if selected < 0 else "Selected. Ready up at the War Table when your party is here.")
	for i in _cards.size():
		var button := _cards[i]
		button.disabled = mine.ready
		var background := Color("32271d") if i == selected else Color("171c21")
		var border: Color = hero.color2 if i == selected else Color("3b4145")
		button.add_theme_stylebox_override("normal", S.box(background, border, 2, 5, 10))
		button.add_theme_stylebox_override("disabled", S.box(background, border, 2, 5, 10))
	_xp_row.visible = me == 1


func set_xp_mode(mode: int) -> void:
	_xp_btn.select(mode)


func _build_ui() -> void:
	ui = Window.new()
	ui.title = "Choose Character"
	ui.size = Vector2i(1120, 760)
	ui.transient = true
	ui.exclusive = false
	ui.visible = false
	ui.close_requested.connect(func() -> void: closed.emit())
	ui.window_input.connect(func(event: InputEvent) -> void:
		if event.is_action_pressed("ui_cancel") and not event.is_echo():
			closed.emit()
			ui.set_input_as_handled())
	var background := PanelContainer.new()
	background.add_theme_stylebox_override("panel", S.box(Color("11171d"), Color("66513a"), 1, 0, 24))
	ui.add_child(background)
	background.size = PICKER_SIZE
	_window_content = background
	ui.size_changed.connect(_fit_window)
	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 18)
	background.add_child(content)
	var header := HBoxContainer.new()
	content.add_child(header)
	var title := S.label(header, "Choose Character", S.cinzel(), 26, S.GOLD_LIGHT)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var close := S.button(header, "Close", false, 15, 36)
	close.pressed.connect(func() -> void: closed.emit())
	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 24)
	content.add_child(body)
	var left := VBoxContainer.new()
	left.custom_minimum_size.x = 400
	left.add_theme_constant_override("separation", 12)
	body.add_child(left)
	var roster := VBoxContainer.new()
	roster.add_theme_constant_override("separation", 6)
	left.add_child(roster)
	for i in PLAYER_SCRIPT.CLASSES.size():
		var hero: Dictionary = S.HEROES[i]
		var button := S.button(roster, "%s    ·    %s" % [PLAYER_SCRIPT.CLASSES[i].name, hero.role], false, 17, 43)
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.focus_mode = Control.FOCUS_NONE
		button.pressed.connect(func() -> void: pick_requested.emit(i))
		_cards.append(button)
	left.add_child(HSeparator.new())
	S.label(left, "Abilities", S.cinzel(), 19, S.GOLD_LIGHT)
	var attack := _ability_row(left)
	_attack_icon = attack.icon
	_attack_name = attack.title
	_attack_description = attack.description
	var ability := _ability_row(left)
	_ability_icon = ability.icon
	_ability_name = ability.title
	_ability_description = ability.description
	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left.add_child(spacer)
	_selection_status = S.label(left, "", S.sans(), 15, S.MUTED)
	_selection_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_xp_row = HBoxContainer.new()
	_xp_row.add_theme_constant_override("separation", 8)
	left.add_child(_xp_row)
	S.label(_xp_row, "XP split", S.sans(), 14, S.MUTED).size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_xp_btn = OptionButton.new()
	_xp_btn.add_item("Damage-weighted", 0)
	_xp_btn.add_item("Shared (full to all)", 1)
	_xp_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_xp_btn.item_selected.connect(func(index: int) -> void: xp_mode_requested.emit(index))
	_xp_row.add_child(_xp_btn)
	var preview_panel := PanelContainer.new()
	preview_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	preview_panel.add_theme_stylebox_override("panel", S.box(Color("1c252d"), Color("394956"), 1, 6, 20))
	body.add_child(preview_panel)
	var right := VBoxContainer.new()
	right.add_theme_constant_override("separation", 6)
	preview_panel.add_child(right)
	_hero_role = S.label(right, "", S.sans(true), 16, S.MUTED)
	_hero_name = S.label(right, "", S.cinzel(), 42)
	_picker_preview = CHARACTER_PREVIEW.new()
	_picker_preview.custom_minimum_size = Vector2(320, 350)
	_picker_preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_picker_preview.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_picker_preview.follow_cursor = true
	right.add_child(_picker_preview)
	_hero_line = S.label(right, "", S.sans(), 17, S.TEXT)
	_hero_line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART


func _fit_window() -> void:
	var window_size := Vector2(ui.size)
	var fit := minf(window_size.x / PICKER_SIZE.x, window_size.y / PICKER_SIZE.y)
	_window_content.scale = Vector2.ONE * fit
	_window_content.position = (window_size - PICKER_SIZE * fit) / 2.0


func _ability_row(parent: Node) -> Dictionary:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	parent.add_child(row)
	var icon := GLYPH.new()
	icon.custom_minimum_size = Vector2(44, 44)
	row.add_child(icon)
	var text := VBoxContainer.new()
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.add_theme_constant_override("separation", 4)
	row.add_child(text)
	var title := S.label(text, "", S.sans(true), 18)
	var description := S.label(text, "", S.sans(), 16, S.MUTED)
	description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return {"icon": icon, "title": title, "description": description}

# ---------------------------------------------------------------- loading / role reveal

func _build_loading() -> void:
	loading = Control.new()
	loading.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	loading.mouse_filter = Control.MOUSE_FILTER_STOP
	loading.visible = false
	var bg := ColorRect.new()
	bg.color = Color("0e0a08")
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	loading.add_child(bg)
	var center := CenterContainer.new()
	loading.add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var col := VBoxContainer.new()
	col.custom_minimum_size = Vector2(730, 0)
	col.add_theme_constant_override("separation", 12)
	center.add_child(col)
	_load_eyebrow = S.label(col, "", S.sans(true), 15, S.MUTED)
	_load_eyebrow.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_load_card = PanelContainer.new()
	col.add_child(_load_card)
	var ch := HBoxContainer.new()
	ch.add_theme_constant_override("separation", 30)
	_load_card.add_child(ch)
	_load_preview = CHARACTER_PREVIEW.new()
	_load_preview.custom_minimum_size = Vector2(220, 260)
	ch.add_child(_load_preview)
	var cv := VBoxContainer.new()
	cv.add_theme_constant_override("separation", 12)
	cv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cv.alignment = BoxContainer.ALIGNMENT_CENTER
	ch.add_child(cv)
	_load_title = S.label(cv, "", S.cinzel(), 40)
	_load_body = S.label(cv, "", S.sans(), 19, Color("e6d7b6"))
	_load_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_load_body.custom_minimum_size = Vector2(460, 0)
	_load_goals = VBoxContainer.new()
	_load_goals.add_theme_constant_override("separation", 6)
	cv.add_child(_load_goals)
	_load_route = HBoxContainer.new()
	_load_route.alignment = BoxContainer.ALIGNMENT_CENTER
	_load_route.add_theme_constant_override("separation", 90)
	col.add_child(_load_route)
	_load_bar = ProgressBar.new()
	_load_bar.show_percentage = false
	_load_bar.custom_minimum_size = Vector2(720, 8)
	_load_bar.add_theme_stylebox_override("background", S.box(Color("2a1f17"), Color("2a1f17"), 0, 4, 0))
	_load_bar.add_theme_stylebox_override("fill", S.box(S.GOLD, S.GOLD, 0, 4, 0))
	col.add_child(_load_bar)
	_load_tip = S.label(col, "", S.fell(), 19, Color("c9b48c"))
	_load_tip.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER


## Everyone sees neutral information while the level loads.
func show_loading(mode: String, cls: int) -> void:
	var accent := S.GOLD_LIGHT
	_load_card.add_theme_stylebox_override("panel", S.box(Color(0.063, 0.043, 0.031, 0.9), Color("5a4530"), 1, 8, 20))
	_load_title.add_theme_color_override("font_color", accent)
	_load_preview.show_character(maxi(cls, 0))
	var goals: Array = []
	var route: Array = ["Region I", "Region II", "Region III", "Final boss"]
	match mode:
		"spy":
			_load_eyebrow.text = "DEMON KING'S SPY"
			_load_title.text = "Entering the dungeon"
			_load_body.text = "Your role will be revealed when the party has loaded."
			_load_tip.text = ""
		"practice":
			_load_eyebrow.text = "PRACTICE ROOM"
			_load_title.text = "To the training hall"
			_load_body.text = "Endless skeleton waves for trying heroes and builds."
			goals = ["Waves grow every round", "Esc brings everyone back to the lobby"]
			route = ["Wave 1", "Wave 2", "Wave 3", "…"]
			_load_tip.text = "Tip: level up to choose a stat card and earn an ability point."
		_:
			_load_eyebrow.text = "CAMPAIGN"
			_load_title.text = "Setting out"
			_load_body.text = "The party gathers at the edge of the kingdom map."
			goals = ["Clear sites across three regions", "Big rubble rooms seal you in: survive the waves", "Defeat the final boss at Castle Valdren"]
			_load_tip.text = "Tip: retreat to the map to reset a fight without losing the run."
	for c in _load_goals.get_children():
		c.queue_free()
	for g: String in goals:
		S.fact(_load_goals, g, accent, 17)
	for c in _load_route.get_children():
		c.queue_free()
	for i in route.size():
		var v := VBoxContainer.new()
		v.add_theme_constant_override("separation", 6)
		var col := S.GOLD if i == 0 else Color("8c7a60")
		S.diamond(v, col, 14.0).size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		S.label(v, route[i], S.cinzel(false), 16, col).horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_load_route.add_child(v)
	_load_t = 0.0
	_load_bar.value = 0
	loading.visible = true


func hide_loading() -> void:
	loading.visible = false


func loading_ready() -> void:
	_load_t = LOAD_TIME
	_load_bar.value = 100
	_load_tip.text = "Waiting for the party"


func _process(delta: float) -> void:
	if loading.visible:
		_load_t += delta
		_load_bar.value = clampf(_load_t / LOAD_TIME, 0.0, 1.0) * 100.0
