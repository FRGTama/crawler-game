extends Node3D
## Game flow: main menu (main_menu.gd: Campaign / Demon King's Spy / Practice, then Create or Join)
## -> tavern lobby (character selection, ready, countdown, loading) -> the run: practice room, or
## campaign: kingdom map -> level -> map ... -> final boss -> back to the lobby. In the campaign the host
## picks each site on the map (world_map.gd); combat sites are levels built from level_gen.gd by arena.gd.
## The host owns the lobby, the level choice, the level seed, enemy spawning and hit resolution.
## Level systems live in child nodes (same path on every peer, so they can use RPCs):
##   Rooms (rooms.gd): room triggers, per-room enemies and rewards, lights, minimap
##   Challenge (challenge.gd): sealed wave rooms, elites
##   Loot (loot.gd): chests, reward cards, relics
##   Revive (revive.gd): downed players, reviving, skeletons, revive shrines
##   Vote (vote.gd): the run-away vote (the only way to leave a level early besides a party wipe)
## Main calls reset() on each in every _enter_* RPC, sync_to(peer) for late joiners, and routes E:
## the first of revive / loot / exit with a non-empty prompt(me) gets interact(me).

enum State { MENU, LOBBY, PRACTICE, MAP, LEVEL, RESULTS }

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const ENEMY_SCENE := preload("res://scenes/enemy.tscn")
const ENEMY_SCRIPT := preload("res://scripts/enemy.gd")
const PLAYER_SCRIPT := preload("res://scripts/player.gd")
const PROJECTILE_SCRIPT := preload("res://scripts/projectile.gd")
const WAVE_DELAY := 3.0
const COUNTDOWN := 3            # seconds between "everyone is ready" and the loading screen
const MAIN_MENU := preload("res://scripts/main_menu.gd")
const MENU_STYLE := preload("res://scripts/menu_style.gd")
const HERO_SELECT := preload("res://scripts/hero_select.gd")
const WORLD_MAP := preload("res://scripts/world_map.gd")
const LEVEL_GEN := preload("res://scripts/level_gen.gd")
const WORLD_MAP_UI := preload("res://scripts/world_map_ui.gd")
const EXIT_RANGE := 3.0
const SITE_XP := {4: 40, 5: 30}          # supply cache / camp: XP to everyone, x region number
const ROOMS_SCRIPT := preload("res://scripts/rooms.gd")
const CHALLENGE_SCRIPT := preload("res://scripts/challenge.gd")
const LOOT_SCRIPT := preload("res://scripts/loot.gd")
const REVIVE_SCRIPT := preload("res://scripts/revive.gd")
const VOTE_SCRIPT := preload("res://scripts/vote.gd")
const DEBUG_TOOLS_SCRIPT := preload("res://scripts/debug_tools.gd")
const HERO_VISION_SCRIPT := preload("res://scripts/hero_vision.gd")
const IMPOSTER_SCRIPT := preload("res://scripts/imposter.gd")
const ABILITY_HUD := preload("res://scripts/ability_hud.gd")
const ROLE_REVEAL := preload("res://scripts/role_reveal.gd")
const CHARACTER_MENU := preload("res://scripts/character_menu.gd")
const MATCH_MENU := preload("res://scripts/match_menu.gd")
const SPY_LOAD_TIMEOUT := 18.0
enum XpMode {WEIGHTED, SHARED}

@onready var arena: Node3D = $Arena
@onready var players: Node3D = $Players
@onready var enemies: Node3D = $Enemies
@onready var cam: Camera3D = $IsoCamera

var state := State.MENU
var level_seed := 0
var wave := 0
var lobby_names := {}  # peer id -> display name (derived from `lobby`; loot and the map read it)
var lobby := {}        # peer id -> {name, cls (-1 = choosing), ready}; host-authoritative
var lobby_mode := "campaign"   # "campaign" | "spy" | "practice", chosen by the host in the main menu
var lobby_seed := 0
var _spy_winner := ""
var my_role := "":     # this peer's private role; update framing immediately when Debug changes it
	set(value):
		my_role = value
		if is_instance_valid(cam):
			cam.apply_view(lobby_mode, my_role, state == State.LEVEL)
		if is_instance_valid(hero_vision):
			hero_vision.refresh()
var spy_peer := -1     # host only: who the spy is this run
var hero_select: Node  # child "HeroSelect" (hero_select.gd)
var _countdown := 0
var _countdown_run := 0
var _launching := false
var _intro_token := 0
var _intro_waiting := {}
var _intro_revealing := false
var _role_reveal: CanvasLayer
var _lobby_address := ""
var _joined_address := "127.0.0.1"
var _spawn_rng := RandomNumberGenerator.new()
var _wave_pending := false
var _level_run := 0  # bumps every time a level starts/ends, cancels stale wave timers
var xp_mode := XpMode.WEIGHTED  # host setting, synced to everyone
var ui_open := false            # an overlay is open: suppress conflicting actions
var _projectiles: Node3D        # every peer: flying arrows / missiles (see projectile.gd)
var _projectile_ids := 0        # host: next projectile id

# Campaign run (same on every peer; the host decides and broadcasts)
var run_seed := 0
var run_visited: Array = []     # site ids in the order the party visited them
var run_current := 0            # site the party stands on (a mystery site never becomes current)
var site_id := -1               # site whose level is being played
var run_turn := 0              # turns spent this run: 0 at a new run, +1 per node entered from the map (combat or not,
								# re-entering a level you ran from included). Host-owned, sent with _enter_map / _enter_level.
var level_layout: Dictionary = {}
var exit_open := false
var _portal_pending := false

## Host: an enemy just died (before it is freed). enemy.gd calls on_enemy_died().
signal enemy_died(enemy: Node3D)

# Level systems (see the header).
var rooms: Node
var challenge: Node
var loot: Node
var revive: Node
var vote: Node
var debug_tools: Node
var hero_vision: Node
var imposter: Node
var ui_layer: CanvasLayer       # HUD layer; systems add their own UI here
var ui_blockers := {}           # name -> true while a system's panel is open
var _interact_owner: Node = null  # system whose prompt is showing (null = exit / none)

# UI (built in code to keep scenes small)
var _main_menu: Control       # main_menu.gd
var _lobby_header: PanelContainer
var _lobby_title: Label
var _lobby_info: Label
var _copy_address: Button
var _change_character: Button
var _leave_lobby_button: Button
var _prompt: Label           # interaction prompt (bottom centre)
var _hud: Control
var _hud_label: Label
var _control_help: Label
var _meters: VBoxContainer
var _hp_bar: ProgressBar
var _mana_bar: ProgressBar
var _ability_hud: Control
var _character_menu: CanvasLayer
var _match_menu: CanvasLayer
var _back_btn: Button          # practice room, host: back to the lobby (Esc)
var _vote_btn: Button          # levels, everyone: call the run-away vote (V)
var _xp_bar: ProgressBar
var _xp_label: Label
var _toast: Label
var _map_ui: Control


