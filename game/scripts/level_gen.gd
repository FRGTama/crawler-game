extends RefCounted
## Level layout generator (port of prototypes/world-map-canvas/Level.dc.html `gen()`, docs/05-level-design.md).
## A level is a chain of chunks ("areas") on a 7x7 grid: a self-avoiding main path biased forward (east),
## plus 1-2 side branches. Big rubble areas are "challenge" areas (sealed mob waves, challenge.gd). Every level
## has exactly one "reviveshrine" area (sacrificial altar, revive.gd) two areas before the end area.
## arena.gd builds the open, cave-like 3D level from this layout (irregular areas meeting through wide openings).
## Same seed -> same layout on every peer. Difficulty scales with the run's turn (turn_mult), not the region:
## the region only picks names and visuals.

enum Kind { LEVEL, MINI_BOSS, MYSTERY, FINAL_BOSS }

const KIND_NAMES := ["Level", "Mini boss", "Mystery", "Final boss"]
const GRID := 7
const PATH_LEN := [6, 7, 4, 8]
const SIDE_COUNT := [4, 3, 2, 4]   # side areas branching off the main path (open, sprawling levels)
const SPY_PATH_LEN := 8           # first two Spy levels: 8 main + 5 side areas, versus campaign's 6 + 4
const SPY_SIDE_COUNT := 5
const SPY_FINAL_PATH_LEN := 4     # entry -> altar -> combat room -> boss (no side areas)
const LOOP_CHANCE := 0.55          # chance to link two grid-neighbour areas that aren't linked yet (loops, Dungeon Souls style)
const SIDE_COMBAT := [["ambush", 50], ["arena", 30], ["corridor", 20]]  # roles for side areas after loot + secret
const DIRS := [Vector2i(1, 0), Vector2i(0, 1), Vector2i(0, -1), Vector2i(-1, 0)]
const TURN_STEP := 0.07     # threat multiplier per turn after the first (turn 10 ~ x1.63, the old region-3 value)
const TURN_MULT_MAX := 2.2  # reached at turn 19
const SHRINE_BACK := 2      # the revive shrine area sits this many areas (graph distance) before the end area
## Threat base per chunk role (docs/05). THREAT_SCALE turns it into enemy points (minion 2, rogue 3,
## warrior 4, champion 12); tune here if fights feel too thin or too crowded.
const THREAT_BASE := {
	"entry": 0, "corridor": 2, "ambush": 4, "arena": 6, "challenge": 5, "loot": 2, "secret": 3,
	"exit": 1, "boss": 12, "shrine": 0, "reviveshrine": 0, "hiddenboss": 14, "finalboss": 20,
}
const THREAT_SCALE := 2.0
const BOSS_ROLES := ["boss", "hiddenboss", "finalboss"]

## Chunk names per region (docs/05).
const LIBRARY := [
	{"entry": ["Ash road camp"], "corridor": ["Ash road", "Charred hedgerow", "Sunken lane"],
		"ambush": ["Collapsed barn", "Burned orchard"], "arena": ["Ruined watchtower yard", "Mill square"],
		"challenge": ["Wheat field battlefield", "Burned pasture"],
		"loot": ["Abandoned granary"], "secret": ["Smuggler cellar"], "exit": ["March gate"],
		"boss": ["Fort courtyard"], "shrine": ["Ember shrine"], "hiddenboss": ["Collapsed mine shaft"],
		"finalboss": ["Fort keep"], "reviveshrine": ["Ember well"]},
	{"entry": ["Ferry landing"], "corridor": ["Bog causeway", "Reed maze", "Plank walk"],
		"ambush": ["Fisher huts", "Drowned grove"], "arena": ["Flooded mill floor", "Chapel yard"],
		"challenge": ["Mire clearing", "Tidal flats"], "loot": ["Sunken cart"],
		"secret": ["Eel grotto"], "exit": ["Sluice gate"], "boss": ["Keep cistern"], "shrine": ["Drowned saint"],
		"hiddenboss": ["Abbey undercroft"], "finalboss": ["Saltmere hall"], "reviveshrine": ["Saint's spring"]},
	{"entry": ["Kingsroad camp"], "corridor": ["Burned street", "Crypt hall", "Barracks row"],
		"ambush": ["Tannery alleys", "Collapsed bridge"], "arena": ["Cathedral nave", "Gatehouse yard"],
		"challenge": ["Market square", "Parade ground"],
		"loot": ["Royal armoury"], "secret": ["Bell tower"], "exit": ["Inner gate"], "boss": ["Herald's court"],
		"shrine": ["Fallen king's altar"], "hiddenboss": ["Ossuary"], "finalboss": ["Throne room"], "reviveshrine": ["Chapel of mending"]},
]


