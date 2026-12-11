extends Node
## Downed state, reviving, skeletons, revive shrines (child "Revive" of Main). Campaign levels only:
## the practice room keeps the 3 s respawn (player.gd _die) and the tavern has no damage.
##
## At 0 HP in a level a player is downed (player.gd down_state, replicated): lies on the floor with a
## countdown, can't act, enemies ignore them (hp stays 0) and is_dead() is true. Ways back up:
##   - a living teammate within REVIVE_RANGE holds E for REVIVE_HOLD s (within REVIVE_WINDOW): REVIVE_HP
##   - after REVIVE_WINDOW the body becomes a skeleton; then only:
##       the sacrificial altar (one "reviveshrine" area per level, altar.gd): a living player inside the
##       altar's circle presses E, picks a fallen teammate and sacrifices SHRINE_HP_COST of their own max HP.
##       Refused if it would take them to 0 HP. If they can't afford it alone, every living player in the
##       circle shares it: each gives SHRINE_HP_COST / n of their own max HP (each must survive their share).
##       The fallen player gets up in front of the altar with SHRINE_HP and SHRINE_INVULN s of invulnerability,
##       and the altar pulses (altar.gd pulse) on every peer.
##       the next level (new player nodes are spawned for every site / the map)
##   - a Phoenix Feather (Progress.has_revive_relic): E on a skeleton, F on a downed teammate: FEATHER_HP.
##     If you are down and every teammate is too (or you are solo), your feather raises you after
##     FEATHER_AUTO_DELAY s.
## Every player down (no feather pending) for WIPE_DELAY s: "The party has fallen", back to the map.
##
## Multiplayer: the reviver asks the host (request_revive), the host validates the replicated positions and
## states, then tells the downed player's owner to stand up (player.gd stand_up; the owner sets its own hp)
## and the reviver's owner to pay (each payer's owner takes its own HP) or spend the feather. Max HP is owner-side,
## so every owner reports it to the host, which shares the table with everyone (max_hps; prompts and checks).
##
## Contract:
##   prompt(me) -> String, interact(me)     interaction (Main shows the prompt and calls interact on E)
##   host_tick()                            host, every physics frame in a level (party wipe check etc.)
##   reset(), sync_to(peer_id)
## Tests: advance_hold(me, delta, held), use_feather(me, target), open_shrine(me), shrine_raise(me, id),
## sacrifice_plan(me, altar), last_refusal, pulses, revive_window (or `-- --revive-window=N` on the host).

const REVIVE_WINDOW := 120.0   # seconds a downed player can be revived before becoming a skeleton
const REVIVE_RANGE := 2.0      # reviver within this many metres of the body (also the red ring radius)
const REVIVE_HOLD := 3.0       # seconds of holding E
const REVIVE_HP := 0.35        # share of max HP after a teammate revive
const SHRINE_RANGE := 2.5      # reviver within this of the altar (arena.shrine_pos; altar.gd's floor circle)
const SHRINE_HP_COST := 0.4    # the sacrifice: this share of the reviver's max HP (split when shared)
const SHRINE_HP := 0.5         # raised at the altar with this share of max HP
const SHRINE_INVULN := 3.0     # s of invulnerability after rising at the altar
const SHRINE_RAISE_OFFSET := Vector3(0, 0, 1.6)  # the fallen stands here, relative to the altar (front +z)
const FEATHER_HP := 0.5
const FEATHER_AUTO_DELAY := 2.0  # solo / whole party down: your own feather raises you after this long
const WIPE_DELAY := 3.0        # everyone down this long: the party has fallen
const RANGE_SLACK := 1.5       # host check: replicated positions lag a little
const PENDING_MS := 1500       # host: a revived player is getting up; ignore more revives for them
const SHRINE_UI := "revive_shrine"  # main.ui_blockers key
const ALTAR := preload("res://scripts/altar.gd")
const FX := preload("res://scripts/combat_fx.gd")

enum Kind { HOLD, FEATHER, SHRINE }

