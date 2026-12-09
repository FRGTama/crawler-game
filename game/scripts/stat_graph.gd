extends RefCounted
## The passive stat graph (docs/03-character-build.md), ported from prototypes/stat-graph/index.html.
## 70 nodes: a 10-node core ring where origins start, three branches (Arcane, Finesse, Might),
## each with a gate, 4 approach nodes and 3 subclasses (3 path nodes, a notable on an alternate route,
## a keystone). Taking one gate locks the other branches. Same layout on every machine (no randomness).
## Numbers and names are placeholders.

const LABELS := {
	hp = ["Max HP", ""], mana = ["Mana", ""], armor = ["Armor", ""], dmg = ["Damage", "%"],
	crit = ["Crit chance", "%"], speed = ["Move speed", "%"], carry = ["Carry weight", "%"],
	heal = ["Healing", "%"], gold = ["Gold from loot", "%"], undead = ["Undead damage", "%"],
	light = ["Light radius", "%"], fire = ["Fire damage", "%"], cast = ["Cast speed", "%"],
	cold = ["Cold damage", "%"], chill = ["Chill duration", "%"], minion = ["Minion damage", "%"],
	minionhp = ["Minion HP", "%"], melee = ["Melee damage", "%"], aspd = ["Attack speed", "%"],
	block = ["Block chance", "%"], stealth = ["Stealth", "%"], bow = ["Bow damage", "%"],
	range = ["Range", "%"], parry = ["Parry chance", "%"], aura = ["Party damage aura", "%"],
	spell = ["Spell damage", "%"],
}
## Stats that already change gameplay. Everything else is shown but has no effect yet.
const WIRED := ["hp", "mana", "dmg", "melee", "spell", "bow", "crit", "speed", "armor", "aspd"]

const ORIGINS := [
	{name = "Monk", ring = 9, st = {mana = 20, heal = 10, armor = -5}, desc = "+20 mana, +10% healing, -5 armor. Starts near Arcane."},
	{name = "Grave-digger", ring = 1, st = {undead = 15, light = -20}, desc = "+15% undead damage, -20% light radius."},
	{name = "Hunter", ring = 3, st = {crit = 5, hp = -15}, desc = "+5% crit, -15 max HP. Starts near Finesse."},
	{name = "Deserter", ring = 5, st = {dmg = 8, gold = -15}, desc = "+8% damage, -15% gold from loot."},
	{name = "Miner", ring = 7, st = {carry = 20, speed = -5}, desc = "+20% carry weight, -5% move speed. Starts near Might."},
]
const RING := [["+10 max HP", {hp = 10}], ["+4% damage", {dmg = 4}], ["+8 mana", {mana = 8}],
	["+3 armor", {armor = 3}], ["+2% move speed", {speed = 2}]]
const BRANCHES := [
	{name = "Arcane", angle = -90.0, color = Color(0.36, 0.55, 1.0), gate = {mana = 15}, ap = [{spell = 5}, {mana = 10}], subs = [
		{name = "Pyromancer", s = ["fire", 8], s2 = ["cast", 4], f = ["Kindling", {fire = 12, cast = 3}], k = ["Inferno", "Burning spreads to nearby enemies. You take 10% of burn damage.", {fire = 20}]},
		{name = "Frost Witch", s = ["cold", 8], s2 = ["chill", 10], f = ["Hoarfrost", {cold = 12, chill = 10}], k = ["Absolute Zero", "Crits freeze enemies. -25% cast speed.", {cast = -25}]},
		{name = "Summoner", s = ["minion", 10], s2 = ["minionhp", 10], f = ["Grave Pact", {minion = 12, minionhp = 12}], k = ["Bone Legion", "+2 skeletons. Your own damage -30%.", {minion = 30, dmg = -30}]}]},
	{name = "Finesse", angle = 30.0, color = Color(0.25, 0.75, 0.5), gate = {crit = 3}, ap = [{crit = 2}, {speed = 3}], subs = [
		{name = "Assassin", s = ["crit", 3], s2 = ["stealth", 10], f = ["Shadowstep", {stealth = 15, crit = 2}], k = ["Ambush", "First hit from stealth always crits. -20 max HP.", {hp = -20}]},
		{name = "Ranger", s = ["bow", 8], s2 = ["range", 8], f = ["Quick Draw", {bow = 10, aspd = 4}], k = ["Eagle Eye", "+50% range. -30% melee damage.", {range = 50, melee = -30}]},
		{name = "Duelist", s = ["parry", 4], s2 = ["aspd", 4], f = ["Footwork", {parry = 5, speed = 3}], k = ["Riposte", "Parrying counters for 150% damage. -15 max HP.", {hp = -15}]}]},
	{name = "Might", angle = 150.0, color = Color(0.89, 0.33, 0.25), gate = {hp = 20}, ap = [{hp = 12}, {armor = 4}], subs = [
		{name = "Berserker", s = ["melee", 8], s2 = ["aspd", 4], f = ["Bloodlust", {melee = 12, hp = -5}], k = ["Blood Rage", "Below 50% HP: +40% damage. Potions heal half.", {}]},
		{name = "Guardian", s = ["armor", 6], s2 = ["block", 3], f = ["Shield Wall", {block = 5, armor = 8}], k = ["Bulwark", "No dodge roll. +30% block, taunts nearby enemies.", {block = 30}]},
		{name = "Warlord", s = ["aura", 5], s2 = ["hp", 10], f = ["Rally", {aura = 6, hp = 10}], k = ["War Banner", "Plant a banner: allies nearby +15% damage. -10% move speed.", {speed = -10}]}]},
]

