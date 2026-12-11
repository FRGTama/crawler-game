extends Node
## Chests, reward cards and relic effects (child "Loot" of Main). OWNER: loot work.
##
## Contract:
##   spawn_chest(pos, source, per_player := false, allowed := []) -> int   host only. source: rewards.gd SOURCES key.
##       per_player: every allowed peer (all if empty) picks their own card once; otherwise the first opener
##       picks and the chest is done.
##   prompt(me) -> String, interact(me)     interaction (Main shows the prompt and calls interact on E)
##   is_ui_open() -> bool
##   reset(), sync_to(peer_id)
##   forget_run(), sync_memory(peer_id)      run memory (below); Main wipes it at a new run and in the lobby
##
## Run memory: a site can be played again after the party ran away from it (same layout, new mobs). Every
## chest has a key (site id + source + position rounded to 0.5 m; room chests sit on fixed spots) and every
## peer remembers its opened / claimed state for the whole run (_memory survives reset()). When the host
## spawns a chest whose key was opened or claimed on an earlier visit (an earlier run_turn) it spawns that
## way: a one-time chest already opened, a per-player chest with the earlier claims (they can't pick again).
## Elite chests drop where the elite died, so a new visit's elite chests are new chests.
##
## Flow: the host spawns a chest with _add_chest.rpc (late joiners get it from sync_to). A player presses E:
## interact() asks the host (_request_open, any_peer); the host checks distance (replicated player
## position), state and permission, marks the chest, broadcasts _set_state and rolls 3 cards with an rng
## seeded from level_seed + chest id + peer (rewards.gd roll), sent only to that peer (_offer). The peer picks
## one in reward_ui.gd and applies it to its own Progress.
## Room chests: loot / secret rooms, mini boss rooms and final / hidden boss rooms spawn one when cleared
## (rooms.gd room_cleared). Challenge rooms are spawned by challenge.gd (per-player).
## Relic effects (rewards.gd `fx`) run on the owner: HP regen in _process; on-kill heal / mana when the
## host tells a peer that an enemy it damaged died (_takedown).

const R := preload("res://scripts/rewards.gd")
const REWARD_UI := preload("res://scripts/reward_ui.gd")
const DUNGEON := "res://assets/kaykit/dungeon/%s.glb"
const RANGE := 2.2              # m from the chest centre to interact
const HOST_SLACK := 1.2         # extra metres the host allows (position replication lag)
const REQUEST_TIMEOUT := 2.0    # s before the client may ask again if the host never answered
const LID_OPEN_DEG := -105.0
const GOLD_SOURCES := ["secret", "challenge", "elite", "miniboss", "boss"]
const LABELS := {"loot": "Chest", "secret": "Hidden chest", "challenge": "Challenge reward",
	"elite": "Elite's hoard", "miniboss": "Champion's chest", "boss": "Royal hoard"}
const GLOW := {"loot": Color(1.0, 0.8, 0.45), "secret": Color(0.68, 0.35, 0.95), "challenge": Color(0.45, 0.7, 1.0),
	"elite": Color(0.75, 0.45, 1.0), "miniboss": Color(0.95, 0.3, 0.25), "boss": Color(1.0, 0.78, 0.2)}
const ANNOUNCE_TIER := R.Tier.MYTHICAL  # relic picks of this tier or better are announced to the party

var main: Node
var _chests := {}               # id -> {id, pos, source, per_player, allowed, opened, claimed, node, lid, light, label}
var _next_id := 0               # host
var _requesting := -1           # client: chest id we asked the host to open
var _request_t := 0.0
var _offers: Array = []         # client: [{chest, cards, source}] waiting for the picker
var _presenting_level := false
var _stats_minimized := false
var _ui: Control
var _hud: Control
var _hud_gold: Label
var _hud_relics: VBoxContainer
var _hud_dirty := true
var _regen_acc := 0.0
var _clock := 0.0
var _cache := {}
var refused_count := 0          # tests: how many requests the host refused for us
var offers_received := 0        # tests: card offers we got
var _memory := {}               # this run, every peer (host is the truth): chest key -> {opened, claimed, turn}


func _ready() -> void:
	_setup.call_deferred()


