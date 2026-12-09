extends RefCounted
## Level layout generator (port of prototypes/world-map-canvas/Level.dc.html `gen()`, docs/05-level-design.md).
## A level is a chain of chunks on a 7x7 grid: a self-avoiding main path biased forward (east),
## plus 1-2 side branches. Big rubble rooms are "challenge" rooms (sealed mob waves, challenge.gd). arena.gd builds the 3D rooms from this layout.
## Same seed -> same layout on every peer.

enum Kind { LEVEL, MINI_BOSS, MYSTERY, FINAL_BOSS }

const KIND_NAMES := ["Level", "Mini boss", "Mystery", "Final boss"]
const GRID := 7
const PATH_LEN := [6, 7, 4, 8]
const SIDE_COUNT := [2, 1, 1, 2]
const DIRS := [Vector2i(1, 0), Vector2i(0, 1), Vector2i(0, -1), Vector2i(-1, 0)]
const REGION_MULT := [1.0, 1.3, 1.6]
## Threat base per chunk role (docs/05). THREAT_SCALE turns it into enemy points (minion 2, rogue 3,
## warrior 4, champion 12); tune here if fights feel too thin or too crowded.
const THREAT_BASE := {
	"entry": 0, "checkpoint": 0, "corridor": 2, "ambush": 4, "arena": 6, "challenge": 5, "loot": 2, "secret": 3,
	"exit": 1, "boss": 12, "shrine": 0, "reviveshrine": 0, "hiddenboss": 14, "finalboss": 20,
}
const THREAT_SCALE := 2.0
const REVIVE_SHRINE_CHANCE := 0.5  # a level's second side room is a revive shrine instead of a secret room
const BOSS_ROLES := ["boss", "hiddenboss", "finalboss"]

## Chunk names per region (docs/05).
const LIBRARY := [
	{"entry": ["Ash road camp"], "corridor": ["Ash road", "Charred hedgerow", "Sunken lane"],
		"ambush": ["Collapsed barn", "Burned orchard"], "arena": ["Ruined watchtower yard", "Mill square"],
		"challenge": ["Wheat field battlefield", "Burned pasture"], "checkpoint": ["Wayside shrine"],
		"loot": ["Abandoned granary"], "secret": ["Smuggler cellar"], "exit": ["March gate"],
		"boss": ["Fort courtyard"], "shrine": ["Ember shrine"], "hiddenboss": ["Collapsed mine shaft"],
		"finalboss": ["Fort keep"], "reviveshrine": ["Ember well"]},
	{"entry": ["Ferry landing"], "corridor": ["Bog causeway", "Reed maze", "Plank walk"],
		"ambush": ["Fisher huts", "Drowned grove"], "arena": ["Flooded mill floor", "Chapel yard"],
		"challenge": ["Mire clearing", "Tidal flats"], "checkpoint": ["Lantern buoy"], "loot": ["Sunken cart"],
		"secret": ["Eel grotto"], "exit": ["Sluice gate"], "boss": ["Keep cistern"], "shrine": ["Drowned saint"],
		"hiddenboss": ["Abbey undercroft"], "finalboss": ["Saltmere hall"], "reviveshrine": ["Saint's spring"]},
	{"entry": ["Kingsroad camp"], "corridor": ["Burned street", "Crypt hall", "Barracks row"],
		"ambush": ["Tannery alleys", "Collapsed bridge"], "arena": ["Cathedral nave", "Gatehouse yard"],
		"challenge": ["Market square", "Parade ground"], "checkpoint": ["Loyalist safehouse"],
		"loot": ["Royal armoury"], "secret": ["Bell tower"], "exit": ["Inner gate"], "boss": ["Herald's court"],
		"shrine": ["Fallen king's altar"], "hiddenboss": ["Ossuary"], "finalboss": ["Throne room"], "reviveshrine": ["Chapel of mending"]},
]


