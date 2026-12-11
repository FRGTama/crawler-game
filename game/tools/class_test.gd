extends SceneTree
## Headless check of every class's attack and ability. Usage:
## godot --headless -s res://tools/class_test.gd -- --class=N [--upgrade]

var main: Node
var me: Node
var log_lines: Array = []


func _initialize() -> void:
	_run.call_deferred()


func _p(s: String) -> void:
	print("[test] ", s)


func _wait(t: float) -> void:
	await create_timer(t).timeout


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var c := 0
	for a in args:
		if a.begins_with("--class="):
			c = int(a.get_slice("=", 1))
	var net = root.get_node("Net")
	net.local_character = c
	change_scene_to_file("res://scenes/main.tscn")
	await _wait(0.5)
	main = current_scene
	net.host_game("Host")
	await _wait(0.3)
	main._start_practice()
	await _wait(1.5)
	me = main.players.get_node("1")
	_p("class %s spawned, mana %.0f/%.0f" % [me.CLASSES[me.cls()].name, me.mana, me.max_mana])
	if "--upgrade" in args:
		var passed := await _check_upgrade()
		quit(0 if passed else 1)
		return
	# Stop enemies moving for a deterministic setup: put them in a row in front of the player.
	var es: Array = main.enemies.get_children()
	_p("enemies: %d" % es.size())
	me.global_position = Vector3(0, 0, 0)
	me.rotation.y = 0.0  # facing +Z
	for i in es.size():
		es[i].global_position = Vector3(-1.5 + 1.0 * (i % 4), 0, 1.6 + 1.2 * (i / 4))
		es[i]._lock_t = 3.0
		es[i].max_hp = 5000
		es[i].hp = 5000
	me.aim_override = Vector3(0, 0, 6)
	await _wait(0.1)
	var hp0 := _enemy_hp()
	match c:
		0:
			# Knight: attack, then parry test.
			me._attack()
			await _wait(0.7)
			_p("knight slash dealt %d" % (hp0 - _enemy_hp()))
			# block raised just now, hit lands -> parry
			Input.action_press("ability")
			await _wait(0.05)
			var e = es[0]
			me.receive_damage.rpc_id(1, 10, e.global_position, String(e.name))
			await _wait(0.1)
			_p("parry: enemy stunned=%s lock=%.1f hp=%d" % [e.stunned, e._lock_t, me.hp])
			await _wait(0.6)
			var hp_before: int = me.hp
			var mana_before: float = me.mana
			me.receive_damage.rpc_id(1, 20, es[1].global_position, String(es[1].name))
			await _wait(0.05)
			_p("normal block: hp %d -> %d (20 dmg), mana %.1f -> %.1f, enemy1 stunned=%s" % [hp_before, me.hp, mana_before, me.mana, es[1].stunned])
			Input.action_release("ability")
			await _wait(5.5)
			_p("after 5.5 s: enemy stunned=%s" % e.stunned)
		1:
			for step in 3:
				var h := _enemy_hp()
				me.rotation.y = 0.0
				me._attack()
				await _wait(1.5)
				_p("barbarian combo step %d dealt %d (combo next=%d)" % [step, h - _enemy_hp(), me._combo])
			await _wait(1.0)
			var h2 := _enemy_hp()
			me.mana = 100
			me._use_ability()
			_p("whirl fx=%d mana=%.0f" % [me.fx_state, me.mana])
			await _wait(2.3)
			_p("whirlwind dealt %d, fx=%d" % [h2 - _enemy_hp(), me.fx_state])
		2:
			me._attack()
			await _wait(1.0)
			_p("missile dealt %d" % (hp0 - _enemy_hp()))
			# early release
			Input.action_press("ability")
			await _wait(0.4)
			_p("charging fx=%d" % me.fx_state)
			Input.action_release("ability")
			await _wait(0.1)
			_p("early release: fx=%d mana=%.1f cd=%.1f" % [me.fx_state, me.mana, me._ability_cd])
			await _wait(2.6)
			me.mana = 100
			var h := _enemy_hp()
			Input.action_press("ability")
			await _wait(1.2)
			_p("held 1.2 s: fx=%d (2 = charged)" % me.fx_state)
			Input.action_release("ability")
			await _wait(1.2)
			_p("big missile: mana=%.1f dealt %d" % [me.mana, h - _enemy_hp()])
		3:
			me._attack()
			await _wait(0.5)
			_p("rogue slash dealt %d, cd %.2f" % [hp0 - _enemy_hp(), 0.32])
			await _wait(0.3)
			var h := _enemy_hp()
			me.rotation.y = 0.0
			var p0: Vector3 = me.global_position
			me._use_ability()
			await _wait(0.1)
			_p("dashing: mask=%d fx=%d" % [me.collision_mask, me.fx_state])
			var hb: int = me.hp
			me.receive_damage.rpc_id(1, 30, es[0].global_position, String(es[0].name))
			await _wait(0.4)
			_p("dash moved %.1f m, dealt %d, hp during dash %d->%d, mask=%d" % [p0.distance_to(me.global_position), h - _enemy_hp(), hb, me.hp, me.collision_mask])
		4:
			me._attack()
			await _wait(1.0)
			_p("arrow dealt %d" % (hp0 - _enemy_hp()))
			await _wait(0.5)
			var h := _enemy_hp()
			me._use_ability()
			await _wait(0.2)
			_p("volley: mana %.0f, attack cd %.2f" % [me.mana, me._attack_cd])
			await _wait(1.2)
			_p("volley dealt %d" % (h - _enemy_hp()))
	_p("done")
	quit()


