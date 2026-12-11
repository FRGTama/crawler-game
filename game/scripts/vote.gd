extends Node
## Run-away vote (child "Vote" of Main), CS2 vote style. Campaign levels only.
##
## Any player in the level calls it (V or the HUD button "Vote to run away (V)"); the caller counts as a
## yes. A window top-left shows "<name> called a vote: run away from this level", the Yes / No counts,
## the time left and the keys (F1 yes / F2 no, also clickable). Voters are every party member in the
## level (downed and skeleton players vote too); a disconnect shrinks the voter set, a late joiner joins it.
## Resolution (host):
##   everyone voted          -> at once, majority wins, a draw is discarded
##   time up, 1 not voted    -> majority of the votes cast wins (a draw is discarded)
##   time up, 2+ not voted   -> discarded
## Then nobody can call another vote for COOLDOWN s (a caller is told how long is left). A pass sends the
## party back to the map without clearing the site (main._retreat). Leaving the level clears the vote.
## Solo: the caller is everyone, so calling passes at once.
##
## Multiplayer: host-authoritative. call_vote() / cast(yes) ask the host (any_peer RPCs, sender checked
## against the voter set, one vote per player); the host broadcasts the whole state with _sync (late
## joiners get it from sync_to) and each peer counts the timer down locally between syncs.
##
## Contract: reset(), sync_to(peer_id) (Main calls them like the other level systems),
##   call_vote(), cast(yes), is_active(), button_text() (Main's HUD button), voters() (host).
## Tests: vote_time / cooldown_time (host, or `-- --vote-time=N --vote-cooldown=N`), last_outcome,
##   outcomes, refusals, window(), yes_button(), no_button().

const MS := preload("res://scripts/menu_style.gd")
const VOTE_TIME := 180.0      # seconds a vote stays open
const COOLDOWN := 10.0        # seconds after a vote before anyone can call another
const RESULT_SHOW := 3.0      # seconds the window shows the result of a failed / discarded vote
const WINDOW_W := 340.0
const YES_COLOR := Color("a6d494")
const NO_COLOR := Color("e0705f")

var main: Node
var vote_time := VOTE_TIME       # host setting (tests shorten it), sent with every sync
var cooldown_time := COOLDOWN    # host setting
# Host.
var _active := false
var _caller := 0
var _votes := {}                 # peer id -> true (yes) / false (no)
var _left := 0.0
var _cooldown := 0.0
var _sent_voters := 0            # voter count in the last broadcast (a late joiner or a leaver changes it)
var last_outcome := ""           # host, tests: "passed" | "failed" | "draw" | "discarded" (kept across reset)
var outcomes := 0                # host, tests: votes resolved so far
# Every peer (from _sync).
var active := false
var caller_name := ""
var votes := {}
var time_left := 0.0
var voter_count := 0
var cooldown_left := 0.0
var result_text := ""
var _result_t := 0.0
var refusals := 0                # tests: calls / votes the host refused for us
# UI.
var _window: PanelContainer
var _title: Label
var _timer: Label
var _line: Label
var _yes: Button
var _no: Button
var _footer: Label


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--vote-time="):
			vote_time = maxf(1.0, float(a.get_slice("=", 1)))
		elif a.begins_with("--vote-cooldown="):
			cooldown_time = maxf(0.0, float(a.get_slice("=", 1)))
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	_build_window.call_deferred()


func reset() -> void:
	_active = false
	_caller = 0
	_votes.clear()
	_left = 0.0
	_cooldown = 0.0
	active = false
	caller_name = ""
	votes = {}
	time_left = 0.0
	voter_count = 0
	cooldown_left = 0.0
	result_text = ""
	_result_t = 0.0
	_refresh()


func sync_to(peer: int) -> void:
	if multiplayer.is_server() and available():
		_sync.rpc_id(peer, _state())


func available() -> bool:
	return main != null and main.state == main.State.LEVEL and main.lobby_mode != "spy"


func is_active() -> bool:
	return active


## Host: the party members in the level (every player node of a connected peer, downed ones included).
func voters() -> Array:
	var peers := multiplayer.get_peers()
	var out: Array = []
	for p in main.players.get_children():
		if p.is_queued_for_deletion():
			continue
		var id: int = p.name.to_int()
		if id == multiplayer.get_unique_id() or id in peers:
			out.append(id)
	return out


func _name_of(id: int) -> String:
	var n: String = main.lobby_names.get(id, "")
	if n == "":
		var p: Node = main.players.get_node_or_null(str(id))
		n = p.display_name if p != null and p.display_name != "" else "Player %d" % id
	return n


# ---------------------------------------------------------------- local: keys, button

## Call a vote (V / HUD button). The host decides.
func call_vote() -> void:
	if available():
		_request_call.rpc_id(1)


