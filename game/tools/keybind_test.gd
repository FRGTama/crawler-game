extends SceneTree
## Exercises remapping through the settings panel and persists only an isolated test config.

const TEST_CONFIG := "res://.godot/keybind-test.cfg"
var failures := 0
var settings
var inputs


func _initialize() -> void:
	_run.call_deferred()


func check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ") + message)
	if not ok:
		failures += 1


func key(code: Key) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.keycode = code
	event.pressed = true
	root.push_input(event, true)
	event = event.duplicate()
	event.pressed = false
	root.push_input(event, true)
	await process_frame


func _run() -> void:
	root.size = Vector2i(960, 600)
	change_scene_to_file("res://scenes/main.tscn")
	await process_frame
	await process_frame
	inputs = root.get_node("Inputs")
	var original: Dictionary = inputs.bindings.duplicate(true)
	inputs.bindings = inputs.defaults()
	inputs._apply()
	check(inputs.LABELS.keys().all(func(action: String) -> bool: return InputMap.action_get_events(action).size() == 1),
		"every action has exactly one default binding")
	var menu = current_scene._main_menu
	settings = menu._settings
	var buttons: Array = menu.find_children("*", "Button", true, false)
	for button in buttons:
		if button.text.strip_edges() == "Settings":
			button.pressed.emit()
	check(settings.visible and settings._buttons.size() == inputs.LABELS.size(), "Settings opens every gameplay binding")
	settings._buttons.interact.pressed.emit()
	await key(KEY_H)
	check(settings._draft.interact == KEY_H and inputs.bindings.interact == KEY_E, "rebinding is staged before Apply")
	settings._buttons.map.pressed.emit()
	await key(KEY_H)
	check(settings._draft.map == KEY_M and not settings._listening.is_empty(), "duplicate bindings show a conflict and preserve the old value")
	await key(KEY_ESCAPE)
	check(settings.visible and settings._listening.is_empty(), "Esc cancels capture and leaves Settings open")
	settings._buttons.map.pressed.emit()
	await key(KEY_G)
	settings._buttons.attack.pressed.emit()
	await key(KEY_P)
	settings._buttons.dodge.pressed.emit()
	await key(KEY_BACKSPACE)
	check(settings._draft.dodge == 0, "Backspace clears a binding")
	settings._buttons.ability.pressed.emit()
	var mouse := InputEventMouseButton.new()
	mouse.button_index = MOUSE_BUTTON_XBUTTON1
	mouse.pressed = true
	root.push_input(mouse, true)
	mouse = mouse.duplicate()
	mouse.pressed = false
	root.push_input(mouse, true)
	await process_frame
	check(settings._draft.ability == -MOUSE_BUTTON_XBUTTON1, "mouse buttons can be bound")
	var draft: Dictionary = settings._draft.duplicate(true)
	check(inputs.save_bindings(draft, TEST_CONFIG) == OK, "bindings save successfully")
	inputs.bindings = inputs.defaults()
	inputs._apply()
	inputs.load_bindings(TEST_CONFIG)
	check(inputs.bindings == draft, "saved controls survive reload")
	var press := InputEventKey.new()
	press.physical_keycode = KEY_H
	press.pressed = true
	check(press.is_action_pressed("interact") and inputs.action_text("interact") == "H", "gameplay input and prompts use the saved binding")
	press.physical_keycode = KEY_E
	check(not press.is_action_pressed("interact"), "the former binding no longer triggers the action")
	settings.close()
	var main := current_scene
	root.get_node("Net").host_game("Keybind Test")
	await process_frame
	var player: Node3D = main.players.get_node("1")
	player.global_position = main.arena.war_table_pos + Vector3(0, 0, 2)
	await process_frame
	await key(KEY_E)
	check(not main._map_ui.visible, "the former Interact key does not open the War Table")
	await key(KEY_H)
	check(main._map_ui.visible and main._prompt.text.contains("[H]"), "the remapped Interact key opens the War Table and updates its prompt")
	await key(KEY_ESCAPE)
	main._leave()
	await process_frame
	await process_frame
	menu = current_scene._main_menu
	settings = menu._settings
	settings.close()
	settings.open()
	settings._buttons.interact.pressed.emit()
	await key(KEY_U)
	settings.close()
	check(inputs.bindings == draft, "Cancel discards pending changes")
	settings.open()
	for button in settings.find_children("*", "Button", true, false):
		if button.text == "Restore Defaults":
			button.pressed.emit()
	check(settings._draft == inputs.defaults() and inputs.bindings == draft, "Restore Defaults waits for Apply")
	settings.close()
	if DisplayServer.get_name() != "headless":
		settings.open()
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(ProjectSettings.globalize_path("res://.godot/keybind-settings.png"))
	inputs.bindings = original
	inputs._apply()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TEST_CONFIG))
	print("Keybinds finished with %d failures" % failures)
	quit(1 if failures else 0)
