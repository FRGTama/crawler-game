extends Node
## Hero-select lobby (approved mockup), child "HeroSelect" of Main. Replaces the walkable tavern:
## a fixed 3D stage (arena.build_hero_select) with the party on pedestals, a party list with ready states,
## the local player's hero card, the hero picker and Lock in. When everyone is ready the host runs a
## 3 s countdown, then the loading screen (role card in spy mode) and the run starts.
## Main owns the lobby state and its RPCs; this script only shows it and reports clicks through signals.

signal pick_requested(cls: int)
signal ready_requested(on: bool)
signal leave_requested
signal xp_mode_requested(mode: int)

const S := preload("res://scripts/menu_style.gd")
const PLAYER_SCRIPT := preload("res://scripts/player.gd")
const CHARACTER_PREVIEW := preload("res://scripts/character_preview.gd")
const MAX_PLAYERS := 5
const CAM_POS := Vector3(0, 4.6, 15.5)
const CAM_LOOK := Vector3(0, 1.1, -1.0)
const CAM_FOV := 34.0
const LOAD_TIME := 3.5          # seconds the loading screen shows (Main waits this long before starting)

var main: Node
var ui: Control
var loading: Control
var _cam: Camera3D
var _slots := {}                # slot index -> {peer, cls, ready, node, label, light}
var _state := {}                # last lobby state from Main
var _mode := "campaign"
var _me := 1
var _count := 0
# UI refs
var _mode_label: Label
var _addr_label: Label
var _copy_btn: Button
var _phase_title: Label
var _phase_sub: Label
var _party_count: Label
var _party_rows: VBoxContainer
var _xp_row: HBoxContainer
var _xp_btn: OptionButton
var _hero_name: Label
var _hero_role: Label
var _hero_line: Label
var _hero_ability: Label
var _spy_box: VBoxContainer
var _cards: Array[Button] = []
var _ready_btn: Button
var _ready_sub: Label
var _address := ""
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


## Every peer: show the stage and the lobby UI. `address` is what friends type to join.
func enter(address: String) -> void:
	_address = address
	main.arena.build_hero_select()
	_slots.clear()
	if _cam == null:
		_cam = Camera3D.new()
		_cam.name = "LobbyCamera"
		_cam.fov = CAM_FOV
		main.add_child(_cam)
		_cam.position = CAM_POS
		_cam.look_at(CAM_LOOK)
	_cam.make_current()
	ui.visible = true
	_addr_label.text = address


func exit() -> void:
	ui.visible = false
	_slots.clear()
	if main.cam:
		main.cam.make_current()


## Every peer: redraw from Main's lobby state. state: peer id -> {name, cls (-1 = choosing), ready}.
func refresh(state: Dictionary, mode: String, me: int, countdown: int) -> void:
	_state = state
	_mode = mode
	_me = me
	_count = countdown
	var info: Dictionary = S.MODES.get(mode, S.MODES.campaign)
	_mode_label.text = info.name
	_mode_label.add_theme_color_override("font_color", info.accent)
	var order := _order()
	var mine: Dictionary = state.get(me, {"name": "You", "cls": -1, "ready": false})
	var ready_n := 0
	for id in order:
		if state[id].ready:
			ready_n += 1
	# Phase line.
	var waiting: Array = []
	for id in order:
		if not state[id].ready:
			waiting.append(state[id].name)
	if countdown > 0:
		_phase_title.text = "Setting out in %d" % countdown
		_phase_sub.text = "The party is ready."
	elif mine.ready:
		_phase_title.text = "Waiting for the party"
		_phase_sub.text = "Still choosing: " + ", ".join(waiting)
	else:
		_phase_title.text = "Choose your hero"
		_phase_sub.text = "Lock in when you are ready. The run starts once everyone is."
	# Party panel.
	_party_count.text = "%d of %d ready" % [ready_n, order.size()]
	for c in _party_rows.get_children():
		c.queue_free()
	for id in order:
		_party_row(id, state[id])
	if order.size() < MAX_PLAYERS:
		var open := S.label(_party_rows, "   Open slot · share your address", S.sans(), 15, S.DIM)
		open.add_theme_stylebox_override("normal", S.box(Color(0, 0, 0, 0), Color("4d3b2a"), 1, 4, 10))
	_xp_row.visible = me == 1
	# Your hero.
	var cls: int = mine.cls
	if cls >= 0:
		var h: Dictionary = S.HEROES[cls]
		_hero_name.text = PLAYER_SCRIPT.CLASSES[cls].name
		_hero_name.add_theme_color_override("font_color", h.color2)
		_hero_role.text = h.role
		_hero_line.text = h.line
		_hero_ability.text = "Right click   ·   " + h.ability
		_hero_ability.visible = true
	else:
		_hero_name.text = "No hero yet"
		_hero_name.add_theme_color_override("font_color", S.MUTED)
		_hero_role.text = "Pick one below"
		_hero_line.text = "Every hero has a left-click attack and a right-click ability."
		_hero_ability.visible = false
	_spy_box.visible = mode == "spy"
	# Hero cards and Lock in.
	for i in _cards.size():
		var b := _cards[i]
		b.disabled = mine.ready
		b.set_meta("selected", i == cls)
		b.modulate.a = 0.5 if mine.ready and i != cls else 1.0
		b.add_theme_stylebox_override("normal", S.box(Color("2e2116") if i == cls else Color("1c140f"), S.GOLD if i == cls else S.PANEL_BORDER, 2, 5, 6))
		b.add_theme_stylebox_override("disabled", S.box(Color("2e2116") if i == cls else Color("1c140f"), S.GOLD if i == cls else S.PANEL_BORDER, 2, 5, 6))
	if mine.ready:
		_ready_btn.text = "Ready"
		_ready_sub.text = "Click to stop" if countdown > 0 else "Click to change hero"
		_style_ready(Color("2f4a2a"), Color("e8f5df"), S.READY_BORDER)
	else:
		_ready_btn.text = "Lock in"
		_ready_sub.text = "Then wait for the party" if cls >= 0 else "Pick a hero first"
		_style_ready(S.GOLD, S.DARK_TEXT, S.GOLD)
	_ready_btn.disabled = cls < 0
	if cls < 0:
		_ready_btn.add_theme_stylebox_override("disabled", S.box(Color("241a12"), Color("4d3b2a"), 2, 5, 8))
		_ready_btn.add_theme_color_override("font_disabled_color", Color("6f5f4a"))
		_ready_sub.add_theme_color_override("font_color", Color("8c7a60"))
	_update_stage(order)