func _setup() -> void:
	if main == null:
		return
	if main.rooms and not main.rooms.room_cleared.is_connected(_on_room_cleared):
		main.rooms.room_cleared.connect(_on_room_cleared)
	if not main.enemy_died.is_connected(_on_enemy_died):
		main.enemy_died.connect(_on_enemy_died)
	Progress.changed.connect(_mark_hud_dirty)
	_build_hud()


func _mark_hud_dirty() -> void:
	_hud_dirty = true


func reset() -> void:
	for id in _chests:
		var n: Node = _chests[id].node
		if is_instance_valid(n):
			remove_child(n)
			n.queue_free()
	_chests.clear()
	_next_id = 0
	_requesting = -1
	# Pending offers reopen in the next playable scene.
	_close_picker()


# ---------------------------------------------------------------- chests (host -> everyone)

func spawn_chest(pos: Vector3, source: String, per_player := false, allowed := [], difficulty := 0, room := -1, fixed_relic := "") -> int:
	if not multiplayer.is_server():
		return -1
	if not R.SOURCES.has(source):
		source = "loot"
	if room < 0 and main.state == main.State.LEVEL:
		room = main.arena.room_at(pos)
	var id := _next_id
	_next_id += 1
	var opened := false
	var claimed: Array = []
	var mem: Dictionary = _memory.get(chest_key(pos, source), {})
	if not mem.is_empty() and mem.turn < main.run_turn:  # opened on an earlier visit to this site
		opened = mem.opened
		claimed = mem.claimed.duplicate()
	_add_chest.rpc(id, pos, source, per_player, allowed, opened, claimed, room)
	_chests[id].merge({"difficulty": difficulty, "fixed_relic": fixed_relic})
	return id


## The run-memory key of a chest in the current level ("" outside levels).
func chest_key(pos: Vector3, source: String) -> String:
	if main == null or main.state != main.State.LEVEL or main.site_id < 0:
		return ""
	return "%d:%s:%d:%d" % [main.site_id, source, roundi(pos.x * 2.0), roundi(pos.z * 2.0)]


## Every peer: a new run (or the lobby): forget which chests were opened.
func forget_run() -> void:
	_memory.clear()
	_offers.clear()
	_stats_minimized = false
	_close_picker()


## Host: send the run memory to a late joiner (Main calls it on the map; sync_to does it in a level).
func sync_memory(peer: int) -> void:
	if multiplayer.is_server() and not _memory.is_empty():
		_set_memory.rpc_id(peer, _memory)


@rpc("authority", "call_remote", "reliable")
func _set_memory(memory: Dictionary) -> void:
	_memory = memory


## Tests: the remembered state of a chest key ({} if none).
func remembered(key: String) -> Dictionary:
	return _memory.get(key, {})


func sync_to(peer: int) -> void:
	if not multiplayer.is_server():
		return
	sync_memory(peer)
	for id in _chests:
		var c: Dictionary = _chests[id]
		_add_chest.rpc_id(peer, id, c.pos, c.source, c.per_player, c.allowed, c.opened, c.claimed, c.room)


@rpc("authority", "call_local", "reliable")
func _add_chest(id: int, pos: Vector3, source: String, per_player: bool, allowed: Array, opened: bool, claimed: Array, room: int) -> void:
	if _chests.has(id):
		return
	var c := {"id": id, "pos": pos, "source": source, "per_player": per_player, "allowed": allowed,
		"opened": opened, "claimed": claimed, "room": room, "key": chest_key(pos, source)}
	_build_chest(c)
	_chests[id] = c
	if multiplayer.is_server():
		_next_id = maxi(_next_id, id + 1)
	_refresh_chest(c, false)


@rpc("authority", "call_local", "reliable")
func _set_state(id: int, opened: bool, claimed: Array) -> void:
	if not _chests.has(id):
		return
	var c: Dictionary = _chests[id]
	c.opened = opened
	c.claimed = claimed
	if c.key != "":
		_memory[c.key] = {"opened": opened, "claimed": claimed.duplicate(), "turn": main.run_turn}
	_refresh_chest(c, true)