func _ready() -> void:
	get_viewport().disable_3d = false  # A disconnect can reload Main while the map has 3D switched off.
	_projectiles = Node3D.new()
	_projectiles.name = "Projectiles"
	add_child(_projectiles)
	_build_ui()
	hero_select = HERO_SELECT.new()
	hero_select.name = "HeroSelect"
	add_child(hero_select)
	ui_layer.add_child(hero_select.ui)
	_build_lobby_header()
	ui_layer.add_child(hero_select.loading)
	ui_layer.move_child(_toast, -1)
	hero_select.pick_requested.connect(func(c: int) -> void: request_hero.rpc_id(1, c))
	hero_select.closed.connect(_close_lobby_panels)
	_map_ui.lobby_close_requested.connect(_close_lobby_panels)
	_map_ui.lobby_ready_requested.connect(_toggle_map_ready)
	hero_select.xp_mode_requested.connect(func(i: int) -> void:
		if multiplayer.is_server():
			_set_xp_mode.rpc(i)
		else:
			hero_select.set_xp_mode(xp_mode))
	for pair in [["Rooms", ROOMS_SCRIPT], ["Challenge", CHALLENGE_SCRIPT], ["Loot", LOOT_SCRIPT], ["Revive", REVIVE_SCRIPT],
			["Vote", VOTE_SCRIPT]]:
		var n: Node = pair[1].new()
		n.name = pair[0]
		n.set("main", self)
		add_child(n)
		set(pair[0].to_lower(), n)
	debug_tools = DEBUG_TOOLS_SCRIPT.new()
	debug_tools.name = "DebugTools"
	debug_tools.main = self
	add_child(debug_tools)
	hero_vision = HERO_VISION_SCRIPT.new()
	hero_vision.name = "HeroVision"
	hero_vision.main = self
	add_child(hero_vision)
	imposter = IMPOSTER_SCRIPT.new()
	imposter.name = "Imposter"
	imposter.main = self
	add_child(imposter)
	_role_reveal = ROLE_REVEAL.new()
	add_child(_role_reveal)
	_match_menu = MATCH_MENU.new()
	_match_menu.main = self
	add_child(_match_menu)
	Net.status_changed.connect(func(text: String) -> void: _main_menu.status.text = text)
	Net.session_started.connect(_on_session_started)
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	Progress.changed.connect(_update_xp_bar)
	Progress.leveled_up.connect(_on_leveled_up)
	_update_xp_bar()
	_parse_command_line()


## Testing shortcuts after the Godot arguments: `-- --host [--mode=spy|practice] [--practice|--campaign|--level]`
## (no run flag = stay in the tavern lobby) or `-- --join=127.0.0.1`. `--pick=N` picks hero N in the
## lobby and locks in (host or guest).
func _parse_command_line() -> void:
	var args := OS.get_cmdline_user_args()
	for arg in args:
		if arg.begins_with("--mode="):
			lobby_mode = arg.get_slice("=", 1)
		elif arg.begins_with("--pick="):
			var c := int(arg.get_slice("=", 1))
			Net.local_character = c
			Net.session_started.connect(func() -> void:
				await get_tree().create_timer(0.5).timeout
				request_hero.rpc_id(1, c)
				request_lock_in.rpc_id(1, true), CONNECT_ONE_SHOT)
	for arg in args:
		if arg == "--host":
			Net.host_game("Host")
			if "--practice" in args:
				_start_practice()
			elif "--campaign" in args or "--level" in args:
				_start_campaign()
				if "--level" in args:  # straight into the first site's level
					_travel(WORLD_MAP.reachable(_map_ui.map, 0, [0])[0])
		elif arg.begins_with("--join="):
			_joined_address = arg.get_slice("=", 1)
			Net.join_game(_joined_address, "Guest")


# ---------------------------------------------------------------- session / tavern lobby
# The host owns the roster and broadcasts it with _sync_lobby. Each player explores the tavern
# with their selected class.
# When every member has locked in, the host counts down, deals spy roles (spy mode), shows everyone the
# loading screen, then starts the selected mode.

func _on_session_started() -> void:
	if multiplayer.is_server():
		lobby = {1: {"name": Net.local_name.left(24), "cls": -1, "ready": false}}
		_lobby_address = _host_address()
		_enter_lobby.rpc(randi())
		_sync_lobby_all()
	else:
		_register_name.rpc_id(1, Net.local_name)


func _on_peer_connected(id: int) -> void:
	if not multiplayer.is_server():
		return
	_set_xp_mode.rpc_id(id, xp_mode)
	if state in [State.MENU, State.LOBBY]:
		_enter_lobby.rpc_id(id, lobby_seed)  # the roster arrives with _register_name
		return
	if state == State.RESULTS:
		_show_spy_result.rpc_id(id, _spy_winner, false)
		return
	if state == State.LEVEL and _intro_token > 0:
		if not _intro_revealing:
			_intro_waiting[id] = true
		_begin_loading.rpc_id(id, lobby_mode, "hero", -1, _intro_token)
		_enter_level.rpc_id(id, run_seed, run_visited, run_current, site_id, run_turn, lobby_mode, _intro_token)
		if _intro_revealing:
			_show_role_reveal.rpc_id(id, _intro_token)
		return
	if state == State.PRACTICE:
		_enter_practice.rpc_id(id, level_seed, wave)
	elif state == State.MAP:
		_enter_map.rpc_id(id, run_seed, run_visited, run_current, run_turn, lobby_mode)
		loot.sync_memory(id)
	elif state == State.LEVEL:
		_enter_level.rpc_id(id, run_seed, run_visited, run_current, site_id, run_turn, lobby_mode)
		_set_exit.rpc_id(id, exit_open)
		for sys in _systems():
			sys.sync_to(id)
	_spawn_player(id)  # joined mid-run: plays the class they last looked at in the menu
	if lobby_mode == "spy":
		_set_run_role.rpc_id(id, "spy" if id == spy_peer else "hero")
	debug_tools.sync_to(id)
	imposter.sync_to(id)


func _on_peer_disconnected(id: int) -> void:
	if not multiplayer.is_server():
		return
	lobby.erase(id)
	_cancel_countdown()
	_sync_lobby_all()
	var p := players.get_node_or_null(str(id))
	if p:
		p.queue_free()
	if _intro_token > 0:
		_intro_waiting.erase(id)
		if id == spy_peer:
			if _intro_revealing:
				_back_to_lobby()
				return
			var remaining := [1]
			for peer in multiplayer.get_peers():
				if peer != id:
					remaining.append(peer)
			spy_peer = remaining.pick_random() if remaining.size() >= 2 else -1
			for peer in remaining:
				_set_run_role.rpc_id(peer, "spy" if peer == spy_peer else "hero")
		_try_role_reveal()
	_check_all_ready()


## Guest -> host: tell the host our display name (joins the roster with no hero picked).
@rpc("any_peer", "call_remote", "reliable")
func _register_name(player_name: String) -> void:
	if not multiplayer.is_server():
		return
	var id := multiplayer.get_remote_sender_id()
	var cls := -1
	if lobby.has(id):
		cls = lobby[id].cls
	lobby[id] = {"name": player_name.strip_edges().left(24), "cls": cls, "ready": false}
	if state == State.LOBBY and not _launching:
		_spawn_player(id)
	_cancel_countdown()
	_sync_lobby_all()


## Host: broadcast the roster (and the countdown, 0 = none).
func _sync_lobby_all() -> void:
	_sync_lobby.rpc(lobby, lobby_mode, _countdown)


## Host -> everyone: the lobby roster, mode and countdown.
@rpc("authority", "call_local", "reliable")
func _sync_lobby(roster: Dictionary, mode: String, countdown: int) -> void:
	lobby = roster
	lobby_mode = mode
	_countdown = countdown
	lobby_names = {}
	for id in roster:
		lobby_names[id] = roster[id].name
	if state == State.LOBBY:
		_refresh_lobby_header()
		var id := multiplayer.get_unique_id()
		var cls: int = roster.get(id, {}).get("cls", -1)
		if cls >= 0:
			Net.local_character = cls
		if hero_select.is_open():
			hero_select.refresh(lobby, lobby_mode, id, countdown)
		if _map_ui.visible:
			_refresh_lobby_map()


