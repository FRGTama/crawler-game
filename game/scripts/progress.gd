extends Node
## Local player's progression for this session: level, XP, origin, stat-graph nodes.
## All stats come from the graph (origin + allocated nodes), like Path of Exile: no separate stat points.
## Lives in an autoload so it survives tavern <-> practice room (player nodes are re-spawned each time).
## Reset when you leave the session. Each player owns their own progression (trusted friends prototype).
## Chest rewards (rewards.gd) add gold, stat cards and relics on top of the graph.

signal changed
signal leveled_up(new_level: int)

const G := preload("res://scripts/stat_graph.gd")
const R := preload("res://scripts/rewards.gd")
const BASE := {hp = 100, crit = 5, mana = 100}

var level := 1
var xp := 0
var origin := 0
var allocated: Array = []           # node ids, includes the origin start node
var gold := 0
var stat_cards: Array = []          # stat card ids picked from chests (stack)
var relics: Array = []              # relic ids held (stack); a used Phoenix Feather is removed


func _ready() -> void:
	reset()


func reset() -> void:
	level = 1
	xp = 0
	origin = 0
	allocated = [G.start_node(origin)]
	gold = 0
	stat_cards = []
	relics = []
	changed.emit()


# ---------------------------------------------------------------- chest rewards

## Apply a reward card the local player picked (see rewards.gd).
func apply_card(card: Dictionary) -> void:
	match card.get("type", ""):
		"gold":
			gold += int(card.amount)
		"xp":
			add_xp(int(card.amount))
			return  # add_xp emits changed
		"stat":  # amount = rank: the card counts that many times
			if R.STAT_CARDS.has(card.id):
				for i in clampi(int(card.get("amount", 1)), 1, 3):
					stat_cards.append(card.id)
		"relic":
			if R.RELICS.has(card.id):
				relics.append(card.id)
	changed.emit()


## Sum of a relic special effect over every relic held (fx keys in rewards.gd: regen_hp, kill_hp, kill_mana).
func relic_fx(key: String) -> float:
	var total := 0.0
	for id in relics:
		total += R.RELICS[id].get("fx", {}).get(key, 0.0)
	return total


## relic id -> how many held, in pick order.
func relic_counts() -> Dictionary:
	var out := {}
	for id in relics:
		out[id] = out.get(id, 0) + 1
	return out


func has_revive_relic() -> bool:
	return relics.any(func(id: String) -> bool: return R.RELICS[id].get("revive", false))


## Uses up one revive relic. Returns false if there was none.
func use_revive_relic() -> bool:
	for i in relics.size():
		if R.RELICS[relics[i]].get("revive", false):
			relics.remove_at(i)
			changed.emit()
			return true
	return false


# ---------------------------------------------------------------- XP / levels

## XP needed to go from `lvl` to lvl+1: 50, 75, 100, ...
static func xp_to_next(lvl: int) -> int:
	return 25 + 25 * lvl


func add_xp(amount: int) -> void:
	xp += amount
	var gained := 0
	while xp >= xp_to_next(level):
		xp -= xp_to_next(level)
		level += 1
		gained += 1
	if gained > 0:
		leveled_up.emit(level)
	changed.emit()


# ---------------------------------------------------------------- points

func graph_points_total() -> int:
	return level + 1


func graph_points_left() -> int:
	return graph_points_total() - (allocated.size() - 1)


func set_origin(o: int) -> void:
	origin = o
	allocated = [G.start_node(o)]
	changed.emit()


func taken_gates() -> Array:
	return G.gates.filter(func(g): return g in allocated)


func is_locked(id: int) -> bool:
	if id in allocated:
		return false
	var n: Dictionary = G.nodes[id]
	if n.t == "gate":
		return taken_gates().size() >= 1
	if n.has("br"):
		return not (G.gates[n.br] in allocated) and taken_gates().size() >= 1
	return false


func can_allocate(id: int) -> bool:
	if id in allocated or graph_points_left() <= 0 or is_locked(id):
		return false
	for nb in G.adj[id]:
		if nb in allocated:
			return true
	return false


## A node can be refunded if everything else stays connected to the origin.
func can_refund(id: int) -> bool:
	var start := G.start_node(origin)
	if not (id in allocated) or id == start:
		return false
	var seen := {start: true}
	var stack := [start]
	while not stack.is_empty():
		var c: int = stack.pop_back()
		for nb in G.adj[c]:
			if nb != id and nb in allocated and not seen.has(nb):
				seen[nb] = true
				stack.append(nb)
	return seen.size() == allocated.size() - 1


func toggle_node(id: int) -> bool:
	if can_allocate(id):
		allocated.append(id)
	elif can_refund(id):
		allocated.erase(id)
	else:
		return false
	changed.emit()
	return true


# ---------------------------------------------------------------- stats

## All stat totals: base + origin + allocated nodes.
func stats() -> Dictionary:
	var t := BASE.duplicate()
	var add := func(st: Dictionary, times: float) -> void:
		for k in st:
			t[k] = t.get(k, 0.0) + st[k] * times
	add.call(G.ORIGINS[origin].st, 1.0)
	for id in allocated:
		add.call(G.nodes[id].st, 1.0)
	for id in stat_cards:
		add.call(R.STAT_CARDS[id].st, 1.0)
	for id in relics:
		add.call(R.RELICS[id].st, 1.0)
	return t


func keystones() -> Array:
	return allocated.filter(func(id): return G.nodes[id].t == "key")