func _build_chest(c: Dictionary) -> void:
	var model_name := "chest_gold" if c.source in GOLD_SOURCES else "chest"
	var root := Node3D.new()
	root.name = "Chest%d" % c.id
	root.position = c.pos
	add_child(root)
	if not _cache.has(model_name):
		_cache[model_name] = load(DUNGEON % model_name)
	var model: Node3D = _cache[model_name].instantiate()
	root.add_child(model)
	c.lid = model.find_child(model_name + "_lid", true, false)
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(1.5, 1.0, 1.15)
	shape.shape = box
	shape.position = Vector3(0, 0.5, 0)
	body.add_child(shape)
	root.add_child(body)
	var glow: Color = GLOW.get(c.source, GLOW.loot)
	var light := OmniLight3D.new()
	light.light_color = glow
	light.light_energy = 1.6
	light.omni_range = 4.5
	light.position = Vector3(0, 1.4, 0.6)
	root.add_child(light)
	c.light = light
	var label := Label3D.new()
	label.font_size = 44
	label.pixel_size = 0.011
	label.outline_size = 12
	label.modulate = glow.lerp(Color.WHITE, 0.3)
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.position = Vector3(0, 2.0, 0)
	root.add_child(label)
	c.label = label
	c.node = root


## Lid, glow and label from the chest's state. One-time: lid opens for everyone; per-player: for the local
## viewer once they claimed.
func _refresh_chest(c: Dictionary, animate: bool) -> void:
	var me := multiplayer.get_unique_id()
	var lid_open: bool = c.opened if not c.per_player else (me in c.claimed)
	var title: String = LABELS.get(c.source, "Chest")
	var spent: bool = (not c.per_player and c.opened) or (c.per_player and me in c.claimed)
	if c.per_player:
		var total: int = c.allowed.size() if not c.allowed.is_empty() else main.players.get_child_count()
		c.label.text = "%s\n%d / %d claimed" % [title, c.claimed.size(), maxi(total, c.claimed.size())]
	else:
		c.label.text = title if not c.opened else "%s (opened)" % title
	c.label.modulate.a = 0.45 if spent else 1.0
	c.light.light_energy = 0.4 if spent else 1.6
	if c.lid is Node3D:
		var target := deg_to_rad(LID_OPEN_DEG) if lid_open else 0.0
		if animate and absf(c.lid.rotation.x - target) > 0.01:
			var tw: Tween = c.lid.create_tween()
			tw.tween_property(c.lid, "rotation:x", target, 0.45).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		else:
			c.lid.rotation.x = target


func chest_count() -> int:
	return _chests.size()


func chest_info(id: int) -> Dictionary:
	return _chests.get(id, {})


# ---------------------------------------------------------------- interaction

func _nearest(me: Node3D) -> Dictionary:
	var best: Dictionary = {}
	var available: Dictionary = {}
	var best_d := RANGE
	var available_d := RANGE
	var peer := multiplayer.get_unique_id()
	for id in _chests:
		var c: Dictionary = _chests[id]
		var d := Vector2(me.global_position.x - c.pos.x, me.global_position.z - c.pos.z).length()
		if d <= best_d:
			best_d = d
			best = c
		var claimable: bool = not c.opened if not c.per_player else (
			peer not in c.claimed and (c.allowed.is_empty() or peer in c.allowed))
		if claimable and d <= available_d:
			available_d = d
			available = c
	return available if not available.is_empty() else best


func prompt(me: Node3D) -> String:
	if me == null or me.is_dead() or is_ui_open() or _requesting >= 0:
		return ""
	var c := _nearest(me)
	if c.is_empty():
		return ""
	var peer := multiplayer.get_unique_id()
	if not c.per_player:
		return "" if c.opened else "[%s]  Open chest" % Inputs.action_text("interact")
	if not c.allowed.is_empty() and not (peer in c.allowed):
		return "Only the challengers can claim this"
	if peer in c.claimed:
		return "You already claimed this"
	return "[%s]  Claim your reward" % Inputs.action_text("interact")


func interact(me: Node3D) -> void:
	if prompt(me).begins_with("[%s]" % Inputs.action_text("interact")):
		var c := _nearest(me)
		_requesting = c.id
		_request_t = REQUEST_TIMEOUT
		_request_open.rpc_id(1, c.id)