func set_xp_mode(mode: int) -> void:
	_xp_btn.select(mode)


## Local player first (front pedestal), then everyone else by peer id.
func _order() -> Array:
	var ids := _state.keys()
	ids.sort()
	if _me in ids:
		ids.erase(_me)
		ids.push_front(_me)
	return ids.slice(0, MAX_PLAYERS)


# ---------------------------------------------------------------- 3D stage

func _update_stage(order: Array) -> void:
	var arena: Node = main.arena
	for i in MAX_PLAYERS:
		var slot: Dictionary = _slots.get(i, {})
		var want_peer: int = order[i] if i < order.size() else -1
		var p: Dictionary = _state.get(want_peer, {})
		var cls: int = p.get("cls", -1)
		var ready: bool = p.get("ready", false)
		var base: Vector3 = arena.HERO_PEDESTALS[i] + Vector3(0, arena.PEDESTAL_H, 0)
		if slot.is_empty() or not is_instance_valid(slot.get("label")):
			slot = {"peer": -2, "cls": -2, "ready": false}
			var label := Label3D.new()
			label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
			label.font = S.cinzel(false)
			label.font_size = 30
			label.pixel_size = 0.006
			label.outline_size = 10
			label.outline_modulate = Color(0, 0, 0, 0.85)
			label.position = base + Vector3(0, 3.05 if i == 0 else 2.8, 0)
			arena.add_child(label)
			slot.label = label
			var q := Label3D.new()
			q.billboard = BaseMaterial3D.BILLBOARD_ENABLED
			q.font = S.cinzel()
			q.font_size = 110
			q.pixel_size = 0.008
			q.modulate = Color("9c8866")
			q.text = "?"
			q.position = base + Vector3(0, 1.0, 0)
			arena.add_child(q)
			slot.question = q
			var light := OmniLight3D.new()
			light.light_color = Color(1.0, 0.72, 0.38)
			light.omni_range = 3.2
			light.position = base + Vector3(0, 0.4, 0.6)
			arena.add_child(light)
			slot.light = light
			_slots[i] = slot
		if slot.cls != cls or slot.peer != want_peer:
			if slot.has("node") and is_instance_valid(slot.node):
				slot.node.queue_free()
			slot.erase("node")
			if want_peer >= 0 and cls >= 0:
				var model: Node3D = PLAYER_SCRIPT.make_model(cls)
				model.position = base
				model.scale = Vector3.ONE * (1.12 if i == 0 else 1.0)
				arena.add_child(model)
				slot.node = model
				_play(model, &"Idle", true)
			slot.cls = cls
			slot.peer = want_peer
			slot.ready = false
		if ready and not slot.ready and slot.has("node"):
			_play(slot.node, &"Cheer", false)
		slot.ready = ready
		slot.question.visible = want_peer >= 0 and cls < 0
		slot.light.light_energy = 2.4 if ready else (0.7 if want_peer >= 0 else 0.0)
		if want_peer < 0:
			slot.label.text = ""
		else:
			var cname: String = PLAYER_SCRIPT.CLASSES[cls].name if cls >= 0 else "Choosing…"
			slot.label.text = "%s\n%s%s" % [p.name, cname, "  ·  Ready" if ready else ""]
			slot.label.modulate = S.READY if ready else S.TEXT