var main: Node
var revive_window := REVIVE_WINDOW  # host decides and syncs it (tests shorten it)
var test_hold := false               # tests: act as if E were held
var max_hps := {}                    # every peer: peer id -> that player's max HP (owners report, host shares)
var last_refusal := ""               # why the last sacrifice was refused (local; tests and the picker)
var pulses := 0                      # altar pulses played on this peer (tests)
var _sent_max_hp := -1
# Local (this peer's player).
var _hold_t := 0.0
var _hold_target: Node3D = null
var _hold_hp := 0
var _feather_t := 0.0
var _shrine_ui: PanelContainer
var _shrine_list: VBoxContainer
var _shrine_info: Label
var _shrine_refresh := 0.0
var _shrine_sig := ""                # what the picker buttons show (rebuilt only when it changes)
# Host.
var _window_sent := false
var _wipe_t := 0.0
var _spy_auto_revive := false
var _spy_auto_peers: Array[int] = []
var _pending := {}                   # peer id -> Time msec until which that player is getting up
var _spent_revive := {}               # payer peer id -> short window for the owner to replicate the spend
var _last_state := {}                # peer id -> down_state seen last tick (announcements)


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--revive-window="):
			revive_window = maxf(1.0, float(a.get_slice("=", 1)))


func reset() -> void:
	_sent_max_hp = -1  # report again (new player nodes)
	last_refusal = ""
	_cancel_hold()
	_close_shrine()
	_feather_t = 0.0
	_window_sent = false
	_wipe_t = 0.0
	_spy_auto_revive = false
	_spy_auto_peers.clear()
	_pending.clear()
	_spent_revive.clear()
	_last_state.clear()


func sync_to(peer: int) -> void:
	_set_window.rpc_id(peer, revive_window)
	_set_max_hps.rpc_id(peer, max_hps)


## Owner -> host: my max HP (it lives on the owner only).
@rpc("any_peer", "call_local", "reliable")
func _report_max_hp(value: int) -> void:
	if not multiplayer.is_server():
		return
	var from := multiplayer.get_remote_sender_id()
	max_hps[1 if from == 0 else from] = maxi(1, value)
	_set_max_hps.rpc(max_hps)


## Host -> everyone: every player's max HP.
@rpc("authority", "call_remote", "reliable")
func _set_max_hps(table: Dictionary) -> void:
	max_hps = table


## `p`'s max HP as this peer knows it (own player: exact; others: the shared table).
func max_hp_of(p: Node3D) -> int:
	if p.is_multiplayer_authority():
		return p.max_hp
	return max_hps.get(p.name.to_int(), p.max_hp)


## Host -> everyone: how long a downed player can be revived (the owner counts it down).
@rpc("authority", "call_remote", "reliable")
func _set_window(seconds: float) -> void:
	revive_window = seconds


func _me() -> Node3D:
	if main == null:
		return null
	return main.players.get_node_or_null(str(multiplayer.get_unique_id()))


func _in_level() -> bool:
	return main != null and main.state == main.State.LEVEL


## Every fallen (downed or skeleton) player except `me`.
func fallen(me: Node3D = null) -> Array:
	return main.players.get_children().filter(func(p: Node) -> bool: return p != me and p.down_state != 0)


## Nearest fallen teammate within `r` of me (downed_only: skip skeletons).
func _fallen_near(me: Node3D, r: float, downed_only := false) -> Node3D:
	var best: Node3D = null
	var best_d := r
	for p in fallen(me):
		if downed_only and not p.is_downed():
			continue
		var d: float = _flat_dist(p.global_position, me.global_position)
		if d <= best_d:
			best_d = d
			best = p
	return best