## Client -> host: open / claim chest `id`.
@rpc("any_peer", "call_local", "reliable")
func _request_open(id: int) -> void:
	if not multiplayer.is_server():
		return
	var peer := multiplayer.get_remote_sender_id()
	if peer == 0:
		peer = 1
	var reason := _refuse_reason(id, peer)
	if reason != "":
		_answer_refused(peer, id, reason)
		return
	var c: Dictionary = _chests[id]
	if c.per_player:
		c.claimed = c.claimed + [peer]
	else:
		c.opened = true
		c.claimed = [peer]
	_set_state.rpc(id, c.opened, c.claimed)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([main.level_seed, id, peer])
	var cards := R.roll(rng, c.source, int(main.level_layout.get("region", 0)), c.get("difficulty", 0), c.get("fixed_relic", ""))
	main.imposter.trigger_chest(c, peer)
	if peer == multiplayer.get_unique_id():
		_offer(id, c.source, cards)
	else:
		_offer.rpc_id(peer, id, c.source, cards)


## Host: "" if `peer` may open chest `id` now, else why not.
func _refuse_reason(id: int, peer: int) -> String:
	if not _chests.has(id):
		return "That chest is gone"
	var c: Dictionary = _chests[id]
	var p: Node3D = main.players.get_node_or_null(str(peer))
	if p == null or p.hp <= 0:
		return "You cannot open chests now"
	var d := Vector2(p.global_position.x - c.pos.x, p.global_position.z - c.pos.z).length()
	if d > RANGE + HOST_SLACK:
		return "Too far from the chest"
	if c.per_player:
		if not c.allowed.is_empty() and not (peer in c.allowed):
			return "Only the challengers can claim this"
		if peer in c.claimed:
			return "You already claimed this"
	elif c.opened:
		return "Someone already opened this chest"
	return ""


func _answer_refused(peer: int, id: int, reason: String) -> void:
	if peer == multiplayer.get_unique_id():
		_refused(id, reason)
	else:
		_refused.rpc_id(peer, id, reason)


@rpc("authority", "call_local", "reliable")
func _refused(id: int, reason: String) -> void:
	if _requesting == id:
		_requesting = -1
	refused_count += 1
	main._announce(reason)


## Host -> the opener: pick one of these cards.
@rpc("authority", "call_local", "reliable")
func _offer(id: int, source: String, cards: Array) -> void:
	if _requesting == id:
		_requesting = -1
	offers_received += 1
	_offers.append({"chest": id, "source": source, "cards": cards})
	_show_next_offer()


func _show_next_offer() -> void:
	if main.state not in [main.State.LEVEL, main.State.PRACTICE] or not main.ui_blockers.is_empty():
		return
	if _ui != null and _ui.is_open() and (not _ui.minimized or not _presenting_level or _offers.is_empty()):
		return
	var level_offer := Progress.next_level_choice()
	if _offers.is_empty() and level_offer.is_empty():
		return
	if _ui == null:
		_ui = REWARD_UI.new()
		_ui.name = "RewardCards"
		_ui.picked.connect(_on_picked)
		_ui.minimized_changed.connect(_on_minimized)
		main.ui_layer.add_child(_ui)
	_presenting_level = _offers.is_empty()
	if _presenting_level:
		_ui.open(level_offer.cards, "Level %d  ·  Choose a stat" % level_offer.level, true)
		if _stats_minimized:
			_ui.set_minimized(true)
			return
	else:
		var offer: Dictionary = _offers.front()
		_ui.open(offer.cards, "%s  ·  Choose a reward" % LABELS.get(offer.source, "Chest"), true)
	main.ui_blockers["cards"] = true
	main.ui_open = true


func _close_picker() -> void:
	if _ui != null:
		_ui.close()
	main.ui_blockers.erase("cards")


func is_ui_open() -> bool:
	return _ui != null and _ui.is_open() and not _ui.minimized


func minimize_stat_choice() -> void:
	if is_ui_open() and _presenting_level:
		_ui.set_minimized(true)
		_on_minimized(true)


func _on_minimized(minimized: bool) -> void:
	if minimized:
		main.ui_blockers.erase("cards")
	elif not main.ui_blockers.is_empty():
		_ui.set_minimized(true)
	else:
		main.ui_blockers["cards"] = true
	if _presenting_level:
		_stats_minimized = _ui.minimized
	main.ui_open = not main.ui_blockers.is_empty()