## Vote yes / no on the running vote (F1 / F2 / the window buttons).
func cast(yes: bool) -> void:
	if available() and active and not votes.has(multiplayer.get_unique_id()):
		_request_vote.rpc_id(1, yes)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_echo() or not available():
		return
	if event.is_action_pressed("vote_call"):
		call_vote()
	elif active and event.is_action_pressed("vote_yes"):
		cast(true)
	elif active and event.is_action_pressed("vote_no"):
		cast(false)
	else:
		return
	get_viewport().set_input_as_handled()


## Text for Main's HUD button.
func button_text() -> String:
	if active:
		return "Vote running  ·  %s yes  ·  %s no" % [Inputs.action_text("vote_yes"), Inputs.action_text("vote_no")]
	if cooldown_left > 0.0:
		return "Vote to run away (%s)  ·  %d s" % [Inputs.action_text("vote_call"), ceili(cooldown_left)]
	return "Vote to run away (%s)" % Inputs.action_text("vote_call")


# ---------------------------------------------------------------- host

## Anyone -> host: call a run-away vote.
@rpc("any_peer", "call_local", "reliable")
func _request_call() -> void:
	if not multiplayer.is_server() or not available():
		return
	var from := _sender()
	if not (from in voters()):
		return
	if _active:
		_refuse(from, "A vote is already running")
		return
	if _cooldown > 0.0:
		_refuse(from, "You can call another vote in %d s" % ceili(_cooldown))
		return
	_active = true
	_caller = from
	_votes = {from: true}
	_left = vote_time
	_evaluate(false)


## Anyone -> host: my vote (one per player, voters only).
@rpc("any_peer", "call_local", "reliable")
func _request_vote(yes: bool) -> void:
	if not multiplayer.is_server() or not available():
		return
	var from := _sender()
	if not _active or not (from in voters()) or _votes.has(from):
		_refuse(from, "")
		return
	_votes[from] = yes
	_evaluate(false)


func _sender() -> int:
	var id := multiplayer.get_remote_sender_id()
	return multiplayer.get_unique_id() if id == 0 else id


func _refuse(peer: int, text: String) -> void:
	if peer == multiplayer.get_unique_id():
		_refused(text)
	else:
		_refused.rpc_id(peer, text)


@rpc("authority", "call_local", "reliable")
func _refused(text: String) -> void:
	refusals += 1
	if text != "":
		main._announce(text)


func _on_peer_disconnected(_id: int) -> void:
	if multiplayer.is_server() and _active:
		_evaluate.call_deferred(false)


## Host: count the votes and resolve when the rules say so; otherwise broadcast the state.
func _evaluate(timeout: bool) -> void:
	if not _active:
		return
	var vs := voters()
	for id in _votes.keys():
		if not (id in vs):
			_votes.erase(id)
	var yes := 0
	var no := 0
	for id in _votes:
		if _votes[id]:
			yes += 1
		else:
			no += 1
	var missing := 0
	for id in vs:
		if not _votes.has(id):
			missing += 1
	if missing == 0 or (timeout and missing == 1):
		if yes > no:
			_finish("passed", "Vote passed (Yes %d · No %d): the party runs away" % [yes, no])
		elif no > yes:
			_finish("failed", "Vote failed (Yes %d · No %d): the party stays" % [yes, no])
		else:
			_finish("draw", "Vote tied (Yes %d · No %d): discarded" % [yes, no])
	elif timeout:
		_finish("discarded", "Vote discarded: %d players did not vote" % missing)
	else:
		_sync.rpc(_state())


func _finish(outcome: String, text: String) -> void:
	_active = false
	_votes.clear()
	_cooldown = cooldown_time
	last_outcome = outcome
	outcomes += 1
	if outcome == "passed":
		main._retreat(text)  # back to the map: every peer resets the vote
		return
	var s := _state()
	s.result = text
	_sync.rpc(s)
	main._announce.rpc(text)


func _state() -> Dictionary:
	_sent_voters = voters().size()
	return {"active": _active, "caller": _name_of(_caller) if _active else "", "votes": _votes.duplicate(),
		"left": _left, "voters": voters().size(), "cooldown": _cooldown, "result": ""}


func _process(delta: float) -> void:
	if main == null:
		return
	if multiplayer.multiplayer_peer != null and multiplayer.is_server():
		if _cooldown > 0.0:
			_cooldown = maxf(0.0, _cooldown - delta)
		if _active and available():
			_left -= delta
			if _left <= 0.0:
				_left = 0.0
				_evaluate(true)
			elif voters().size() != _sent_voters:  # someone joined (their player just spawned) or left
				_evaluate(false)
	# Local countdowns between syncs.
	if active:
		time_left = maxf(0.0, time_left - delta)
	if cooldown_left > 0.0:
		cooldown_left = maxf(0.0, cooldown_left - delta)
	if _result_t > 0.0:
		_result_t -= delta
		if _result_t <= 0.0:
			result_text = ""
	_refresh()


# ---------------------------------------------------------------- every peer: state + window