## Returns {kind, region, chunks: Array[Dictionary], links: Array[[a, b, main]], end_role}.
## chunk: {id, cell: Vector2i, main: bool, index, role, name, threat}
## threat is the base value; scale it with threat_budget() for the party size.
static func generate(seed_value: int, kind: int, region: int, mode := "campaign") -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	kind = clampi(kind, 0, 3)
	region = clampi(region, 0, 2)
	var length: int = PATH_LEN[kind]
	var side_count: int = SIDE_COUNT[kind]
	var spy_final := mode == "spy" and kind == Kind.FINAL_BOSS
	if mode == "spy":
		length = SPY_FINAL_PATH_LEN if spy_final else SPY_PATH_LEN
		side_count = 0 if spy_final else SPY_SIDE_COUNT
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
		if sides >= side_count or chunks.size() < 3:
			break
		var from: Dictionary = chunks[1 + rng.randi() % (length - 2)]
		if mode == "spy":
			# Extend a side branch when a tight main path has no space left. Keep entry, exit and the
			# secret area as leaves; Spy's two opening levels consistently get all five side areas.
			var available := chunks.filter(func(c: Dictionary) -> bool:
				return (c.id not in [0, length - 1] and (c.main or c.index != 1) and
					DIRS.any(func(d: Vector2i) -> bool: return _free(c.cell + d, used))))
			if available.is_empty():
				break
			from = available[rng.randi() % available.size()]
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
	# Revive shrine: SHRINE_BACK areas before the end along the main path (never the entry). On a path too short
	# for that, the closest spot: a side area hung off the area just before the end (or off the entry).
	var shrine_at := mains.size() - 1 - SHRINE_BACK
	if shrine_at >= 1:
		mains[shrine_at].role = "reviveshrine"
	else:
		var host: Dictionary = mains[maxi(mains.size() - 2, 0)]
		for d in DIRS:
			var c: Vector2i = host.cell + d
			if _free(c, used):
				used[c] = true
				chunks.append({"id": chunks.size(), "cell": c, "main": false, "index": -1, "role": "reviveshrine",
					"name": "", "threat": 0})
				links.append([host.id, chunks.size() - 1, false])
				break
	if spy_final:
		mains[2].role = "arena"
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
	# Side areas: the first is a loot area, a second a secret area, any more are fights.
	for c in chunks:
		if not c.main and c.role == "":
			if c.index == 0:
				c.role = "loot"
			elif c.index == 1:
				c.role = "secret"
			else:
				var roll := rng.randi() % 100
				for r in SIDE_COMBAT:
					roll -= r[1]
					if roll < 0:
						c.role = r[0]
						break
	# Loops: link some grid-neighbour areas that aren't linked yet, so the level is a web of open halls
	# rather than one chain. The end area, the area before it and secret areas keep their single way in
	# (the shrine stays exactly SHRINE_BACK areas from the end).
	var end_id: int = mains[mains.size() - 1].id
	var guard := {end_id: true}
	if mains.size() >= 2:
		guard[mains[mains.size() - 2].id] = true
	var by_cell := {}
	for c in chunks:
		by_cell[c.cell] = c
	var linked := {}
	for l in links:
		linked[Vector2i(mini(l[0], l[1]), maxi(l[0], l[1]))] = true
	for c in chunks:
		for d in [Vector2i(1, 0), Vector2i(0, 1)]:
			var o: Dictionary = by_cell.get(c.cell + d, {})
			if o.is_empty():
				continue
			var key := Vector2i(mini(c.id, o.id), maxi(c.id, o.id))
			if linked.has(key) or guard.has(c.id) or guard.has(o.id) or "secret" in [c.role, o.role]:
				continue
			if not spy_final and rng.randf() < LOOP_CHANCE:
				links.append([c.id, o.id, false])
				linked[key] = true
	var lib: Dictionary = LIBRARY[region]
	for c in chunks:
		var names: Array = lib[c.role]
		c.name = names[rng.randi() % names.size()]
		c.threat = THREAT_BASE[c.role]
	return {"kind": kind, "region": region, "chunks": chunks, "links": links, "end_role": end_role}


## Difficulty multiplier for the run's turn (main.run_turn: +1 per map node entered). Turn 0 and 1 = 1.0.
static func turn_mult(turn: int) -> float:
	return minf(1.0 + TURN_STEP * maxi(turn - 1, 0), TURN_MULT_MAX)


## Enemy points for a chunk: base x turn multiplier x party scale (0.6 + 0.2 per player) x THREAT_SCALE.
static func threat_budget(base: int, turn: int, players: int) -> int:
	return int(round(base * turn_mult(turn) * (0.6 + 0.2 * maxi(players, 1)) * THREAT_SCALE))


## Area-graph distance (number of links) from chunk `from` to every chunk: {id: distance}.
static func graph_distances(layout: Dictionary, from: int) -> Dictionary:
	var dist := {from: 0}
	var frontier := [from]
	while not frontier.is_empty():
		var cur: int = frontier.pop_front()
		for l in layout.links:
			for k in 2:
				if l[k] == cur and not dist.has(l[1 - k]):
					dist[l[1 - k]] = dist[cur] + 1
					frontier.append(l[1 - k])
	return dist


## The chunk id of the level's end area (exit / boss / shrine / hidden boss / final boss).
static func end_chunk(layout: Dictionary) -> int:
	var last := 0
	for c in layout.chunks:
		if c.main:
			last = c.id
	return last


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