func _play(model: Node3D, anim_name: StringName, loop: bool) -> void:
	var anim: AnimationPlayer = model.find_child("AnimationPlayer", true, false)
	if anim == null:
		return
	if anim.has_animation(&"Idle"):
		anim.get_animation(&"Idle").loop_mode = Animation.LOOP_LINEAR
	if anim.has_animation(anim_name):
		anim.play(anim_name, 0.2)
		if not loop:
			anim.queue(&"Idle")
	# Different pedestals breathe out of step.
	anim.seek(randf() * 0.8, true) if loop else null


# ---------------------------------------------------------------- UI

func _build_ui() -> void:
	ui = Control.new()
	ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ui.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.visible = false
	# Header.
	var head_bg := ColorRect.new()
	head_bg.color = Color(0.04, 0.027, 0.02, 0.85)
	head_bg.position = Vector2.ZERO
	head_bg.size = Vector2(1600, 64)
	head_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.add_child(head_bg)
	var head := HBoxContainer.new()
	head.position = Vector2(24, 12)
	head.add_theme_constant_override("separation", 16)
	ui.add_child(head)
	_mode_label = S.label(head, "Campaign", S.cinzel(), 22, S.GOLD)
	S.label(head, "Lobby", S.sans(), 16, S.MUTED).size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_addr_label = S.label(head, "", S.cinzel(false), 19)
	_addr_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_copy_btn = S.button(head, "Copy address", false, 14, 36)
	_copy_btn.pressed.connect(func() -> void:
		DisplayServer.clipboard_set(_addr_label.text.get_slice(" ", 0))
		_copy_btn.text = "Copied")
	var leave := S.button(ui, "Leave lobby", false, 16, 40)
	leave.position = Vector2(1430, 12)
	leave.pressed.connect(func() -> void: leave_requested.emit())
	# Phase title.
	_phase_title = S.label(ui, "Choose your hero", S.cinzel(), 32)
	_phase_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_phase_title.position = Vector2(380, 74)
	_phase_title.size = Vector2(840, 44)
	_phase_title.add_theme_color_override("font_shadow_color", Color.BLACK)
	_phase_sub = S.label(ui, "", S.fell(), 19, Color("e2cfa6"))
	_phase_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_phase_sub.position = Vector2(380, 118)
	_phase_sub.size = Vector2(840, 28)
	_phase_sub.add_theme_color_override("font_shadow_color", Color.BLACK)
	# Party panel (left).
	var party := S.panel(ui)
	party.position = Vector2(20, 84)
	party.custom_minimum_size = Vector2(330, 0)
	var pv := VBoxContainer.new()
	pv.add_theme_constant_override("separation", 6)
	party.add_child(pv)
	var ph := HBoxContainer.new()
	pv.add_child(ph)
	var pt := S.label(ph, "Party", S.cinzel(), 18)
	pt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_party_count = S.label(ph, "", S.sans(), 15, S.MUTED)
	_party_rows = VBoxContainer.new()
	_party_rows.add_theme_constant_override("separation", 4)
	pv.add_child(_party_rows)
	_xp_row = HBoxContainer.new()
	_xp_row.add_theme_constant_override("separation", 8)
	pv.add_child(_xp_row)
	S.label(_xp_row, "XP split", S.sans(), 15, S.MUTED).size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_xp_btn = OptionButton.new()
	_xp_btn.add_item("Damage-weighted", 0)
	_xp_btn.add_item("Shared (full to all)", 1)
	_xp_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_xp_btn.item_selected.connect(func(i: int) -> void: xp_mode_requested.emit(i))
	_xp_row.add_child(_xp_btn)
	# Your hero (right).
	var hero := S.panel(ui)
	hero.position = Vector2(1250, 84)
	hero.custom_minimum_size = Vector2(330, 0)
	var hv := VBoxContainer.new()
	hv.add_theme_constant_override("separation", 8)
	hero.add_child(hv)
	S.label(hv, "YOUR HERO", S.sans(true), 13, S.MUTED)
	_hero_name = S.label(hv, "", S.cinzel(), 32)
	_hero_role = S.label(hv, "", S.fell(), 19, Color("d8c7a3"))
	_hero_line = S.label(hv, "", S.sans(), 16, Color("cdbd9c"))
	_hero_line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hero_line.custom_minimum_size = Vector2(296, 0)
	_hero_ability = S.label(hv, "", S.sans(true), 15)
	_hero_ability.add_theme_stylebox_override("normal", S.box(Color("1f1610"), Color("1f1610"), 0, 4, 8))
	_spy_box = VBoxContainer.new()
	_spy_box.add_theme_constant_override("separation", 6)
	hv.add_child(_spy_box)
	var sep := ColorRect.new()
	sep.color = S.PANEL_BORDER
	sep.custom_minimum_size = Vector2(0, 1)
	_spy_box.add_child(sep)
	S.label(_spy_box, "One of you is the spy", S.cinzel(), 18, S.SPY)
	for t in ["Roles are dealt in secret when the run loads.", "The spy wins if every hero falls first.",
			"Death sticks: revive at shrines or with relics.", "The spy's sabotage tools come in a later build."]:
		S.fact(_spy_box, t, S.SPY, 15)
	# Bottom bar: hero cards and Lock in.
	var bottom_bg := ColorRect.new()
	bottom_bg.color = Color(0.04, 0.027, 0.02, 0.9)
	bottom_bg.position = Vector2(0, 740)
	bottom_bg.size = Vector2(1600, 160)
	bottom_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.add_child(bottom_bg)
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 12)
	bar.position = Vector2(800 - (5 * 152 + 4 * 12 + 24 + 230) / 2.0, 768)
	ui.add_child(bar)
	for i in PLAYER_SCRIPT.CLASSES.size():
		_cards.append(_hero_card(bar, i))
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(12, 0)
	bar.add_child(spacer)
	_ready_btn = S.button(bar, "Lock in", true, 28, 108)
	_ready_btn.custom_minimum_size.x = 230
	_ready_btn.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_ready_btn.vertical_icon_alignment = VERTICAL_ALIGNMENT_TOP
	_ready_btn.pressed.connect(func() -> void:
		var mine: Dictionary = _state.get(_me, {})
		ready_requested.emit(not mine.get("ready", false)))
	_ready_sub = S.label(_ready_btn, "", S.sans(), 14, S.DARK_TEXT)
	_ready_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_ready_sub.position = Vector2(0, 74)
	_ready_sub.size = Vector2(230, 20)
	_ready_sub.mouse_filter = Control.MOUSE_FILTER_IGNORE