func _check_upgrade() -> bool:
	var progress: Node = root.get_node("Progress")
	var hud: Control = main.ui_layer.get_node("AbilityHUD")
	var old_power: float = me.ability_power()
	var old_cost: float = me._block_mana()
	var old_damage: float = me._block_damage_taken()
	progress.add_xp(progress.xp_to_next(progress.level))
	await _wait(0.1)
	var visible_choice: bool = main.loot.is_ui_open()
	if visible_choice:
		main.loot.card_ui().pick(0)
	var upgrade_offered: bool = hud.visible and hud._slots.all(func(slot: Control) -> bool: return slot._upgrade.visible) and progress.ability_points == 1
	hud._slots[1]._upgrade.pressed.emit()
	await _wait(0.1)
	var spent: bool = progress.skill_rank(&"ability") == 1 and progress.ability_points == 0 and not hud._slots[1]._upgrade.visible
	var improved := false
	match me.cls():
		me.Cls.KNIGHT:
			improved = me._block_mana() < old_cost and me._block_damage_taken() < old_damage
		me.Cls.MAGE:
			me.fx_state = me.Fx.CHARGED
			me._tick_charge(0.0, false, false)
			improved = me._ability_cd < me.BIG_MISSILE_COOLDOWN and me._ability_cd > 0.0
		_:
			me._lock_t = 0.0
			me._ability_cd = 0.0
			me._use_ability()
			var base: float = [0.0, me.WHIRL_COOLDOWN, 0.0, me.DASH_COOLDOWN, me.VOLLEY_COOLDOWN][me.cls()]
			improved = me._ability_cd < base and me._ability_cd > 0.0
	var ranked: bool = "Rank 1" in hud._slots[1]._key.text and me.ability_power() > old_power
	var passed := visible_choice and upgrade_offered and spent and improved and ranked
	_p("%s active ability upgrade (choice=%s, HUD=%s, spent=%s, stronger=%s, rank shown=%s)" % [
		"PASS" if passed else "FAIL", visible_choice, upgrade_offered, spent, improved, ranked])
	var old_attack: float = me.attack_power()
	progress.add_xp(progress.xp_to_next(progress.level) - progress.xp)
	await _wait(0.1)
	hud._slots[0]._upgrade.pressed.emit()
	await _wait(0.1)
	var independent: bool = (progress.skill_rank(&"attack") == 1 and progress.skill_rank(&"dodge") == 0
		and progress.skill_rank(&"ability") == 1 and progress.ability_points == 0 and hud._slots.size() == 2
		and me.attack_power() > old_attack)
	_p("%s attack and ability upgrade independently with Dodge hidden" % ("PASS" if independent else "FAIL"))
	return passed and independent


func _enemy_hp() -> int:
	var t := 0
	for e in main.enemies.get_children():
		t += e.hp
	return t
