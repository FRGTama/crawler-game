extends Node
## Local player's progression for this session: level, XP, origin, stat-graph nodes.
## All stats come from the graph (origin + allocated nodes), like Path of Exile: no separate stat points.
## Lives in an autoload so it survives tavern <-> practice room (player nodes are re-spawned each time).
## Reset when you leave the session. Each player owns their own progression (trusted friends prototype).

signal changed
signal leveled_up(new_level: int)

const G := preload("res://scripts/stat_graph.gd")
const BASE := {hp = 100, crit = 5, mana = 100}

var level := 1
var xp := 0
var origin := 0
var allocated: Array = []           # node ids, includes the origin start node


func _ready() -> void:
	reset()


func reset() -> void:
	level = 1
	xp = 0
	origin = 0
	allocated = [G.start_node(origin)]
	changed.emit()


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
	return t


func keystones() -> Array:
	return allocated.filter(func(id): return G.nodes[id].t == "key")