func _style_ready(bg: Color, fg: Color, border: Color) -> void:
	for k in ["normal", "hover", "pressed", "focus"]:
		_ready_btn.add_theme_stylebox_override(k, S.box(bg.lightened(0.08) if k == "hover" else bg, border, 2, 5, 8))
	for k in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		_ready_btn.add_theme_color_override(k, fg)
	_ready_sub.add_theme_color_override("font_color", fg)


func _hero_card(parent: Node, i: int) -> Button:
	var h: Dictionary = S.HEROES[i]
	var b := Button.new()
	b.custom_minimum_size = Vector2(152, 108)
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_stylebox_override("hover", S.box(Color("2a1e15"), S.GOLD_LIGHT, 2, 5, 6))
	b.add_theme_stylebox_override("pressed", S.box(Color("2e2116"), S.GOLD, 2, 5, 6))
	b.tooltip_text = PLAYER_SCRIPT.CLASSES[i].desc
	b.pressed.connect(func() -> void: pick_requested.emit(i))
	var v := VBoxContainer.new()
	v.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_theme_constant_override("separation", 2)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(v)
	var badge := _initial_badge(v, PLAYER_SCRIPT.CLASSES[i].name[0], h.color, h.color2, 40)
	badge.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var n := S.label(v, PLAYER_SCRIPT.CLASSES[i].name, S.cinzel(), 17)
	n.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var r := S.label(v, h.role, S.sans(), 14, S.MUTED)
	r.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	for c in v.get_children():
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(b)
	return b