static var _built := false
static var nodes: Array = []      # each: {id, t, pos: Vector2, br, sub, name, st, kd}
static var adj: Dictionary = {}   # id -> Array[int]
static var edges: Array = []      # [a, b]
static var ring: Array = []       # ring node ids (origins start on these)
static var gates: Array = []      # gate id per branch


static func ensure_built() -> void:
	if _built:
		return
	_built = true
	var add := func(o: Dictionary) -> int:
		o.id = nodes.size()
		nodes.append(o)
		adj[o.id] = []
		return o.id
	var link := func(a: int, b: int) -> void:
		edges.append([a, b])
		adj[a].append(b)
		adj[b].append(a)
	for k in 10:
		var a := -72.0 + 36.0 * k
		ring.append(add.call({t = "ring", pos = _p(150, a), angle = a, name = "Core node", st = RING[k % 5][1]}))
	for k in 10:
		link.call(ring[k], ring[(k + 1) % 10])
	for bi in BRANCHES.size():
		var b: Dictionary = BRANCHES[bi]
		var g: int = add.call({t = "gate", pos = _p(240, b.angle), br = bi, name = "Gate of " + b.name, st = b.gate})
		gates.append(g)
		var by_dist := ring.duplicate()
		by_dist.sort_custom(func(x, y): return _ang_dist(nodes[x].angle, b.angle) < _ang_dist(nodes[y].angle, b.angle))
		link.call(by_dist[0], g)
		link.call(by_dist[1], g)
		var ap := []
		for i in 4:
			ap.append(add.call({t = "ap", pos = _p(310, b.angle + [-27, -9, 9, 27][i]), br = bi, name = b.name + " approach", st = b.ap[i % 2]}))
		link.call(g, ap[1])
		link.call(g, ap[2])
		for i in 3:
			link.call(ap[i], ap[i + 1])
		var near := [[0, 1], [1, 2], [2, 3]]
		var paths := []
		for si in 3:
			var s: Dictionary = b.subs[si]
			var a: float = b.angle + [-36.0, 0.0, 36.0][si]
			var path := []
			for i in 3:
				var stat: Array = s.s2 if i == 1 else s.s
				var id: int = add.call({t = "node", pos = _p([385, 450, 515][i], a), br = bi, sub = s.name, name = s.name, st = {stat[0]: stat[1]}})
				if i > 0:
					link.call(path[i - 1], id)
				path.append(id)
			for k in near[si]:
				link.call(ap[k], path[0])
			var f: int = add.call({t = "fork", pos = _p(450, a + (-10.0 if si == 0 else 10.0)), br = bi, sub = s.name, name = s.f[0], st = s.f[1]})
			link.call(path[0], f)
			link.call(f, path[2])
			var key: int = add.call({t = "key", pos = _p(585, a), br = bi, sub = s.name, name = s.k[0], kd = s.k[1], st = s.k[2]})
			link.call(path[2], key)
			paths.append(path)
		for i in 2:
			link.call(paths[i][2], paths[i + 1][2])


static func _p(r: float, deg: float) -> Vector2:
	return Vector2(cos(deg_to_rad(deg)), sin(deg_to_rad(deg))) * r


static func _ang_dist(a: float, b: float) -> float:
	return absf(fposmod(a - b + 540.0, 360.0) - 180.0)


static func start_node(origin: int) -> int:
	ensure_built()
	return ring[ORIGINS[origin].ring]


## Human-readable "+8% fire damage, +3% cast speed".
static func describe(st: Dictionary) -> String:
	var parts := []
	for k in st:
		var v: float = st[k]
		var lab: Array = LABELS.get(k, [k, ""])
		var sign := "+" if v > 0 else ""
		if lab[1] == "%":
			parts.append("%s%s%% %s" % [sign, str(v), String(lab[0]).to_lower()])
		else:
			parts.append("%s%s %s" % [sign, str(v), lab[0]])
	return ", ".join(parts)
