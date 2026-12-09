extends Node3D
## Spins its node around the vertical axis (stun stars).

@export var turns_per_second := 0.8


func _process(delta: float) -> void:
	if visible:
		rotate_y(TAU * turns_per_second * delta)