## Anyone -> host: pick a hero (only while not locked in).
@rpc("any_peer", "call_local", "reliable")
func request_hero(cls: int) -> void:
	var id := _sender()
	if not multiplayer.is_server() or state != State.LOBBY or _launching or not lobby.has(id):
		return
	if cls < 0 or cls >= PLAYER_SCRIPT.CLASSES.size() or lobby[id].ready or lobby[id].cls == cls:
		return
	lobby[id].cls = cls
	_sync_lobby_all()
	_reset_lobby_progress.rpc_id(id)
	var previous := players.get_node_or_null(str(id))
	if previous != null:
		players.remove_child(previous)
		previous.queue_free()
	_spawn_player(id)


@rpc("authority", "call_local", "reliable")
func _reset_lobby_progress() -> void:
	if state == State.LOBBY:
		Progress.reset()


## Anyone -> host: lock in (needs a pick) or step back out.
@rpc("any_peer", "call_local", "reliable")
func request_lock_in(on: bool) -> void:
	var id := _sender()
	if not multiplayer.is_server() or state != State.LOBBY or _launching or not lobby.has(id):
		return
	if on and lobby[id].cls < 0:
		return
	lobby[id].ready = on
	if not on:
		_cancel_countdown()
	_sync_lobby_all()
	_check_all_ready()


## Host: everyone locked in -> start the countdown.
func _check_all_ready() -> void:
	if not multiplayer.is_server() or state != State.LOBBY or _launching or _countdown > 0 or lobby.is_empty():
		return
	for id in lobby:
		if not lobby[id].ready or lobby[id].cls < 0:
			return
	_run_countdown()


func _run_countdown() -> void:
	_countdown_run += 1
	var run := _countdown_run
	for n in range(COUNTDOWN, 0, -1):
		_countdown = n
		_sync_lobby_all()
		await get_tree().create_timer(1.0).timeout
		if run != _countdown_run or state != State.LOBBY:
			return
	_countdown = 0
	_launch()


## Host: someone unreadied, left or joined during the countdown.
func _cancel_countdown() -> void:
	if _countdown > 0:
		_countdown = 0
		_countdown_run += 1


## Host: deal private roles and start the appropriate loading flow.
func _launch() -> void:
	_launching = true
	var ids := lobby.keys()
	var token := maxi(1, _countdown_run) if lobby_mode == "spy" else 0
	spy_peer = -1
	if lobby_mode == "spy" and ids.size() >= 2:
		spy_peer = ids[randi() % ids.size()]
	for id in ids:
		var role := ""
		if token > 0:
			_intro_waiting[id] = true
			role = "spy" if id == spy_peer else "hero"
		_begin_loading.rpc_id(id, lobby_mode, role, lobby[id].cls, token)
	if token > 0:
		_clear_actors()
		_enter_level.rpc(lobby_seed, [0], 0, 1, 1, "spy", token)
		await get_tree().create_timer(SPY_LOAD_TIMEOUT).timeout
		if _intro_token == token and not _intro_revealing:
			_back_to_lobby()
			_announce.rpc("Loading timed out. The party is back in the lobby.")
		return
	var run := _countdown_run
	await get_tree().create_timer(hero_select.LOAD_TIME).timeout
	if run != _countdown_run or state != State.LOBBY:
		return
	_launching = false
	if lobby_mode == "practice":
		_start_practice()
	else:
		_start_campaign(lobby_seed)


## Host -> one peer: your hero (and, in spy mode, your secret role). Only you are told your role.
@rpc("authority", "call_local", "reliable")
func _begin_loading(mode: String, role: String, cls: int, token := 0) -> void:
	_launching = true
	_close_lobby_panels()
	my_role = role
	if cls >= 0:
		Net.local_character = cls
	_intro_token = token
	if token > 0:
		ui_blockers["role_reveal"] = true
	hero_select.show_loading(mode, Net.local_character)


@rpc("any_peer", "call_local", "reliable")
func _report_spy_loaded(token: int) -> void:
	if not multiplayer.is_server() or token <= 0 or token != _intro_token or state != State.LEVEL:
		return
	_intro_waiting.erase(_sender())
	_try_role_reveal()


func _try_role_reveal() -> void:
	if _intro_token <= 0 or _intro_revealing or not _intro_waiting.is_empty():
		return
	var token := _intro_token
	_show_role_reveal.rpc(token)
	await get_tree().create_timer(ROLE_REVEAL.HOLD_TIME).timeout
	if _intro_token != token or state != State.LEVEL:
		return
	var peers := [1]
	peers.append_array(multiplayer.get_peers())
	peers.sort()
	for peer in peers:
		_spawn_player(peer)
	_finish_role_reveal.rpc(token)


@rpc("authority", "call_local", "reliable")
func _show_role_reveal(token: int) -> void:
	if token != _intro_token or token <= 0:
		return
	_intro_revealing = true
	hero_select.hide_loading()
	_role_reveal.reveal(my_role, Net.local_character)


@rpc("authority", "call_local", "reliable")
func _finish_role_reveal(token: int) -> void:
	if token != _intro_token or token <= 0:
		return
	_intro_token = 0
	_intro_revealing = false
	_launching = false
	_show_level_hud()
	if _role_reveal._root.visible:
		_role_reveal.fade_into_level()
		var run := _level_run
		await get_tree().create_timer(ROLE_REVEAL.FADE_TIME).timeout
		if run != _level_run:
			return
	ui_blockers.erase("role_reveal")


## Host -> owner: a late joiner's private role, independent of whether debug tools are enabled.
@rpc("authority", "call_local", "reliable")
func _set_run_role(role: String) -> void:
	my_role = role


## Host -> everyone: rebuild the tavern and reset the party for a new run.
@rpc("authority", "call_local", "reliable")
func _enter_lobby(seed_value: int) -> void:
	var from_level := state in [State.LEVEL, State.RESULTS]
	state = State.LOBBY
	lobby_seed = seed_value
	_spy_winner = ""
	my_role = ""
	spy_peer = -1
	_level_run += 1
	_launching = false
	_intro_token = 0
	_intro_waiting.clear()
	_intro_revealing = false
	_role_reveal.reset()
	ui_blockers.erase("role_reveal")
	_close_lobby_panels()
	_reset_systems()
	loot.forget_run()
	Progress.reset()
	_clear_projectiles()
	_main_menu.visible = false
	_copy_address.text = "Copy Address"
	_refresh_lobby_header()
	_hud.visible = false
	_prompt.visible = false
	_map_ui.visible = false
	hero_select.hide_loading()
	if from_level:
		# Draw the tavern once the old dungeon's queued deletions have finished.
		get_viewport().disable_3d = true
	arena.build_tavern()
	hero_select.set_xp_mode(xp_mode)
	if from_level:
		await get_tree().process_frame
		if state != State.LOBBY:
			return
	if multiplayer.is_server():
		_respawn_party()
	get_viewport().disable_3d = false


func _near_war_table(me: Node3D) -> bool:
	return me != null and me.global_position.distance_squared_to(arena.war_table_pos) <= 3.5 * 3.5