## Round badge with a class initial (party rows, hero cards).
func _initial_badge(parent: Node, letter: String, ring: Color, text_color: Color, d: float) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(d, d)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var font := S.cinzel()
	c.draw.connect(func() -> void:
		var mid := Vector2(d, d) / 2.0
		c.draw_circle(mid, d / 2.0, Color("1f1610"))
		c.draw_arc(mid, d / 2.0 - 1.0, 0, TAU, 32, ring, 2.0, true)
		var fs := int(d * 0.45)
		var w := font.get_string_size(letter, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		c.draw_string(font, Vector2(mid.x - w / 2.0, mid.y + fs * 0.36), letter, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, text_color))
	parent.add_child(c)
	return c


func _party_row(id: int, p: Dictionary) -> void:
	var row := PanelContainer.new()
	row.add_theme_stylebox_override("panel", S.box(Color(0.886, 0.72, 0.4, 0.12) if id == _me else Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0, 4, 8))
	_party_rows.add_child(row)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 12)
	row.add_child(h)
	var cls: int = p.cls
	var hero: Dictionary = S.HEROES[cls] if cls >= 0 else {"color": Color("5a4a38"), "color2": S.DIM}
	_initial_badge(h, PLAYER_SCRIPT.CLASSES[cls].name[0] if cls >= 0 else "?", hero.color, hero.color2, 40)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 0)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(v)
	var nh := HBoxContainer.new()
	nh.add_theme_constant_override("separation", 6)
	v.add_child(nh)
	S.label(nh, p.name + ("  (you)" if id == _me else ""), S.sans(true), 17)
	if id == 1:
		var tag := S.label(nh, "HOST", S.sans(true), 11, S.GOLD)
		tag.add_theme_stylebox_override("normal", S.box(Color(0, 0, 0, 0), Color("8a6f4a"), 1, 3, 4))
		tag.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	S.label(v, PLAYER_SCRIPT.CLASSES[cls].name if cls >= 0 else "Choosing a hero…", S.sans(), 14, S.MUTED)
	var status := "Ready" if p.ready else ("Picked" if cls >= 0 else "Choosing")
	var st := S.label(h, status, S.sans(true), 14, S.READY if p.ready else (Color("e2cfa6") if cls >= 0 else S.DIM))
	st.size_flags_vertical = Control.SIZE_SHRINK_CENTER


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
	var col := VBoxContainer.new()
	col.position = Vector2(330, 90)
	col.custom_minimum_size = Vector2(940, 0)
	col.add_theme_constant_override("separation", 18)
	loading.add_child(col)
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
	_load_bar.custom_minimum_size = Vector2(940, 8)
	_load_bar.add_theme_stylebox_override("background", S.box(Color("2a1f17"), Color("2a1f17"), 0, 4, 0))
	_load_bar.add_theme_stylebox_override("fill", S.box(S.GOLD, S.GOLD, 0, 4, 0))
	col.add_child(_load_bar)
	_load_tip = S.label(col, "", S.fell(), 19, Color("c9b48c"))
	_load_tip.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER


## Every peer: the loading screen. role: "hero" | "spy" | "" (campaign / practice: no role).
func show_loading(mode: String, role: String, cls: int) -> void:
	var spy := role == "spy"
	var accent := Color("e8705e") if spy else S.GOLD_LIGHT
	_load_card.add_theme_stylebox_override("panel", S.box(Color(0.063, 0.043, 0.031, 0.9), Color("8e2a24") if spy else Color("5a4530"), 1, 8, 30))
	_load_title.add_theme_color_override("font_color", accent)
	_load_preview.show_character(maxi(cls, 0))
	var goals: Array = []
	var route: Array = ["Region I", "Region II", "Region III", "Final boss"]
	match mode:
		"spy":
			_load_eyebrow.text = "YOUR ROLE  ·  ONLY YOU CAN SEE THIS"
			if spy:
				_load_title.text = "The Demon King's Spy"
				_load_body.text = "Make sure the party never reaches the throne. Sabotage them without getting caught."
				goals = ["Win if every hero falls before the boss does", "Your sabotage tools arrive in a later build", "For now: play your hero and stay hidden"]
			else:
				_load_title.text = "Hero of the Party"
				_load_body.text = "Reach the castle and defeat the boss. One of your party serves the Demon King."
				goals = ["Win by defeating the final boss", "Revive allies at shrines or with relics", "Watch who leads you into trouble"]
			_load_tip.text = "Tip: the spy looks like any other hero. Trust carefully."
		"practice":
			_load_eyebrow.text = "PRACTICE ROOM"
			_load_title.text = "To the training hall"
			_load_body.text = "Endless skeleton waves for trying heroes and builds."
			goals = ["Waves grow every round", "Esc brings everyone back to the lobby"]
			route = ["Wave 1", "Wave 2", "Wave 3", "…"]
			_load_tip.text = "Tip: Tab opens the stat graph."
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


func _process(delta: float) -> void:
	if loading.visible:
		_load_t += delta
		_load_bar.value = clampf(_load_t / LOAD_TIME, 0.0, 1.0) * 100.0