## The open card picker (tests).
func card_ui() -> Control:
	return _ui


func _on_picked(card: Dictionary) -> void:
	main.ui_blockers.erase("cards")
	if _presenting_level:
		if not Progress.choose_level_stat(card):
			return
	else:
		_offers.pop_front()
		Progress.apply_card(card)
	main._announce("You took %s" % R.card_title(card))
	if card.type == "relic" and R.RELICS[card.id].tier >= ANNOUNCE_TIER:
		_announce_pick.rpc_id(1, card.id)
	_show_next_offer()


## Picker -> host: tell the rest of the party about a big relic.
@rpc("any_peer", "call_local", "reliable")
func _announce_pick(relic: String) -> void:
	if not multiplayer.is_server() or not R.RELICS.has(relic):
		return
	var peer := multiplayer.get_remote_sender_id()
	if peer == 0:
		peer = 1
	var who: String = main.lobby_names.get(peer, "A player")
	var r: Dictionary = R.RELICS[relic]
	var text := "%s found %s (%s relic)!" % [who, r.name, R.TIER_NAMES[r.tier]]
	for p in main.players.get_children():
		var id: int = p.name.to_int()
		if id == peer:
			continue
		if id == multiplayer.get_unique_id():
			main._announce(text)
		else:
			main._announce.rpc_id(id, text)


## Every peer: chests that still hold something for the local player (minimap.gd draws them).
func chest_positions(visible_only := false) -> Array:
	var me := multiplayer.get_unique_id()
	var out: Array = []
	for id in _chests:
		var c: Dictionary = _chests[id]
		if visible_only and not c.node.visible:
			continue
		if c.per_player:
			if not (me in c.claimed) and (c.allowed.is_empty() or me in c.allowed):
				out.append(c.pos)
		elif not c.opened:
			out.append(c.pos)
	return out


# ---------------------------------------------------------------- room chests (host)

func _on_room_cleared(c: Dictionary) -> void:
	if not multiplayer.is_server():
		return
	var arena: Node = main.arena
	match c.role:
		"challenge":
			return  # A successful challenge already grants its per-player chest.
		"boss":
			spawn_chest(_boss_spot(c.id), "miniboss", false, [], main.rooms.budget_for(c), c.id)
		"finalboss", "hiddenboss":
			spawn_chest(_boss_spot(c.id), "boss", false, [], main.rooms.budget_for(c), c.id)
		_:
			var source: String = "secret" if c.role == "secret" else "loot"
			var fixed := "purifying_heart" if c.role == "reviveshrine" and main.lobby_mode == "spy" else ""
			spawn_chest(arena.chest_spot(c.id), source, false, [], main.rooms.budget_for(c), c.id, fixed)


## A clear spot 3 m north of a boss room's centre (keeps it off the exit ring south of the centre).
func _boss_spot(i: int) -> Vector3:
	return main.arena.free_point_near(main.arena.room_center(i) + Vector3(0, 0, -3.0), i, 1.2)


# ---------------------------------------------------------------- relic effects

## Host: an enemy died; every peer that damaged it gets a takedown (on-kill relics, applied owner-side).
func _on_enemy_died(e: Node3D) -> void:
	if not multiplayer.is_server():
		return
	var by: Dictionary = e.get("damage_by") if e.get("damage_by") is Dictionary else {}
	for peer in by:
		if by[peer] <= 0:
			continue
		if peer == multiplayer.get_unique_id():
			_takedown()
		elif main.players.has_node(str(peer)):
			_takedown.rpc_id(peer)


@rpc("authority", "call_local", "reliable")
func _takedown() -> void:
	var heal := int(round(Progress.relic_fx("kill_hp")))
	var mana := Progress.relic_fx("kill_mana")
	if heal <= 0 and mana <= 0.0:
		return
	var me := _local_player()
	if me == null or me.is_dead() or me.hp <= 0:
		return
	if heal > 0:
		me.hp = mini(me.max_hp, me.hp + heal)
	if mana > 0.0:
		me.mana = minf(me.max_mana, me.mana + mana)


func _local_player() -> Node3D:
	if main == null or main.players == null or multiplayer.multiplayer_peer == null:
		return null
	return main.players.get_node_or_null(str(multiplayer.get_unique_id()))