func _flat_dist(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


## Revive shrine room whose altar `me` stands at, or -1.
func _shrine_at(me: Node3D) -> int:
	for i in main.arena.rooms_with_role("reviveshrine"):
		if _flat_dist(me.global_position, main.arena.shrine_pos(i)) <= SHRINE_RANGE:
			return i
	return -1


# ---------------------------------------------------------------- local: prompt, hold, feather

func _process(delta: float) -> void:
	if not _in_level():
		_cancel_hold()
		_close_shrine()
		return
	var me := _me()
	if me == null:
		return
	me.has_feather = Progress.has_revive_relic()
	if me.max_hp != _sent_max_hp:
		_sent_max_hp = me.max_hp
		_report_max_hp.rpc_id(1, me.max_hp)
	if me.is_dead():
		_cancel_hold()
		_close_shrine()
		_tick_feather_auto(me, delta)
		return
	_feather_t = 0.0
	var held: bool = test_hold or (Input.is_action_pressed("interact") and not main.ui_open)
	advance_hold(me, delta, held)
	if _shrine_ui != null and _shrine_ui.visible:
		_shrine_refresh -= delta
		if _shrine_at(me) < 0:
			_close_shrine()
		elif _shrine_refresh <= 0.0:
			_refresh_shrine(me)


## Advances (held) or cancels the hold-E revive on the nearest downed teammate. Moving out of range,
## releasing E, switching target or taking damage restarts it. Returns true when the request was sent.
func advance_hold(me: Node3D, delta: float, held: bool) -> bool:
	var target: Node3D = _fallen_near(me, REVIVE_RANGE, true) if held and not me.is_dead() else null
	if target != _hold_target or (target != null and me.hp < _hold_hp):
		_cancel_hold()
		_hold_target = target
	_hold_hp = me.hp
	if target == null:
		return false
	_hold_t += delta
	if _hold_t < REVIVE_HOLD:
		target.set_revive_progress(_hold_t / REVIVE_HOLD)
		return false
	_cancel_hold()
	request_revive.rpc_id(1, target.name.to_int(), Kind.HOLD, -1)
	return true


func _cancel_hold() -> void:
	if is_instance_valid(_hold_target):
		_hold_target.set_revive_progress(-1.0)
	_hold_target = null
	_hold_t = 0.0


## Hold progress 0..1 on `target` (0 when not reviving it).
func hold_progress(target: Node3D) -> float:
	return _hold_t / REVIVE_HOLD if target != null and target == _hold_target else 0.0


## Owner: downed with a feather and nobody left standing: the feather raises you after a moment.
func _can_auto_revive(me: Node3D) -> bool:
	if main.lobby_mode == "spy" and main.my_role != "spy":
		return _spy_auto_revive
	return fallen(me).size() >= main.players.get_child_count() - 1


func _tick_feather_auto(me: Node3D, delta: float) -> void:
	if not me.is_downed() or not Progress.has_revive_relic() or not _can_auto_revive(me):
		_feather_t = 0.0
		return
	_feather_t += delta
	if _feather_t < FEATHER_AUTO_DELAY:
		return
	_feather_t = 0.0
	var purified := Progress.has_purifying_heart()
	if Progress.use_revive_relic(purified):
		if purified:
			Progress.clear_curses()
		me.revive_self(FEATHER_HP)
		_feather_rose.rpc_id(1)


func prompt(me: Node3D) -> String:
	if not _in_level():
		return ""
	if me.is_dead():
		if me.is_skeleton():
			return "You are a skeleton: a sacrifice at the altar, a revive relic or the next level brings you back"
		if not me.is_downed():
			return "Fallen  ·  an altar sacrifice, a revive relic or the next level brings you back"
		if me.has_feather and _can_auto_revive(me):
			return "Downed  ·  your revive relic is activating..."
		return "Downed  %d:%02d  ·  a teammate can hold %s next to you to revive you" % [me.down_left / 60, me.down_left % 60, Inputs.action_text("interact")]
	var feather := Progress.has_revive_relic()
	var relic_name := "Purifying Heart" if Progress.has_purifying_heart() else "Phoenix Feather"
	var t := _fallen_near(me, REVIVE_RANGE)
	if t != null:
		var who: String = t.display_name
		if t.is_downed():
			var s := "[Hold %s]  Revive %s" % [Inputs.action_text("interact"), who]
			if t == _hold_target and _hold_t > 0.0:
				s = "Reviving %s  ·  %d%%" % [who, int(hold_progress(t) * 100.0)]
			if feather:
				s += "  ·  [%s] %s (instant)" % [Inputs.action_text("revive_relic"), relic_name]
			return s
		if feather:
			return "[%s]  %s: raise %s" % [Inputs.action_text("interact"), relic_name, who]
		if t.is_skeleton():
			return "%s is a skeleton: raise them with a sacrifice at the altar or a revive relic" % who
		return "%s has fallen  ·  use an altar sacrifice or revive relic" % who
	if Progress.has_purifying_heart() and Progress.has_curses():
		return "[%s]  Purifying Heart: cleanse your curses" % Inputs.action_text("revive_relic")
	var shrine := _shrine_at(me)
	if shrine >= 0:
		if fallen(me).is_empty():
			return "Sacrificial altar  ·  no fallen teammates"
		var plan := sacrifice_plan(me, main.arena.shrine_pos(shrine))
		if not plan.ok:
			return "[%s]  Sacrificial altar  ·  %s" % [Inputs.action_text("interact"), plan.why]
		return "[%s]  Sacrificial altar: %s to raise a fallen teammate" % [Inputs.action_text("interact"), _cost_text(plan)]
	return ""


func interact(me: Node3D) -> void:
	if not _in_level() or me == null or me.is_dead():
		return
	var t := _fallen_near(me, REVIVE_RANGE)
	if t != null:
		if not t.is_downed():
			use_feather(me, t)
		return  # downed: the revive is the hold (see _process)
	if _shrine_at(me) >= 0 and not fallen(me).is_empty():
		open_shrine(me)


## F: Phoenix Feather on the downed teammate you stand next to.
func _unhandled_input(event: InputEvent) -> void:
	if not event.is_action_pressed("revive_relic") or event.is_echo():
		return
	var me := _me()
	if not _in_level() or me == null or me.is_dead() or main.ui_open:
		return
	var t := _fallen_near(me, REVIVE_RANGE)
	if t != null and use_feather(me, t):
		get_viewport().set_input_as_handled()
	elif Progress.has_curses() and Progress.use_revive_relic(true):
		main.imposter.cleanse()
		get_viewport().set_input_as_handled()


## Asks the host to raise `target` with my Phoenix Feather. Returns false if I have none.
func use_feather(me: Node3D, target: Node3D) -> bool:
	if me.is_dead() or target == null or not Progress.has_revive_relic():
		return false
	request_revive.rpc_id(1, target.name.to_int(), Kind.FEATHER, -1)
	return true


# ---------------------------------------------------------------- revive shrine picker

func open_shrine(me: Node3D) -> void:
	if _shrine_ui == null:
		_build_shrine_ui()
	_shrine_sig = ""
	_shrine_ui.visible = true
	main.ui_blockers[SHRINE_UI] = true
	_refresh_shrine(me)


func _close_shrine() -> void:
	if _shrine_ui != null:
		_shrine_ui.visible = false
	if main != null:
		main.ui_blockers.erase(SHRINE_UI)


func is_shrine_open() -> bool:
	return _shrine_ui != null and _shrine_ui.visible


## Esc closes the picker before Main sees it (Esc must never reach anything else).
func _input(event: InputEvent) -> void:
	if is_shrine_open() and event.is_action_pressed("ui_cancel"):
		_close_shrine()
		get_viewport().set_input_as_handled()


func _build_shrine_ui() -> void:
	_shrine_ui = PanelContainer.new()
	_shrine_ui.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_shrine_ui.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_shrine_ui.grow_vertical = Control.GROW_DIRECTION_BOTH
	_shrine_ui.custom_minimum_size = Vector2(380, 0)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	_shrine_ui.add_child(box)
	var title := Label.new()
	title.text = "Sacrificial altar"
	title.add_theme_color_override("font_color", Color(1.0, 0.45, 0.4))
	title.add_theme_font_size_override("font_size", 24)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title)
	_shrine_info = Label.new()
	_shrine_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_shrine_info.custom_minimum_size = Vector2(360, 0)
	box.add_child(_shrine_info)
	_shrine_list = VBoxContainer.new()
	box.add_child(_shrine_list)
	var close := Button.new()
	close.text = "Close (Esc)"
	close.pressed.connect(_close_shrine)
	box.add_child(close)
	_shrine_ui.visible = false
	main.ui_layer.add_child(_shrine_ui)