func _show_lobby_map() -> void:
	if state != State.LOBBY or _launching:
		return
	ui_blockers["war_table"] = true
	ui_open = true
	_map_ui.show_lobby(lobby_seed, lobby_mode, _lobby_header.get_rect().end.y + 8.0)
	_map_ui.show()
	_refresh_lobby_map()


func _refresh_lobby_map() -> void:
	var mine: Dictionary = lobby.get(multiplayer.get_unique_id(), {})
	_map_ui.set_lobby_ready(mine.get("ready", false), _countdown)


func _toggle_lobby_heroes() -> void:
	if state != State.LOBBY or _launching:
		return
	if hero_select.is_open():
		_close_lobby_panels()
		return
	if ui_blockers.has("war_table"):
		_close_lobby_panels()
	if not ui_blockers.is_empty():
		return
	ui_blockers["hero_picker"] = true
	ui_open = true
	hero_select.enter()
	hero_select.refresh(lobby, lobby_mode, multiplayer.get_unique_id(), _countdown)


func _close_lobby_panels() -> void:
	hero_select.exit()
	_map_ui.hide()
	ui_blockers.erase("war_table")
	ui_blockers.erase("hero_picker")
	ui_open = not ui_blockers.is_empty()


func _toggle_map_ready() -> void:
	var mine: Dictionary = lobby.get(multiplayer.get_unique_id(), {})
	var ready: bool = mine.get("ready", false)
	if not ready and mine.get("cls", -1) < 0:
		request_hero.rpc_id(1, Net.local_character)
	request_lock_in.rpc_id(1, not ready)


## Every peer, when a run screen opens: take down the lobby and the loading screen.
func _leave_lobby_ui() -> void:
	hero_select.exit()
	ui_blockers.erase("war_table")
	ui_blockers.erase("hero_picker")
	hero_select.hide_loading()
	_main_menu.visible = false


## Host: the address friends type to join (first private IPv4 of this machine).
func _host_address() -> String:
	var best := "127.0.0.1"
	for a: String in IP.get_local_addresses():
		if a.contains(":") or a.begins_with("127.") or a.begins_with("169.254."):
			continue
		if a.begins_with("192.168.") or a.begins_with("10.") or a.begins_with("172."):
			return a
		best = a
	return best


func _lobby_ip() -> String:
	return _lobby_address if multiplayer.is_server() else _joined_address


func _refresh_lobby_header() -> void:
	var mode: Dictionary = MENU_STYLE.MODES.get(lobby_mode, MENU_STYLE.MODES.campaign)
	_lobby_title.text = mode.name
	_lobby_title.add_theme_color_override("font_color", mode.accent)
	_lobby_info.text = "%s  ·  port %d  ·  %d/%d players" % [_lobby_ip(), Net.PORT, lobby.size(), Net.MAX_CLIENTS + 1]
	_lobby_info.tooltip_text = _lobby_info.text


## Host: return the party to the tavern with their hero picks.
func _back_to_lobby() -> void:
	if not multiplayer.is_server() or state in [State.MENU, State.LOBBY]:
		return
	_clear_actors()
	wave = 0
	for id in lobby:
		lobby[id].ready = false
	_countdown = 0
	_countdown_run += 1
	_enter_lobby.rpc(randi())
	_sync_lobby_all()


## Host: remove every player and enemy (the spawners despawn them on all peers).
func _clear_actors() -> void:
	for group in [players, enemies]:
		for n in group.get_children():
			group.remove_child(n)
			n.queue_free()


## Host: one player per party member, spawned into the current room.
func _respawn_party() -> void:
	var ids := lobby.keys()
	ids.sort()
	for id in ids:
		_spawn_player(id)


func _leave() -> void:
	Progress.reset()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	get_tree().reload_current_scene()


# ---------------------------------------------------------------- practice room

## Host only: start the practice room for everyone in the lobby.
func _start_practice() -> void:
	if not multiplayer.is_server():
		return
	_clear_actors()
	level_seed = randi()
	_spawn_rng.seed = level_seed
	wave = 0
	_enter_practice.rpc(level_seed, wave)
	_respawn_party()
	_next_wave()


## Host -> everyone (or a late joiner): build the practice room from the seed.
@rpc("authority", "call_local", "reliable")
func _enter_practice(seed_value: int, wave_number: int) -> void:
	state = State.PRACTICE
	_level_run += 1
	_reset_systems()
	_clear_projectiles()
	level_seed = seed_value
	wave = wave_number
	arena.build(seed_value)
	_show_level_hud()


func _show_level_hud() -> void:
	_launching = false
	_leave_lobby_ui()
	_map_ui.visible = false
	_prompt.visible = false
	_hud.visible = true
	_hud_label.visible = true
	# Esc leaves Practice. Dungeon exits, Campaign retreat votes, and wipes handle level transitions.
	_back_btn.visible = state == State.PRACTICE and multiplayer.is_server()
	_vote_btn.visible = vote.available()
	get_viewport().disable_3d = false


@rpc("authority", "call_remote", "reliable")
func _receive_wave(wave_number: int) -> void:
	wave = wave_number


func _spawn_player(id: int) -> void:
	if players.has_node(str(id)):
		return
	var p: Node3D = PLAYER_SCENE.instantiate()
	p.name = str(id)
	var cls: int = lobby.get(id, {}).get("cls", -1)
	if cls >= 0:
		p.character = cls
	players.add_child(p, true)


func _systems() -> Array:
	return [rooms, challenge, loot, revive, vote]


func _reset_systems() -> void:
	_portal_pending = false
	exit_open = false
	if _match_menu:
		_match_menu.close()
	if _character_menu:
		_character_menu.close()
	_ability_hud.close_cast_options()
	if imposter:
		imposter.reset(state == State.LOBBY)
	if hero_vision:
		hero_vision.reset()
	if debug_tools:
		debug_tools.reset()
	for sys in _systems():
		sys.reset()


## Host: spawn one enemy (replicated by the EnemySpawner). `setup` runs before it enters the tree
## (e.g. challenge.gd sets elite buffs there) so the spawn sync carries those values.
func spawn_enemy(kind: int, pos: Vector3, setup := Callable()) -> Node3D:
	var e: Node3D = ENEMY_SCENE.instantiate()
	e.kind = kind
	e.position = pos
	if setup.is_valid():
		setup.call(e)
	enemies.add_child(e, true)
	return e


## Host: enemy.gd calls this when an enemy dies (before XP is awarded).
func on_enemy_died(e: Node3D) -> void:
	enemy_died.emit(e)
	if state == State.LEVEL and lobby_mode == "spy" and not debug_tools.enabled and _map_ui.map.nodes[site_id].type == WORLD_MAP.Site.BOSS:
		if e.kind == ENEMY_SCRIPT.CHAMPION and rooms.tracks_enemy(LEVEL_GEN.end_chunk(level_layout), e):
			if site_id not in run_visited:
				run_visited.append(site_id)
			run_current = site_id
			finish_spy_match("hero")


func finish_spy_match(winner: String) -> void:
	if not multiplayer.is_server() or state != State.LEVEL or lobby_mode != "spy" or debug_tools.enabled or not _spy_winner.is_empty():
		return
	_spy_winner = winner
	_present_spy_result.call_deferred(_level_run, winner)


func _present_spy_result(level_run: int, winner: String) -> void:
	if state != State.LEVEL or level_run != _level_run:
		return
	_show_spy_result.rpc(winner)
	var result_run := _level_run
	await get_tree().create_timer(ROLE_REVEAL.RESULT_TIME).timeout
	if state == State.RESULTS and result_run == _level_run:
		_back_to_lobby()