func _process(delta: float) -> void:
	if main == null:
		return
	_clock += delta
	if _requesting >= 0:
		_request_t -= delta
		if _request_t <= 0.0:
			_requesting = -1
	# Chest idle animation: glow pulse and bobbing label on chests that still hold something for us.
	for id in _chests:
		var c: Dictionary = _chests[id]
		if is_instance_valid(c.label):
			c.label.position.y = 2.0 + sin(_clock * 2.0 + id) * 0.08
	_regen(delta)
	_update_hud()
	_show_next_offer()


## Owner: relic HP regeneration (HP is an int, so fractions accumulate).
func _regen(delta: float) -> void:
	var rate := Progress.relic_fx("regen_hp")
	var me := _local_player() if rate > 0.0 else null
	if me == null or me.is_dead() or me.hp <= 0 or me.hp >= me.max_hp:
		_regen_acc = 0.0
		return
	_regen_acc += rate * delta
	if _regen_acc >= 1.0:
		var n := int(_regen_acc)
		_regen_acc -= n
		me.hp = mini(me.max_hp, me.hp + n)


# ---------------------------------------------------------------- HUD (gold + relics, bottom-right)

func _build_hud() -> void:
	if main.ui_layer == null:
		return
	_hud = PanelContainer.new()
	_hud.name = "LootHud"
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.05, 0.05, 0.07, 0.6)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(8)
	_hud.add_theme_stylebox_override("panel", sb)
	_hud.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	_hud.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_hud.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_hud.offset_right = -20
	_hud.offset_bottom = -16
	_hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud.visible = false
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 2)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud.add_child(v)
	_hud_gold = Label.new()
	_hud_gold.add_theme_color_override("font_color", Color(0.95, 0.8, 0.35))
	_hud_gold.add_theme_font_size_override("font_size", 18)
	v.add_child(_hud_gold)
	_hud_relics = VBoxContainer.new()
	_hud_relics.add_theme_constant_override("separation", 0)
	_hud_relics.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(_hud_relics)
	main.ui_layer.add_child(_hud)


func _update_hud() -> void:
	if _hud == null:
		return
	var main_hud: Control = main.get("_hud")
	var show: bool = (main_hud != null and main_hud.visible and main.state != main.State.MAP
		and main.state != main.State.MENU and not main.ui_blockers.has("character_menu"))
	_hud.visible = show
	if not show or not _hud_dirty:
		return
	_hud_dirty = false
	_hud_gold.text = "Gold  %d" % Progress.gold
	for n in _hud_relics.get_children():
		n.queue_free()
	var counts: Dictionary = Progress.relic_counts()
	for id in counts:
		var r: Dictionary = R.RELICS[id]
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		row.tooltip_text = "%s (%s)\n%s" % [r.name, R.TIER_NAMES[r.tier], r.desc]
		row.mouse_filter = Control.MOUSE_FILTER_PASS
		var pip := ColorRect.new()
		pip.color = Color("ad182a") if r.get("curse", false) else R.TIER_COLORS[r.tier]
		pip.custom_minimum_size = Vector2(10, 10)
		pip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		pip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(pip)
		var l := Label.new()
		l.text = r.name + ("  x%d" % counts[id] if counts[id] > 1 else "")
		l.add_theme_color_override("font_color", pip.color.lerp(Color.WHITE, 0.25))
		l.add_theme_font_size_override("font_size", 15)
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(l)
		_hud_relics.add_child(row)
	if not Progress.stat_cards.is_empty():
		var sc := {}
		for id in Progress.stat_cards:
			sc[id] = sc.get(id, 0) + 1
		var parts: Array = []
		for id in sc:
			parts.append("%s x%d" % [R.STAT_CARDS[id].name, sc[id]] if sc[id] > 1 else R.STAT_CARDS[id].name)
		var l := Label.new()
		l.text = "Stat cards: " + ", ".join(parts)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size = Vector2(220, 0)
		l.modulate = Color(1, 1, 1, 0.7)
		l.add_theme_font_size_override("font_size", 13)
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_hud_relics.add_child(l)


## Test helper: the HUD panel.
func hud() -> Control:
	return _hud