## The picker: one button per fallen teammate, disabled when the sacrifice can't be paid (the reason shows).
func _refresh_shrine(me: Node3D) -> void:
	_shrine_refresh = 0.25
	var shrine := _shrine_at(me)
	var list := fallen(me)
	if list.is_empty() or shrine < 0:
		_close_shrine()
		return
	var plan := sacrifice_plan(me, main.arena.shrine_pos(shrine))
	if plan.ok:
		_shrine_info.text = "Your blood for their life: the fallen rises in front of the altar with %d%% HP." % int(SHRINE_HP * 100)
		if plan.payers.size() > 1:
			_shrine_info.text += "\nYou can't pay it alone: everyone in the circle gives %d%% of their HP." % roundi(plan.share * 100)
	else:
		_shrine_info.text = plan.why
	# Rebuild the buttons only when something changed (a rebuild under the mouse would eat the click).
	var sig := "%s:%d" % [plan.ok, plan.payers.size()]
	for p in list:
		sig += ",%s:%d" % [p.name, p.down_state]
	if sig == _shrine_sig:
		return
	_shrine_sig = sig
	for c in _shrine_list.get_children():
		c.queue_free()
	for p in list:
		var b := Button.new()
		b.text = "%s to raise %s (%s)" % [_cost_text(plan, true), p.display_name, "skeleton" if p.is_skeleton() else "downed"]
		b.disabled = not plan.ok
		var id: int = p.name.to_int()
		b.pressed.connect(func() -> void:
			var who := _me()
			if who != null and shrine_raise(who, id):
				_close_shrine())
		_shrine_list.add_child(b)