@rpc("authority", "call_local", "reliable")
func _show_spy_result(winner: String, participated := true) -> void:
	state = State.RESULTS
	_spy_winner = winner
	_level_run += 1
	_reset_systems()
	_clear_projectiles()
	for actor in players.get_children() + enemies.get_children():
		actor.set_physics_process(false)
	_hud.hide()
	_prompt.hide()
	_map_ui.hide()
	_role_reveal.show_result(winner, my_role, Net.local_character, participated)


## Threat budget per wave, scaled by party size like the level generator (0.6 + 0.2 per player).
func _next_wave() -> void:
	if state != State.PRACTICE:
		return
	wave += 1
	_receive_wave.rpc(wave)
	var party := maxi(players.get_child_count(), 1)
	var budget := int(round((6 + wave * 3) * (0.6 + 0.2 * party)))
	var points: Array[Vector3] = arena.enemy_spawn_points()
	points.shuffle()
	var i := 0
	while budget >= 2 and i < points.size():
		var kind := _spawn_rng.randi() % 3
		var price: int = ENEMY_SCRIPT.cost(kind)
		if price > budget:
			kind = 0
			price = 2
		var e: Node3D = ENEMY_SCENE.instantiate()
		e.kind = kind
		var jitter := Vector3(_spawn_rng.randf_range(-0.6, 0.6), 0, _spawn_rng.randf_range(-0.6, 0.6))
		e.position = arena.free_point_near(points[i] + jitter, i, 0.9)
		enemies.add_child(e, true)
		budget -= price
		i += 1


func _in_combat() -> bool:
	return state == State.PRACTICE or (state == State.LOBBY and not _launching) or (
		state == State.LEVEL and _intro_token == 0 and _spy_winner.is_empty())


func _physics_process(_delta: float) -> void:
	if _intro_token > 0:
		return
	if multiplayer.is_server() and state == State.LEVEL and _spy_winner.is_empty():
		rooms.host_tick()
		revive.host_tick()
		return
	if not multiplayer.is_server() or state != State.PRACTICE or _wave_pending:
		return
	var alive := enemies.get_children().filter(func(e: Node) -> bool: return not e.is_dying())
	if alive.is_empty():
		_wave_pending = true
		var run := _level_run
		await get_tree().create_timer(WAVE_DELAY).timeout
		_wave_pending = false
		if run == _level_run:
			_next_wave()


## A player's sweep, resolved on the host. Called when the sweep starts; each enemy in reach is hit
## at the moment the weapon passes its angle (see SWINGS in player.gd).
@rpc("any_peer", "call_local", "reliable")
func request_melee(origin: Vector3, facing: Vector3, damage: int, swing: int = 0) -> void:
	if not multiplayer.is_server() or not _in_combat():
		return
	swing = clampi(swing, 0, PLAYER_SCRIPT.SWINGS.size() - 1)
	var spec: Dictionary = PLAYER_SCRIPT.SWINGS[swing]
	var fwd := Vector3(facing.x, 0.0, facing.z).normalized()
	var left := Vector3(fwd.z, 0.0, -fwd.x)  # character's local +X
	var attacker := _sender()
	var start: float = PLAYER_SCRIPT.swing_start(swing)
	for e in combat_targets(attacker):
		var to: Vector3 = e.global_position - origin
		to.y = 0.0
		var dist := to.length()
		if dist > spec.range:
			continue
		var t: float
		if dist < spec.inner:
			t = (start + PLAYER_SCRIPT.swing_end(swing)) / 2.0
		else:
			t = PLAYER_SCRIPT.swing_time_for(swing, rad_to_deg(atan2(to.dot(left), to.dot(fwd))))
			if t < 0.0:
				continue
		_delayed_hit(e, damage, t - start, attacker)


func _sender() -> int:
	var id := multiplayer.get_remote_sender_id()
	return 1 if id == 0 else id


func combat_targets(attacker: int) -> Array[Node]:
	var targets: Array[Node] = []
	if state == State.LOBBY:
		if is_instance_valid(arena.practice_dummy):
			targets.append(arena.practice_dummy)
		return targets
	for e in enemies.get_children():
		if not e.is_dying():
			targets.append(e)
	for p in players.get_children():
		if p.name.to_int() != attacker and not p.is_dead():
			targets.append(p)
	return targets


func combat_hit(target: Node3D, damage: int, attacker: int) -> void:
	if not multiplayer.is_server() or not _in_combat() or damage <= 0:
		return
	if state == State.LOBBY:
		if target == arena.practice_dummy:
			_show_dummy_hit.rpc(damage)
		return
	if target.get_parent() == enemies and not target.is_dying():
		target.apply_damage(damage, attacker)
	elif target.get_parent() == players and target.name.to_int() != attacker and not target.is_dead():
		var multiplier := 0.1
		if lobby_mode == "spy" and attacker == spy_peer:
			if imposter.is_berserk(attacker):
				multiplier = 1.0
			if imposter.lights_out():
				multiplier *= 1.5
		var amount := roundi(damage * multiplier)
		var source := players.get_node_or_null(str(attacker)) as Node3D
		if amount > 0 and source != null:
			target.receive_damage.rpc_id(target.name.to_int(), amount, source.global_position)


@rpc("authority", "call_local", "reliable")
func _show_dummy_hit(damage: int) -> void:
	if state == State.LOBBY and is_instance_valid(arena.practice_dummy):
		arena.practice_dummy.show_hit(damage)


## Barbarian whirlwind tick: everything within `radius` of `center` takes `damage`.
@rpc("any_peer", "call_local", "reliable")
func request_area(center: Vector3, radius: float, damage: int) -> void:
	if not multiplayer.is_server() or not _in_combat():
		return
	var attacker := _sender()
	for e in combat_targets(attacker):
		var d: Vector3 = e.global_position - center
		d.y = 0.0
		if d.length() <= radius + 0.5:
			combat_hit(e, damage, attacker)


## Rogue dash from -> to over `duration` s: every enemy within `width` of the line is hit as the rogue passes it.
@rpc("any_peer", "call_local", "reliable")
func request_dash(from: Vector3, to: Vector3, width: float, damage: int, duration: float) -> void:
	if not multiplayer.is_server() or not _in_combat():
		return
	var attacker := _sender()
	var seg := Vector2(to.x - from.x, to.z - from.z)
	var len2 := maxf(seg.length_squared(), 0.0001)
	for e in combat_targets(attacker):
		var rel := Vector2(e.global_position.x - from.x, e.global_position.z - from.z)
		var f := rel.dot(seg) / len2
		if f < -0.1 or f > 1.1:
			continue
		if (rel - seg * clampf(f, 0.0, 1.0)).length() <= width:
			_delayed_hit(e, damage, clampf(f, 0.0, 1.0) * duration, attacker)


## Knight parry: stun the enemy that was parried (by node name, the same on every peer).
@rpc("any_peer", "call_local", "reliable")
func request_stun(enemy_name: String, duration: float) -> void:
	if not multiplayer.is_server() or not _in_combat():
		return
	var e := enemies.get_node_or_null(NodePath(enemy_name))
	if e and not e.is_dying():
		e.stun(minf(duration, PLAYER_SCRIPT.PARRY_STUN))


## A player fires an arrow or missile: the host gives it an id and spawns it on every peer.
@rpc("any_peer", "call_local", "reliable")
func request_projectile(kind: int, origin: Vector3, dir: Vector3, damage: int) -> void:
	if not multiplayer.is_server() or not _in_combat():
		return
	_projectile_ids += 1
	_spawn_projectile.rpc(_projectile_ids, clampi(kind, 0, 2), origin, dir, damage, _sender())