## Host -> everyone (or a late joiner): the vote state.
@rpc("authority", "call_local", "reliable")
func _sync(s: Dictionary) -> void:
	active = s.active
	caller_name = s.caller
	votes = s.votes
	time_left = s.left
	voter_count = s.voters
	cooldown_left = s.cooldown
	if s.result != "":
		result_text = s.result
		_result_t = RESULT_SHOW
	elif active:
		result_text = ""
		_result_t = 0.0
	_refresh()


func yes_count() -> int:
	return votes.values().count(true)


func no_count() -> int:
	return votes.values().count(false)


func window() -> Control:
	return _window


func yes_button() -> Button:
	return _yes


func no_button() -> Button:
	return _no


## The window text (tests and screenshots read it).
func window_text() -> String:
	if _window == null:
		return ""
	return "%s | %s | %s | %s | %s | %s" % [_title.text, _timer.text, _line.text, _yes.text, _no.text, _footer.text]


func _build_window() -> void:
	if main == null or main.ui_layer == null or _window != null:
		return
	_window = PanelContainer.new()
	_window.name = "VoteWindow"
	var sb := MS.box(MS.PANEL, MS.PANEL_BORDER, 1, 6, 14)
	sb.border_width_left = 4
	sb.border_color = MS.GOLD
	_window.add_theme_stylebox_override("panel", sb)
	_window.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	_window.offset_left = 20
	_window.offset_top = 116
	_window.custom_minimum_size = Vector2(WINDOW_W, 0)
	_window.mouse_filter = Control.MOUSE_FILTER_STOP
	_window.visible = false
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	_window.add_child(box)
	var head := HBoxContainer.new()
	box.add_child(head)
	_title = MS.label(head, "Vote", MS.cinzel(), 13, MS.GOLD)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_timer = MS.label(head, "", MS.sans(true), 15, MS.TEXT)
	_line = MS.label(box, "", MS.sans(true), 17, MS.TEXT)
	_line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_line.custom_minimum_size = Vector2(WINDOW_W - 32, 0)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	box.add_child(row)
	_yes = _vote_button(row, YES_COLOR)
	_yes.pressed.connect(func() -> void: cast(true))
	_no = _vote_button(row, NO_COLOR)
	_no.pressed.connect(func() -> void: cast(false))
	_footer = MS.label(box, "", MS.sans(), 13, MS.MUTED)
	main.ui_layer.add_child(_window)
	_refresh()


func _vote_button(parent: Node, accent: Color) -> Button:
	var b := Button.new()
	b.custom_minimum_size = Vector2(0, 36)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_override("font", MS.sans(true))
	b.add_theme_font_size_override("font_size", 16)
	b.add_theme_stylebox_override("normal", MS.box(Color(0, 0, 0, 0.25), accent.darkened(0.35), 1, 4, 8))
	b.add_theme_stylebox_override("hover", MS.box(Color(accent, 0.12), accent, 1, 4, 8))
	b.add_theme_stylebox_override("pressed", MS.box(Color(accent, 0.22), accent, 1, 4, 8))
	b.add_theme_stylebox_override("disabled", MS.box(Color(0, 0, 0, 0.25), MS.PANEL_BORDER, 1, 4, 8))
	for k in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		b.add_theme_color_override(k, accent.lerp(MS.TEXT, 0.35))
	b.add_theme_color_override("font_disabled_color", accent.lerp(MS.DIM, 0.5))
	parent.add_child(b)
	return b


func _refresh() -> void:
	if _window == null:
		return
	var show := available() and (active or result_text != "")
	_window.visible = show
	if not show:
		return
	var me := multiplayer.get_unique_id()
	var mine = votes.get(me, null)
	if active:
		_title.text = "VOTE"
		var t := ceili(time_left)
		_timer.text = "%d:%02d" % [t / 60, t % 60]
		_line.text = "%s called a vote: run away from this level" % caller_name
	else:
		_title.text = "VOTE ENDED"
		_timer.text = ""
		_line.text = result_text
	_yes.text = "%s  Yes  %d" % [Inputs.action_text("vote_yes"), yes_count()]
	_no.text = "%s  No  %d" % [Inputs.action_text("vote_no"), no_count()]
	_yes.disabled = not active or mine != null
	_no.disabled = not active or mine != null
	# Your own vote stays lit.
	_yes.modulate = Color(1, 1, 1, 1.0 if mine == null or mine == true else 0.45)
	_no.modulate = Color(1, 1, 1, 1.0 if mine == null or mine == false else 0.45)
	if not active:
		_footer.text = "Next vote in %d s" % ceili(cooldown_left) if cooldown_left > 0.0 else ""
	elif mine == null:
		_footer.text = "Press %s or %s to vote  ·  %d of %d voted" % [Inputs.action_text("vote_yes"), Inputs.action_text("vote_no"), votes.size(), voter_count]
	else:
		_footer.text = "You voted %s  ·  %d of %d voted" % ["yes" if mine else "no", votes.size(), voter_count]
	_footer.visible = _footer.text != ""