## "sacrifice 40% HP" or "sacrifice 20% HP each (2 at the altar)"; cap: "Sacrifice ...".
func _cost_text(plan: Dictionary, cap := false) -> String:
	var n: int = plan.payers.size()
	var s := "acrifice %d%% HP" % roundi(plan.share * 100)
	if n > 1:
		s += " each (%d at the altar)" % n
	return ("S" if cap else "s") + s


## HP that `p` gives for `share` of their max HP.
func shrine_cost(p: Node3D, share := SHRINE_HP_COST) -> int:
	return maxi(1, roundi(max_hp_of(p) * share))


## Who pays for a sacrifice `reviver` makes at the altar at `altar`: {ok, payers: Array of players, share, why}.
## The reviver pays SHRINE_HP_COST alone if it leaves them alive; otherwise every living player within
## SHRINE_RANGE (+ slack, host) of the altar splits it, each paying share = SHRINE_HP_COST / n of their own
## max HP, and each must survive it. `why` says why not when ok is false.
func sacrifice_plan(reviver: Node3D, altar: Vector3, slack := 0.0) -> Dictionary:
	var plan := {"ok": false, "payers": [reviver], "share": SHRINE_HP_COST, "why": ""}
	var own := shrine_cost(reviver)
	if reviver.hp > own:
		plan.ok = true
		return plan
	var payers: Array = main.players.get_children().filter(func(p: Node) -> bool:
		return p == reviver or (not p.is_dead() and _flat_dist(p.global_position, altar) <= SHRINE_RANGE + slack))
	if payers.size() < 2:
		plan.why = "The sacrifice takes %d HP and you have %d: it would kill you. Bring a teammate into the circle to share it." % [own, reviver.hp]
		return plan
	var share := SHRINE_HP_COST / payers.size()
	plan.payers = payers
	plan.share = share
	for p in payers:
		if p.hp <= shrine_cost(p, share):
			plan.why = "Not enough blood between you: %s would die giving %d HP." % [p.display_name, shrine_cost(p, share)]
			return plan
	plan.ok = true
	return plan