@rpc("authority", "call_local", "reliable")
func _spawn_projectile(id: int, kind: int, origin: Vector3, dir: Vector3, damage: int, shooter: int) -> void:
	var p: Node3D = PROJECTILE_SCRIPT.new()
	p.name = "P%d" % id
	p.setup(id, kind, origin, dir, damage, shooter)
	if multiplayer.is_server():
		p.main = self
	_projectiles.add_child(p)


## Host: a projectile hit `target` (or a wall / its max range when target is null).
func projectile_hit(p: Node3D, target: Node3D) -> void:
	var at: Vector3 = p.global_position
	if target:
		at = Vector3(target.global_position.x, p.global_position.y, target.global_position.z)
		var blast: float = PROJECTILE_SCRIPT.STATS[p.kind].blast
		if blast > 0.0:
			for e in combat_targets(p.shooter):
				var d: Vector3 = e.global_position - target.global_position
				d.y = 0.0
				if d.length() <= blast:
					combat_hit(e, p.damage, p.shooter)
		else:
			combat_hit(target, p.damage, p.shooter)
	_end_projectile.rpc(p.id, at)


@rpc("authority", "call_local", "reliable")
func _end_projectile(id: int, at: Vector3) -> void:
	var p := _projectiles.get_node_or_null("P%d" % id)
	if p:
		p.finish(at)


func _clear_projectiles() -> void:
	for c in _projectiles.get_children():
		c.queue_free()


func _delayed_hit(e: Node3D, damage: int, delay: float, attacker: int) -> void:
	if delay > 0.0:
		await get_tree().create_timer(delay).timeout
	if is_instance_valid(e) and e.is_inside_tree():
		combat_hit(e, damage, attacker)


# ---------------------------------------------------------------- XP

## Host: an enemy died. Weighted: each attacker gets xp x their share of the damage (min 1).
## Shared: every party member gets the full xp.
func award_xp(xp: int, damage_by: Dictionary) -> void:
	if not multiplayer.is_server():
		return
	var gains := {}
	if xp_mode == XpMode.SHARED:
		for p in players.get_children():
			gains[p.name.to_int()] = xp
	else:
		var total := 0
		for id in damage_by:
			total += damage_by[id]
		if total <= 0:
			return
		for id in damage_by:
			if damage_by[id] > 0:
				gains[id] = maxi(1, int(round(xp * float(damage_by[id]) / total)))
	for id in gains:
		var p := players.get_node_or_null(str(id))
		if p:
			p.gain_xp.rpc_id(id, gains[id])


## Host -> everyone: XP split mode.
@rpc("authority", "call_local", "reliable")
func _set_xp_mode(mode: int) -> void:
	xp_mode = mode
	if hero_select:
		hero_select.set_xp_mode(mode)


func _update_xp_bar() -> void:
	if _xp_bar == null:
		return
	var need := Progress.xp_to_next(Progress.level)
	_xp_bar.max_value = need
	_xp_bar.value = Progress.xp
	_xp_label.text = "Lv %d   XP %d / %d" % [Progress.level, Progress.xp, need]


func _on_leveled_up(new_level: int) -> void:
	_toast.text = "Level %d" % new_level
	_toast.modulate.a = 1.0
	_toast.visible = true
	var tw := _toast.create_tween()
	tw.tween_interval(2.5)
	tw.tween_property(_toast, "modulate:a", 0.0, 0.6)


func _process(_delta: float) -> void:
	cam.apply_view(lobby_mode, my_role, state == State.LEVEL)
	_lobby_header.visible = state == State.LOBBY and not _launching
	if _lobby_header.visible:
		_change_character.text = "Close Picker" if hero_select.is_open() else "Change Character"
	if state in [State.MENU, State.RESULTS]:
		_ability_hud.update_player(null)
		_meters.hide()
		return
	var me := players.get_node_or_null(str(multiplayer.get_unique_id()))
	_ability_hud.update_player(me)
	var map_open: bool = rooms.minimap.big
	_meters.visible = me != null and state in [State.LEVEL, State.PRACTICE, State.LOBBY] and not map_open and not _launching and not ui_blockers.has("war_table") and not hero_select.is_open()
	_meters.position.y = _lobby_header.get_rect().end.y + 8.0 if state == State.LOBBY else 20.0
	_hud.visible = state in [State.LEVEL, State.PRACTICE, State.MAP] and not map_open and _intro_token == 0
	_control_help.text = "[%s] Character   ·   [%s] Map" % [Inputs.action_text("character_menu"), Inputs.action_text("map")]
	_hud_label.visible = state in [State.LEVEL, State.PRACTICE] and not loot.is_ui_open()
	if loot.is_ui_open():
		_toast.hide()
	if me:
		cam.target = me
		_hp_bar.max_value = me.max_hp
		_hp_bar.value = me.hp
		_mana_bar.max_value = me.max_mana
		_mana_bar.value = me.mana
	ui_open = state == State.MAP or not ui_blockers.is_empty()
	if state == State.LOBBY:
		_prompt.visible = not ui_open and not _launching and _near_war_table(me)
		_prompt.text = "[%s] War Table" % Inputs.action_text("interact")
		return
	if state == State.MAP:
		return
	if state == State.LEVEL:
		_update_level_hud(me)
		return
	var role := "Host" if multiplayer.is_server() else "Guest"
	_hud_label.text = "Practice room  ·  %s  ·  Wave %d  ·  Players %d  ·  Enemies %d  ·  Seed %d" % [
		role, wave, players.get_child_count(), enemies.get_child_count(), level_seed]


func _input(event: InputEvent) -> void:
	if not event.is_action_pressed("character_menu") or event.is_echo():
		return
	if state not in [State.LEVEL, State.PRACTICE, State.MAP] or ui_blockers.has("role_reveal") or ui_blockers.has("match_menu") or debug_tools.is_open():
		return
	var me := players.get_node_or_null(str(multiplayer.get_unique_id())) as Node3D
	if me == null:
		return
	if _character_menu == null:
		_character_menu = CHARACTER_MENU.new()
		_character_menu.main = self
		add_child(_character_menu)
	if _character_menu.is_open():
		_character_menu.close()
	else:
		_character_menu.show_for(me)
	get_viewport().set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
	if state == State.LOBBY and not _launching and not event.is_echo():
		var table_open := ui_blockers.has("war_table")
		var close_panel := event.is_action_pressed("ui_cancel") and (table_open or ui_blockers.has("hero_picker"))
		var click := event as InputEventMouseButton
		var click_outside := click != null and not click.pressed and click.button_index == MOUSE_BUTTON_LEFT and not _map_ui.get_global_rect().has_point(click.position)
		if close_panel or (table_open and (event.is_action_pressed("interact") or click_outside)):
			_close_lobby_panels()
			get_viewport().set_input_as_handled()
		elif event.is_action_pressed("interact") and not ui_open and _near_war_table(players.get_node_or_null(str(multiplayer.get_unique_id()))):
			_show_lobby_map()
			get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("ui_cancel"):
		if state in [State.LEVEL, State.PRACTICE] and _intro_token == 0 and not ui_open:
			_match_menu.open()
			get_viewport().set_input_as_handled()
	elif event.is_action_pressed("interact") and state == State.LEVEL and _prompt.visible and not ui_open:
		var me := players.get_node_or_null(str(multiplayer.get_unique_id()))
		if _interact_owner != null:
			_interact_owner.interact(me)
		elif multiplayer.is_server() and _at_open_exit(me) and not _portal_pending:
			_portal_pending = true
			get_viewport().set_input_as_handled()
			_finish_portal.call_deferred(_level_run)


