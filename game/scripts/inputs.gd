extends Node
## Registers input actions in code so the project file stays readable.
## Move: WASD / arrows. Attack: left mouse / J. Dodge: Space / Shift. Interact: E. Ability: right mouse / K (Knight: hold to block, Mage: hold to charge). Stat graph: Tab.

const KEYS := {
	"move_up": [KEY_W, KEY_UP],
	"move_down": [KEY_S, KEY_DOWN],
	"move_left": [KEY_A, KEY_LEFT],
	"move_right": [KEY_D, KEY_RIGHT],
	"attack": [KEY_J],
	"dodge": [KEY_SPACE, KEY_SHIFT],
	"interact": [KEY_E],
	"ability": [KEY_K],
	"stat_graph": [KEY_TAB],
}


func _ready() -> void:
	for action: String in KEYS:
		if not InputMap.has_action(action):
			InputMap.add_action(action)
		for key: Key in KEYS[action]:
			var ev := InputEventKey.new()
			ev.physical_keycode = key
			InputMap.action_add_event(action, ev)
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	InputMap.action_add_event("attack", click)
	var right := InputEventMouseButton.new()
	right.button_index = MOUSE_BUTTON_RIGHT
	InputMap.action_add_event("ability", right)