## Asks the host to raise fallen player `target_id` with a sacrifice at the altar I stand at. False (and
## last_refusal says why) if not possible here.
func shrine_raise(me: Node3D, target_id: int) -> bool:
	var shrine := _shrine_at(me)
	var target: Node = main.players.get_node_or_null(str(target_id))
	if me.is_dead() or shrine < 0 or target == null or target.down_state == 0:
		last_refusal = "Nobody to raise here"
		return false
	var plan := sacrifice_plan(me, main.arena.shrine_pos(shrine))
	if not plan.ok:
		_refuse(plan.why)
		return false
	last_refusal = ""
	request_revive.rpc_id(1, target_id, Kind.SHRINE, shrine)
	return true


## Local: a sacrifice was refused; the toast shows why.
func _refuse(why: String) -> void:
	last_refusal = why
	main._announce(why)


## Host -> reviver: the host refused the sacrifice (HP or positions changed on the way).
@rpc("authority", "call_local", "reliable")
func _refused(why: String) -> void:
	_refuse(why)


# ---------------------------------------------------------------- host: validation, party wipe

## Reviver -> host. The host checks the reviver is alive and close enough (replicated positions), the target
## is down, then tells the target's owner to stand up.
@rpc("any_peer", "call_local", "reliable")
func request_revive(target_id: int, kind: int, shrine: int) -> void:
	if not multiplayer.is_server() or not _in_level():
		return
	var from := multiplayer.get_remote_sender_id()
	if from == 0:
		from = 1
	var reviver: Node3D = main.players.get_node_or_null(str(from))
	var target: Node3D = main.players.get_node_or_null(str(target_id))
	if reviver == null or target == null or reviver == target or reviver.is_dead() or target.down_state == 0:
		return
	if _pending.get(target_id, 0) > Time.get_ticks_msec():
		return
	var near := _flat_dist(reviver.global_position, target.global_position) <= REVIVE_RANGE + RANGE_SLACK
	var frac := REVIVE_HP
	var invuln: float = target.REVIVE_INVULN
	var move := false
	var at := Vector3.ZERO
	var text := ""
	match kind:
		Kind.HOLD:
			if not near or not target.is_downed() or main.imposter.has_consumed_player(target_id):
				return
			text = "%s revived %s" % [reviver.display_name, target.display_name]
		Kind.FEATHER:
			var now := Time.get_ticks_msec()
			if not near or not reviver.has_feather or _spent_revive.get(from, 0) > now:
				return
			_spent_revive[from] = now + PENDING_MS
			frac = FEATHER_HP
			var purify: bool = reviver.has_purifier
			_spend_feather.rpc_id(from, purify)
			var relic := "Purifying Heart" if purify else "Phoenix Feather"
			if purify:
				main.imposter.cleanse.rpc_id(target_id)
			text = "%s used %s: %s rises!" % [reviver.display_name, relic, target.display_name]
		Kind.SHRINE:
			if not (shrine in main.arena.rooms_with_role("reviveshrine")):
				return
			var altar: Vector3 = main.arena.shrine_pos(shrine)
			if _flat_dist(reviver.global_position, altar) > SHRINE_RANGE + RANGE_SLACK:
				return
			var plan := sacrifice_plan(reviver, altar, RANGE_SLACK)
			if not plan.ok:
				_refused.rpc_id(from, plan.why)
				return
			frac = SHRINE_HP
			invuln = SHRINE_INVULN
			move = true
			at = main.arena.free_point_near(altar + SHRINE_RAISE_OFFSET, target_id, 0.6)
			var ids: Array = []
			var names: Array = []
			for p: Node3D in plan.payers:
				ids.append(p.name.to_int())
				names.append(p.display_name)
				_pay_shrine.rpc_id(p.name.to_int(), plan.share)
			_altar_pulse.rpc(shrine, ids)
			text = "%s gave blood at the altar: %s rises!" % [" and ".join(names), target.display_name]
		_:
			return
	_pending[target_id] = Time.get_ticks_msec() + PENDING_MS
	target.stand_up.rpc_id(target_id, frac, move, at, invuln)
	main._announce.rpc(text)