# ---------------------------------------------------------------- UI

func _build_lobby_header() -> void:
	_lobby_header = PanelContainer.new()
	_lobby_header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_lobby_header.add_theme_stylebox_override("panel", MENU_STYLE.box(Color("221a14"), MENU_STYLE.PANEL_BORDER, 1, 6, 8))
	ui_layer.add_child(_lobby_header)
	_lobby_header.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	_lobby_header.offset_left = 12.0
	_lobby_header.offset_right = -12.0
	_lobby_header.offset_top = 8.0
	_lobby_header.hide()

	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 8)
	_lobby_header.add_child(row)
	var info := VBoxContainer.new()
	info.mouse_filter = Control.MOUSE_FILTER_IGNORE
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.add_theme_constant_override("separation", 1)
	row.add_child(info)
	_lobby_title = MENU_STYLE.label(info, "", MENU_STYLE.cinzel(), 17)
	_lobby_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_lobby_info = MENU_STYLE.label(info, "", MENU_STYLE.sans(), 15, MENU_STYLE.MUTED)
	_lobby_info.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_copy_address = MENU_STYLE.button(row, "Copy Address", false, 14, 36)
	_copy_address.pressed.connect(func() -> void:
		DisplayServer.clipboard_set(_lobby_ip())
		_copy_address.text = "Copied")
	_change_character = MENU_STYLE.button(row, "Change Character", true, 14, 36)
	_change_character.custom_minimum_size.x = 177.0
	_change_character.pressed.connect(_toggle_lobby_heroes)
	_leave_lobby_button = MENU_STYLE.button(row, "Leave Lobby", false, 14, 36)
	_leave_lobby_button.pressed.connect(_leave)


func _build_ui() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	ui_layer = layer

	# Main menu (Create / Join opens the tavern lobby).
	_main_menu = MAIN_MENU.new()
	_main_menu.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_main_menu.create_requested.connect(func(mode: String, player_name: String) -> void:
		lobby_mode = mode
		Net.host_game(player_name))
	_main_menu.join_requested.connect(func(address: String, player_name: String) -> void:
		_joined_address = address
		Net.join_game(address, player_name))
	layer.add_child(_main_menu)

	# Interaction prompt (bottom centre)
	_prompt = Label.new()
	_prompt.visible = false
	_prompt.add_theme_font_size_override("font_size", 22)
	_prompt.add_theme_color_override("font_outline_color", Color.BLACK)
	_prompt.add_theme_constant_override("outline_size", 8)
	_prompt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_prompt.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_prompt.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_prompt.offset_top = -179
	_prompt.offset_bottom = -144
	layer.add_child(_prompt)

	# HUD (HP + XP bottom-left in tavern and levels; level info only in levels)
	_hud = VBoxContainer.new()
	_hud.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	_hud.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_hud.offset_left = 20
	_hud.offset_bottom = -16
	_hud.visible = false
	layer.add_child(_hud)
	_meters = VBoxContainer.new()
	layer.add_child(_meters)
	_meters.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	_meters.position = Vector2(20, 20)
	_meters.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_meters.hide()
	_hp_bar = ProgressBar.new()
	_hp_bar.custom_minimum_size = Vector2(320, 22)
	_hp_bar.max_value = 100
	_hp_bar.show_percentage = false
	_hp_bar.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var hs := StyleBoxFlat.new()
	hs.bg_color = Color(0.75, 0.2, 0.18)
	_hp_bar.add_theme_stylebox_override("fill", hs)
	_hp_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_meters.add_child(_hp_bar)
	_mana_bar = ProgressBar.new()
	_mana_bar.custom_minimum_size = Vector2(320, 14)
	_mana_bar.max_value = 100
	_mana_bar.show_percentage = false
	_mana_bar.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var ms := StyleBoxFlat.new()
	ms.bg_color = Color(0.22, 0.42, 0.9)
	_mana_bar.add_theme_stylebox_override("fill", ms)
	_mana_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_meters.add_child(_mana_bar)
	_xp_bar = ProgressBar.new()
	_xp_bar.custom_minimum_size = Vector2(320, 10)
	_xp_bar.show_percentage = false
	_xp_bar.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var xs := StyleBoxFlat.new()
	xs.bg_color = Color(0.85, 0.65, 0.27)
	_xp_bar.add_theme_stylebox_override("fill", xs)
	_xp_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_meters.add_child(_xp_bar)
	_xp_label = Label.new()
	_xp_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_meters.add_child(_xp_label)
	_hud_label = Label.new()
	_hud_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hud.add_child(_hud_label)
	_control_help = Label.new()
	_control_help.modulate = Color(1, 1, 1, 0.7)
	_hud.add_child(_control_help)
	_back_btn = Button.new()
	_back_btn.text = "Back to lobby (Esc)"
	_back_btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_back_btn.pressed.connect(func() -> void:
		if state == State.PRACTICE:
			_back_to_lobby())
	_hud.add_child(_back_btn)
	_vote_btn = Button.new()
	_vote_btn.text = "Vote to run away (V)"
	_vote_btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_vote_btn.focus_mode = Control.FOCUS_NONE
	_vote_btn.visible = false
	_vote_btn.pressed.connect(func() -> void: vote.call_vote())
	_hud.add_child(_vote_btn)

	_ability_hud = ABILITY_HUD.new()
	layer.add_child(_ability_hud)

	# Level-up toast (top centre)
	_toast = Label.new()
	_toast.visible = false
	_toast.add_theme_font_size_override("font_size", 28)
	_toast.add_theme_color_override("font_color", Color(1, 0.85, 0.45))
	_toast.add_theme_color_override("font_outline_color", Color.BLACK)
	_toast.add_theme_constant_override("outline_size", 8)
	_toast.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_toast.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_toast.offset_top = 60
	layer.add_child(_toast)

	# Campaign map (full screen while choosing the next site)
	_map_ui = WORLD_MAP_UI.new()
	_map_ui.visible = false
	_map_ui.travel_requested.connect(_travel)
	_map_ui.abandon_requested.connect(_back_to_lobby)
	layer.add_child(_map_ui)
	layer.move_child(_toast, -1)

# ---------------------------------------------------------------- campaign (kingdom map + levels)

## Host: start a new run. Everyone sees the map; the party stands on the start banner.
func _start_campaign(seed_value: int = -1) -> void:
	if not multiplayer.is_server():
		return
	run_seed = randi() if seed_value < 0 else seed_value
	run_visited = [0]
	run_current = 0
	run_turn = 0  # turn 0 on the map also wipes the loot run memory on every peer (_enter_map)
	_open_map()


## Host: back to the map screen (after a site, a retreat or a new run).
func _open_map() -> void:
	_clear_actors()
	_enter_map.rpc(run_seed, run_visited, run_current, run_turn, lobby_mode)
	_respawn_party()


