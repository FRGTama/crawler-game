extends CanvasLayer
## Local role reveal and match result screens for Spy runs.

const STYLE := preload("res://scripts/menu_style.gd")
const PREVIEW := preload("res://scripts/character_preview.gd")
const HOLD_TIME := 2.65
const FADE_TIME := 0.6
const RESULT_TIME := 4.5

var _root: Control
var _background: ColorRect
var _content: VBoxContainer
var _eyebrow: Label
var _title: Label
var _goal: Label
var _footer: Label
var _preview: SubViewportContainer
var _tween: Tween


func _ready() -> void:
	layer = 45
	_root = Control.new()
	add_child(_root)
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_background = ColorRect.new()
	_root.add_child(_background)
	_background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var center := CenterContainer.new()
	_root.add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_content = VBoxContainer.new()
	_content.add_theme_constant_override("separation", 12)
	center.add_child(_content)
	_eyebrow = _label("YOUR ROLE", STYLE.sans(true), 16, STYLE.MUTED)
	_title = _label("", STYLE.cinzel(), 55, STYLE.GOLD_LIGHT)
	_preview = PREVIEW.new()
	_preview.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_content.add_child(_preview)
	_preview.custom_minimum_size = Vector2(240, 220)
	_goal = _label("", STYLE.sans(), 20, STYLE.TEXT)
	_footer = _label("Returning to the tavern…", STYLE.sans(), 16, STYLE.MUTED)
	_root.hide()


func _label(text: String, font: Font, font_size: int, color: Color) -> Label:
	var label := STYLE.label(_content, text, font, font_size, color)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	return label


func reveal(role: String, hero_class: int) -> void:
	reset()
	var spy := role == "spy"
	_eyebrow.text = "YOUR ROLE"
	_footer.hide()
	_preview.show()
	_background.color = Color("210b12") if spy else Color("12151d")
	_title.text = "The Demon King's Spy" if spy else "Hero of the Party"
	_title.add_theme_color_override("font_color", Color("ff706f") if spy else STYLE.GOLD_LIGHT)
	_goal.text = "Sabotage the party before they reach the throne." if spy else "Keep your party alive and defeat the Demon King."
	_preview.show_character(hero_class)
	_fade_in()


func show_result(winner: String, role: String, hero_class: int, participated: bool) -> void:
	reset()
	var spy_won := winner == "spy"
	var victory := spy_won == (role == "spy")
	_background.color = Color("210b12") if spy_won else Color("12151d")
	_eyebrow.text = ("THE IMPOSTER" if role == "spy" else "THE HEROES") if participated else "DEMON KING'S SPY"
	_title.text = ("Victory" if victory else "Defeat") if participated else "Match complete"
	_title.add_theme_color_override("font_color", Color("ff706f") if not victory or spy_won else STYLE.GOLD_LIGHT)
	_goal.text = "The Imposter wins. Every hero fell in the dungeon." if spy_won else "The heroes defeated the Demon King."
	_preview.visible = participated
	if participated:
		_preview.show_character(hero_class, role == "spy")
	_footer.show()
	_fade_in()


func _fade_in() -> void:
	_root.show()
	_content.modulate.a = 0.0
	_tween = create_tween()
	_tween.tween_property(_content, "modulate:a", 1.0, 0.36).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)


func fade_into_level() -> void:
	if _tween and _tween.is_valid():
		_tween.kill()
	_tween = create_tween()
	_tween.tween_property(_root, "modulate:a", 0.0, FADE_TIME)
	_tween.tween_callback(_root.hide)


func reset() -> void:
	if _tween and _tween.is_valid():
		_tween.kill()
	_root.hide()
	_root.modulate.a = 1.0
	_content.modulate.a = 1.0
