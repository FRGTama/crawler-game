extends Node
## Default controls and locally saved keybinds. Positive codes are keys, negative codes are mouse buttons.

const SETTINGS_PATH := "user://keybinds.cfg"
const LABELS := {
	"move_up": "Move up", "move_down": "Move down", "move_left": "Move left", "move_right": "Move right",
	"attack": "Basic attack", "ability": "Champion ability", "dodge": "Dodge", "interact": "Interact / Consume",
	"character_menu": "Character menu", "map": "Map", "lights_out": "Lights Out", "demon_berserk": "Demon Berserk",
	"revive_relic": "Use revive relic", "vote_call": "Call retreat vote", "vote_yes": "Vote yes", "vote_no": "Vote no",
	"reward_1": "Choose reward 1", "reward_2": "Choose reward 2", "reward_3": "Choose reward 3", "debug": "Debug panel",
}

const KEYS := {
	"move_up": KEY_W,
	"move_down": KEY_S,
	"move_left": KEY_A,
	"move_right": KEY_D,
	"attack": -MOUSE_BUTTON_LEFT,
	"dodge": KEY_SPACE,
	"interact": KEY_E,
	"ability": -MOUSE_BUTTON_RIGHT,
	"character_menu": KEY_TAB,
	"map": KEY_M,
	"lights_out": KEY_Q,
	"demon_berserk": KEY_R,
	"revive_relic": KEY_F,
	"vote_call": KEY_V,
	"vote_yes": KEY_F1,
	"vote_no": KEY_F2,
	"reward_1": KEY_1,
	"reward_2": KEY_2,
	"reward_3": KEY_3,
	"debug": KEY_F3,
}

var bindings := {}


func _ready() -> void:
	load_bindings()


func load_bindings(path := SETTINGS_PATH) -> void:
	bindings = defaults()
	var config := ConfigFile.new()
	if config.load(path) == OK:
		for action: String in KEYS:
			var saved: Variant = config.get_value("keybinds", action, null)
			if saved is Array:
				var previous: Array = saved.filter(func(code: Variant) -> bool: return code is int and code != 0)
				saved = 0 if previous.is_empty() else previous[0]
			if saved is int and saved != KEY_ESCAPE and (saved >= 0 or -saved in [1, 2, 3, 4, 5, 6, 7, 8, 9]):
				bindings[action] = saved
	_apply()


func defaults() -> Dictionary:
	return KEYS.duplicate()


func save_bindings(value: Dictionary, path := SETTINGS_PATH) -> Error:
	var config := ConfigFile.new()
	for action: String in KEYS:
		config.set_value("keybinds", action, value[action])
	var error := config.save(path)
	if error == OK:
		bindings = value.duplicate(true)
		_apply()
	return error


func _apply() -> void:
	for action: String in KEYS:
		if not InputMap.has_action(action):
			InputMap.add_action(action)
		InputMap.action_erase_events(action)
		var code: int = bindings[action]
		if code == 0:
			continue
		var event: InputEvent
		if code < 0:
			var mouse := InputEventMouseButton.new()
			mouse.button_index = -code
			event = mouse
		else:
			var key := InputEventKey.new()
			key.physical_keycode = code
			event = key
		InputMap.action_add_event(action, event)


func binding_text(code: int) -> String:
	if code == 0:
		return "Unbound"
	if code < 0:
		return {1: "LMB", 2: "RMB", 3: "MMB", 4: "Wheel Up", 5: "Wheel Down", 6: "Wheel Left", 7: "Wheel Right",
			8: "Mouse 4", 9: "Mouse 5"}.get(-code, "Mouse %d" % -code)
	return OS.get_keycode_string(code)


func action_text(action: String) -> String:
	return binding_text(bindings[action])