## Host -> each payer's owner: give `share` of your max HP to the altar (never below 1 HP).
@rpc("authority", "call_local", "reliable")
func _pay_shrine(share: float) -> void:
	var me := _me()
	if me == null or me.is_dead():
		return
	me.hp = maxi(1, me.hp - shrine_cost(me, share))


## Host -> everyone: someone was raised at shrine area `shrine`: the altar pulses, the payers bleed a little.
@rpc("authority", "call_local", "reliable")
func _altar_pulse(shrine: int, payer_ids: Array) -> void:
	if main == null or main.arena == null:
		return
	pulses += 1
	ALTAR.pulse(ALTAR.nearest(get_tree(), main.arena.shrine_pos(shrine)))
	for id in payer_ids:
		var p: Node3D = main.players.get_node_or_null(str(id))
		if p != null:
			FX.burst(p, Vector3(0, 1.0, 0), Color(0.85, 0.05, 0.05, 0.7), 1.6, 0.45)


## Host -> reviver's owner: the feather was used on a teammate.
@rpc("authority", "call_local", "reliable")
func _spend_feather(purify := false) -> void:
	Progress.use_revive_relic(purify)


## Owner -> host: my feather raised me (announcement; the owner already stood up).
@rpc("any_peer", "call_local", "reliable")
func _feather_rose() -> void:
	if not multiplayer.is_server():
		return
	var from := multiplayer.get_remote_sender_id()
	var p: Node = main.players.get_node_or_null(str(1 if from == 0 else from))
	if p != null:
		_pending[p.name.to_int()] = Time.get_ticks_msec() + PENDING_MS
		main._announce.rpc("%s rises from the ashes (Phoenix Feather)" % p.display_name)


## Host, every physics frame in a level: syncs the window, announces downs, and ends the level when the
## whole party is down with no feather about to raise anyone.
func host_tick() -> void:
	if not _window_sent:
		_window_sent = true
		_set_window.rpc(revive_window)
	var ps: Array = main.players.get_children()
	if ps.is_empty():
		_wipe_t = 0.0
		return
	var spy_mode: bool = main.lobby_mode == "spy"
	var all_down := true
	var pending := false
	var feather_peers: Array[int] = []
	var now := Time.get_ticks_msec()
	for p in ps:
		var id: int = p.name.to_int()
		var st: int = p.down_state
		if st != _last_state.get(id, 0):
			if st == 1:
				main._announce.rpc("%s is down!" % p.display_name)
			elif st == 2:
				main._announce.rpc("%s has turned to bones" % p.display_name)
			_last_state[id] = st
		if spy_mode and id == main.spy_peer:
			continue
		if st == 0:
			all_down = false
		elif st == 1 and p.has_feather:
			feather_peers.append(id)
		pending = pending or _pending.get(id, 0) > now
	if spy_mode:
		if not all_down:
			feather_peers.clear()
		_sync_spy_auto_revive(feather_peers)
	if not all_down or pending or not feather_peers.is_empty() or main.debug_tools.enabled:
		_wipe_t = 0.0
		return
	_wipe_t += get_physics_process_delta_time()
	if _wipe_t >= WIPE_DELAY:
		_wipe_t = 0.0
		if spy_mode:
			main.finish_spy_match("spy")
		else:
			main._retreat()
			main._announce.rpc("The party has fallen")


func _sync_spy_auto_revive(peers: Array[int]) -> void:
	for id in _spy_auto_peers:
		if id not in peers and (id == 1 or id in multiplayer.get_peers()):
			_allow_spy_auto_revive.rpc_id(id, false)
	for id in peers:
		if id not in _spy_auto_peers:
			_allow_spy_auto_revive.rpc_id(id, true)
	_spy_auto_peers = peers


@rpc("authority", "call_local", "reliable")
func _allow_spy_auto_revive(allowed: bool) -> void:
	_spy_auto_revive = allowed
