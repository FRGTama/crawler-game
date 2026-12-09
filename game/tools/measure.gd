extends SceneTree
# Samples a weapon tip's angle around the character over an animation.

func _init() -> void:
	run.call_deferred()


func run() -> void:
	await process_frame
	var jobs := [
		["Barbarian", "2H_Axe", "2H_Melee_Attack_Slice"],
		["Barbarian", "2H_Axe", "2H_Melee_Attack_Chop"],
		["Barbarian", "2H_Axe", "2H_Melee_Attack_Spin"],
		["Barbarian", "2H_Axe", "2H_Melee_Attack_Spinning"],
		["Rogue", "Knife", "1H_Melee_Attack_Slice_Horizontal"],
		["Rogue", "Knife", "1H_Melee_Attack_Stab"],
		["Rogue", "Knife", "Dualwield_Melee_Attack_Slice"],
		["Rogue_Hooded", "2H_Crossbow", "2H_Ranged_Shoot"],
		["Mage", "1H_Wand", "Spellcast_Shoot"],
		["Mage", "1H_Wand", "Spellcasting"],
	]
	for j in jobs:
		var m: Node3D = load("res://assets/kaykit/characters/%s.glb" % j[0]).instantiate()
		root.add_child(m)
		var ap: AnimationPlayer = m.find_child("AnimationPlayer", true, false)
		var w: MeshInstance3D = m.find_child(j[1], true, false)
		var a := ap.get_animation(j[2])
		var out := "%s %s len=%.2f :" % [j[0], j[2], a.length]
		ap.play(j[2])
		var t := 0.0
		while t <= a.length + 0.001:
			ap.seek(t, true)
			var sk: Skeleton3D = m.find_child("Skeleton3D", true, false)
			if sk: sk.force_update_all_bone_transforms()
			for ba in m.find_children("*", "BoneAttachment3D", true, false): ba.on_skeleton_update()
			var box := w.get_aabb()
			var tip := w.global_transform * (box.position + Vector3(box.size.x * 0.5, box.size.y, box.size.z * 0.5))
			var hand := w.global_transform * (box.position + Vector3(box.size.x * 0.5, 0, box.size.z * 0.5))
			out += " [%.2f %d %.1f %.1f]" % [t, int(rad_to_deg(atan2(tip.x, tip.z))), Vector2(tip.x, tip.z).length(), tip.y]
			t += 0.05
		print(out)
		m.queue_free()
	quit()