@rpc("authority", "call_local", "reliable")
func _enter_map(seed_value: int, visited: Array, current: int, turn: int, mode := "campaign") -> void:
	state = State.MAP
	_launching = false
	get_viewport().disable_3d = true  # The map covers the screen. Release the dungeon without drawing another 3D scene.
	lobby_mode = mode
	_level_run += 1
	_reset_systems()
	_clear_projectiles()
	run_seed = seed_value
	run_visited = visited
	run_current = current
	run_turn = turn
	if turn == 0:  # a new run: opened chests from an earlier run are forgotten
		loot.forget_run()
		Progress.reset()
	site_id = -1
	arena.clear()
	_leave_lobby_ui()
	_prompt.visible = false
	_hud.visible = true
	_hud_label.visible = false
	_back_btn.visible = false
	_vote_btn.visible = false
	_map_ui.visible = true
	_map_ui.turn = run_turn
	_map_ui.show_run(run_seed, run_visited, run_current, multiplayer.is_server(), maxi(lobby_names.size(), 1), lobby_mode)


## Host: the party travels to a site picked on the map.
func _travel(id: int) -> void:
	if not multiplayer.is_server() or state != State.MAP:
		return
	var map: Dictionary = _map_ui.map
	if not (id in WORLD_MAP.reachable(map, run_current, run_visited)):
		return
	run_turn += 1  # every node entered costs a turn (the level / site below sends it to everyone)
	var node: Dictionary = map.nodes[id]
	var kind := WORLD_MAP.level_kind(node.type)
	if kind >= 0:
		_start_level(id)
		return
	# Non-combat sites (placeholders until events, merchants and camps are designed).
	var region_n: int = node.region + 1
	match node.type:
		WORLD_MAP.Site.CACHE:
			_party_xp(SITE_XP[WORLD_MAP.Site.CACHE] * region_n)
			_announce.rpc("Supply cache: +%d XP for everyone" % (SITE_XP[WORLD_MAP.Site.CACHE] * region_n))
		WORLD_MAP.Site.CAMP:
			_party_xp(SITE_XP[WORLD_MAP.Site.CAMP] * region_n)
			_announce.rpc("The party rests at camp: +%d XP for everyone" % (SITE_XP[WORLD_MAP.Site.CAMP] * region_n))
		WORLD_MAP.Site.SHOP:
			_announce.rpc("A merchant (shops come later)")
		_:
			_announce.rpc("An event on the road (events come later)")
	_complete_site(id)


## Host: build a site's level on every peer and drop the party at its entry.
func _start_level(id: int) -> void:
	_clear_actors()
	_enter_level.rpc(run_seed, run_visited, run_current, id, run_turn, lobby_mode)
	_set_exit.rpc(false)
	_respawn_party()


@rpc("authority", "call_local", "reliable")
func _enter_level(seed_value: int, visited: Array, current: int, id: int, turn: int, mode := "campaign", intro := 0) -> void:
	state = State.LEVEL
	lobby_mode = mode
	_level_run += 1
	_reset_systems()
	_clear_projectiles()
	run_seed = seed_value
	run_visited = visited
	run_current = current
	run_turn = turn
	site_id = id
	_map_ui.turn = turn
	if _map_ui.map.is_empty() or _map_ui.run_seed != seed_value or _map_ui.game_mode != lobby_mode:
		_map_ui.show_run(seed_value, visited, current, multiplayer.is_server(), 1, lobby_mode)
	var node: Dictionary = _map_ui.map.nodes[id]
	var site_seed := WORLD_MAP.site_seed(seed_value, id)
	level_layout = LEVEL_GEN.generate(site_seed, WORLD_MAP.level_kind(node.type), node.region, lobby_mode)
	level_seed = site_seed
	arena.build_level(level_layout, site_seed)
	if intro > 0:
		_close_lobby_panels()
		await get_tree().process_frame
		await get_tree().create_timer(0.55).timeout
		if state == State.LEVEL and _intro_token == intro and not _intro_revealing:
			hero_select.loading_ready()
			_report_spy_loaded.rpc_id(1, intro)
		return
	_show_level_hud()


## Host -> everyone: the level's exit is open (shown as a glowing ring in the last room).
@rpc("authority", "call_local", "reliable")
func _set_exit(open: bool) -> void:
	exit_open = open
	arena.set_exit_open(open)


func _at_open_exit(player: Node3D) -> bool:
	return exit_open and player != null and arena.exit_marker != null and (
		player.global_position.distance_to(arena.exit_marker.global_position) < EXIT_RANGE)


## Finish once, outside input dispatch. An intervening retreat or level change cancels the request.
func _finish_portal(level_run: int) -> void:
	if state != State.LEVEL or level_run != _level_run:
		return
	_portal_pending = false
	if _at_open_exit(players.get_node_or_null("1")):
		_complete_site(site_id)


## Host: the party finished a site (level exit or a non-combat site).
func _complete_site(id: int) -> void:
	if not multiplayer.is_server():
		return
	var node: Dictionary = _map_ui.map.nodes[id]
	if node.type == WORLD_MAP.Site.BOSS and debug_tools.enabled:
		return
	if node.type == WORLD_MAP.Site.BOSS and lobby_mode == "spy":
		return
	if not (id in run_visited):
		run_visited.append(id)
	if node.type != WORLD_MAP.Site.MYSTERY:  # mystery sites are dead ends: continue from where we came
		run_current = id
	if node.type == WORLD_MAP.Site.BOSS:
		_announce.rpc("Castle Valdren falls. The kingdom is retaken!")
		_back_to_lobby()
		return
	_open_map()


## Host: leave the level without clearing it (run-away vote passed, party wipe). Run progress is kept, the
## site can be picked again (same layout, new mobs, opened chests stay opened; entering it costs a turn).
func _retreat(text := "The party retreats to the map") -> void:
	if not multiplayer.is_server() or state != State.LEVEL:
		return
	_announce.rpc(text)
	_open_map()


func _party_xp(xp: int) -> void:
	for p in players.get_children():
		p.gain_xp.rpc_id(p.name.to_int(), xp)


## Host -> everyone: a short message at the top of the screen.
@rpc("authority", "call_local", "reliable")
func _announce(text: String) -> void:
	_toast.text = text
	_toast.modulate.a = 1.0
	_toast.visible = true
	var tw := _toast.create_tween()
	tw.tween_interval(3.0)
	tw.tween_property(_toast, "modulate:a", 0.0, 0.6)


func _update_level_hud(me: Node3D) -> void:
	if level_layout.is_empty() or site_id < 0:
		return
	var node: Dictionary = _map_ui.map.nodes[site_id]
	var area: String = arena.chunk_name_at(me.global_position) if me else ""
	_vote_btn.text = vote.button_text()
	var enemy_label := "Enemies %d" % enemies.get_child_count()
	if hero_vision.active:
		var visible_enemies := enemies.get_children().filter(func(enemy: Node3D) -> bool: return enemy.visible)
		enemy_label = "Enemies in sight %d" % visible_enemies.size()
	_hud_label.text = "Turn %d  ·  %s  ·  %s  ·  %s  ·  %s  ·  Players %d" % [run_turn,
		WORLD_MAP.REGIONS[node.region].name, LEVEL_GEN.KIND_NAMES[level_layout.kind],
		area if area != "" else "on the road", enemy_label, players.get_child_count()]
	# The Imposter can consume a corpse, then normal revive, chest, and exit prompts take priority.
	_interact_owner = null
	var text := ""
	if me != null:
		for sys in [imposter, revive, loot]:
			text = sys.prompt(me)
			if text != "":
				_interact_owner = sys
				break
	if text == "" and _at_open_exit(me):
		text = "[%s]  Leave the level" % Inputs.action_text("interact") if multiplayer.is_server() else "Waiting for the host at the exit"
	_prompt.visible = text != "" and not rooms.minimap.big
	_prompt.text = text