## Returns {kind, region, chunks: Array[Dictionary], links: Array[[a, b, main]], end_role}.
## chunk: {id, cell: Vector2i, main: bool, index, role, name, threat}
## threat is the base value; scale it with threat_budget() for the party size.
static func generate(seed_value: int, kind: int, region: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	kind = clampi(kind, 0, 3)
	region = clampi(region, 0, 2)
	var length: int = PATH_LEN[kind]
	var path: Array[Vector2i] = []
	for tries in 200:
		path = _walk(rng, length)
		if path.size() == length:
			break
	var used := {}
	for c in path:
		used[c] = true
	var chunks: Array = []
	for i in path.size():
		chunks.append({"id": i, "cell": path[i], "main": true, "index": i, "role": "", "name": "", "threat": 0})
	var links: Array = []
	for i in range(1, chunks.size()):
		links.append([i - 1, i, true])
	var sides := 0
	for t in 40:
		if sides >= SIDE_COUNT[kind] or chunks.size() < 3:
			break
		var from: Dictionary = chunks[1 + rng.randi() % (length - 2)]
		var opts: Array[Vector2i] = []
		for d in DIRS:
			var c: Vector2i = from.cell + d
			if _free(c, used):
				opts.append(c)
		if opts.is_empty():
			continue
		var c := opts[rng.randi() % opts.size()]
		used[c] = true
		chunks.append({"id": chunks.size(), "cell": c, "main": false, "index": sides, "role": "", "name": "", "threat": 0})
		links.append([from.id, chunks.size() - 1, false])
		sides += 1
	# Roles.
	var mains := chunks.filter(func(c: Dictionary) -> bool: return c.main)
	mains[0].role = "entry"
	var end_role: String = ["exit", "boss", "shrine" if rng.randf() < 0.5 else "hiddenboss", "finalboss"][kind]
	mains[mains.size() - 1].role = end_role
	if mains.size() >= 6:
		mains[(mains.size() - 1) / 2].role = "checkpoint"
	var prev := ""
	for c in mains:
		if c.role != "":
			prev = c.role
			continue
		var pool := [["corridor", 40], ["ambush", 30], ["arena", 30], ["challenge", 18]].filter(func(r: Array) -> bool:
			return r[0] != prev and not (r[0] == "arena" and prev == "challenge") and not (r[0] == "challenge" and prev == "arena"))
		var total := 0
		for r in pool:
			total += r[1]
		var x := rng.randf() * total
		var role: String = pool[0][0]
		for r in pool:
			x -= r[1]
			if x < 0.0:
				role = r[0]
				break
		c.role = role
		prev = role
	if mains.size() > 3 and not mains.any(func(c: Dictionary) -> bool: return c.role == "arena"):
		var cand := mains.filter(func(c: Dictionary) -> bool: return c.role in ["corridor", "ambush", "challenge"])
		if not cand.is_empty():
			cand[rng.randi() % cand.size()].role = "arena"
	# Side rooms: the first is a loot room; a second is a secret room or a revive shrine (teammates trade
	# their own HP and mana to raise a fallen player, see revive.gd).
	for c in chunks:
		if not c.main:
			c.role = "loot" if c.index == 0 else ("reviveshrine" if rng.randf() < REVIVE_SHRINE_CHANCE else "secret")
	var lib: Dictionary = LIBRARY[region]
	for c in chunks:
		var names: Array = lib[c.role]
		c.name = names[rng.randi() % names.size()]
		c.threat = THREAT_BASE[c.role]
	return {"kind": kind, "region": region, "chunks": chunks, "links": links, "end_role": end_role}


## Enemy points for a chunk: base x region multiplier x party scale (0.6 + 0.2 per player) x THREAT_SCALE.
static func threat_budget(base: int, region: int, players: int) -> int:
	return int(round(base * REGION_MULT[clampi(region, 0, 2)] * (0.6 + 0.2 * maxi(players, 1)) * THREAT_SCALE))


## Rough play time in minutes (docs/05: 1.1 per main chunk, 0.7 per side chunk, +2 for boss ends).
static func estimated_minutes(layout: Dictionary) -> float:
	var m := 0.0
	for c in layout.chunks:
		m += 1.1 if c.main else 0.7
	if layout.end_role in BOSS_ROLES:
		m += 2.0
	return m


static func _free(c: Vector2i, used: Dictionary) -> bool:
	return c.x >= 0 and c.y >= 0 and c.x < GRID and c.y < GRID and not used.has(c)


## Self-avoiding walk from the west edge, biased east (forward).
static func _walk(rng: RandomNumberGenerator, length: int) -> Array[Vector2i]:
	var p: Array[Vector2i] = [Vector2i(0, rng.randi() % GRID)]
	var used := {p[0]: true}
	while p.size() < length:
		var cur: Vector2i = p[p.size() - 1]
		var opts: Array[Vector2i] = []
		for d in DIRS:
			if _free(cur + d, used):
				opts.append(cur + d)
		if opts.is_empty():
			break
		var nxt := opts[rng.randi() % opts.size()]
		var fwd := opts.filter(func(o: Vector2i) -> bool: return o.x > cur.x)
		if rng.randf() < 0.55 and not fwd.is_empty():
			nxt = fwd[0]
		p.append(nxt)
		used[nxt] = true
	return p
