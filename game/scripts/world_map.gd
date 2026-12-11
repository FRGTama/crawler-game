extends RefCounted
## Kingdom map generator (port of prototypes/world-map-canvas/Generator.dc.html `gen()`, docs/04-world-map.md).
## Region outlines and strongholds are fixed; sites, routes and site types roll from the run seed.
## Same seed -> same map on every peer. Coordinates are map units (about 1000 x 850).

enum Site { START, LEVEL, EVENT, SHOP, CACHE, CAMP, MINI, BOSS, MYSTERY }

const SITE_NAMES := ["Party start", "Level", "Event", "Merchant", "Supply cache", "Camp", "Mini boss", "Final boss", "Mystery site"]
const SITE_ICONS := ["S", "L", "E", "$", "+", "C", "M", "B", "?"]  # map letters (the default font has no symbol glyphs)

const REGIONS := [
	{
		"name": "The Ashen March", "place": "Fort Greywall", "boss": Vector2(380, 470), "entry": Vector2(210, 800),
		"poly": [Vector2(120, 790), Vector2(110, 560), Vector2(120, 430), Vector2(170, 375), Vector2(260, 365),
			Vector2(360, 390), Vector2(425, 405), Vector2(435, 790)],
		"tint": Color(0.55, 0.38, 0.28),
	},
	{
		"name": "The Drowned Vale", "place": "Saltmere Keep", "boss": Vector2(850, 420),
		"poly": [Vector2(495, 430), Vector2(620, 400), Vector2(790, 375), Vector2(930, 370), Vector2(945, 450),
			Vector2(925, 560), Vector2(945, 650), Vector2(915, 740), Vector2(500, 745)],
		"tint": Color(0.3, 0.45, 0.42),
	},
	{
		"name": "The Hollow Crown", "place": "Castle Valdren", "boss": Vector2(640, 140),
		"poly": [Vector2(200, 330), Vector2(270, 235), Vector2(370, 160), Vector2(480, 125), Vector2(620, 115),
			Vector2(760, 105), Vector2(790, 115), Vector2(790, 180), Vector2(950, 240), Vector2(960, 300),
			Vector2(800, 322), Vector2(600, 345), Vector2(450, 352), Vector2(300, 338)],
		"tint": Color(0.45, 0.4, 0.5),
	},
]
const ISLE := Vector2(110, 200)   # Isle of Ravens: mystery, never on the route
const SITE_SPACING := 78.0
const MYSTERY_SPACING := 70.0


## Returns {nodes: Array[Dictionary], edges: Array[Dictionary], start: int}.
## node: {id, type (Site), pos, region (-1 = isle), tier, place, isle}
## edge: {from, to, dashed} (directed: from is closer to the start)
static func generate(seed_value: int, per_region := 4, forks := 1) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var nodes: Array = []
	var edges: Array = []
	var add := func(type: int, pos: Vector2, region: int) -> Dictionary:
		var n := {"id": nodes.size(), "type": type, "pos": pos, "region": region, "tier": -1, "place": "", "isle": false}
		nodes.append(n)
		return n
	var link := func(a: Dictionary, b: Dictionary, dashed := false) -> void:
		edges.append({"from": a.id, "to": b.id, "dashed": dashed})
	var has_edge := func(a: int, b: int) -> bool:
		for e in edges:
			if e.from == a and e.to == b:
				return true
		return false

	var entry: Dictionary = add.call(Site.START, REGIONS[0].entry, 0)
	for ri in REGIONS.size():
		var reg: Dictionary = REGIONS[ri]
		var hold: Dictionary = add.call(Site.BOSS if ri == REGIONS.size() - 1 else Site.MINI, reg.boss, ri)
		hold.place = reg.place
		var avoid: Array = [ISLE]
		for n in nodes:
			avoid.append(n.pos)
		var pts: Array = []
		for i in per_region:
			var p: Variant = _sample(rng, reg.poly, avoid + pts, SITE_SPACING)
			if p != null:
				pts.append(p)
		# Order by progress from the entry toward the stronghold, then split into 3 bands.
		var e0: Vector2 = entry.pos
		var dir: Vector2 = hold.pos - e0
		pts.sort_custom(func(a: Vector2, b: Vector2) -> bool: return (a - e0).dot(dir) < (b - e0).dot(dir))
		var n_pts := pts.size()
		var cut1 := maxi(1, roundi(n_pts / 3.0))
		var cut2 := maxi(cut1 + 1, roundi(2.0 * n_pts / 3.0))
		var bands: Array = []
		for slice in [pts.slice(0, cut1), pts.slice(cut1, cut2), pts.slice(cut2)]:
			if not slice.is_empty():
				bands.append(slice)
		var tiers: Array = []
		for ti in bands.size():
			var row: Array = []
			for p in bands[ti]:
				var n: Dictionary = add.call(Site.LEVEL, p, ri)
				n.tier = ti
				row.append(n)
			tiers.append(row)
		if tiers.is_empty():  # region too crowded: straight to the stronghold
			link.call(entry, hold)
			entry = hold
			continue
		for n in tiers[0]:
			link.call(entry, n)
		for ti in tiers.size() - 1:
			var a_row: Array = tiers[ti]
			var b_row: Array = tiers[ti + 1]
			for o in a_row:
				link.call(o, _nearest(o.pos, b_row))
			for o in b_row:
				var has_parent := false
				for e in edges:
					if e.to == o.id:
						has_parent = true
						break
				if not has_parent:
					link.call(_nearest(o.pos, a_row), o)
		for n in tiers[tiers.size() - 1]:
			link.call(n, hold)
		# Extra forks between adjacent bands.
		var mids: Array = []
		for ti in tiers.size() - 1:
			mids.append_array(tiers[ti])
		for f in forks:
			if mids.is_empty():
				break
			var o: Dictionary = mids[rng.randi() % mids.size()]
			var cand: Array = tiers[o.tier + 1].filter(func(q: Dictionary) -> bool: return not has_edge.call(o.id, q.id))
			if not cand.is_empty():
				link.call(o, cand[rng.randi() % cand.size()])
		# Site types: band 1 = levels, others weighted; one site in the last band becomes a camp.
		var all: Array = []
		for row in tiers:
			all.append_array(row)
		for n in all:
			if n.tier > 0:
				n.type = _weighted(rng, [[Site.LEVEL, 50], [Site.EVENT, 25], [Site.SHOP, 10], [Site.CACHE, 15]])
		if tiers.size() > 1:
			var last: Array = tiers[tiers.size() - 1]
			last[rng.randi() % last.size()].type = Site.CAMP
		# Mystery site off the route, joined by a dotted path to the nearest site.
		var hp: Variant = _sample(rng, reg.poly, avoid + pts, MYSTERY_SPACING)
		if hp != null:
			var hid: Dictionary = add.call(Site.MYSTERY, hp, ri)
			link.call(_nearest(hp, all), hid, true)
		entry = hold
	var isle: Dictionary = add.call(Site.MYSTERY, ISLE, -1)
	isle.isle = true
	isle.place = "Isle of Ravens"
	return {"nodes": nodes, "edges": edges, "start": 0}


## Spy runs have exactly one combat site in each region, connected in order. The banner is not a level.
## Keep the campaign generator's RNG and placement unchanged.
static func generate_for_mode(seed_value: int, mode := "campaign") -> Dictionary:
	if mode != "spy":
		return generate(seed_value)
	var nodes: Array = [{"id": 0, "type": Site.START, "pos": REGIONS[0].entry,
		"region": 0, "tier": -1, "place": "", "isle": false}]
	var edges: Array = []
	for ri in REGIONS.size():
		var id := ri + 1
		nodes.append({"id": id, "type": Site.BOSS if ri == 2 else Site.LEVEL,
			"pos": REGIONS[ri].boss, "region": ri, "tier": 0, "place": REGIONS[ri].place, "isle": false})
		edges.append({"from": id - 1, "to": id, "dashed": false})
	return {"nodes": nodes, "edges": edges, "start": 0}


## Sites the party can travel to from `current`. A mystery site is a dead end: after it the
## party continues from the site it came from (main.gd keeps `current` on that site).
static func reachable(map: Dictionary, current: int, visited: Array) -> Array[int]:
	var out: Array[int] = []
	for e in map.edges:
		if e.from == current and not (e.to in visited):
			out.append(e.to)
	return out


## Level-generator kind for a site (level_gen.gd), or -1 for non-combat sites.
static func level_kind(type: int) -> int:
	match type:
		Site.LEVEL:
			return 0
		Site.MINI:
			return 1
		Site.MYSTERY:
			return 2
		Site.BOSS:
			return 3
	return -1


## Per-site seed: the same on every peer.
static func site_seed(run_seed: int, node_id: int) -> int:
	return hash([run_seed, node_id, "site"])


static func _sample(rng: RandomNumberGenerator, poly: Array, avoid: Array, min_d: float) -> Variant:
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for v: Vector2 in poly:
		lo = lo.min(v)
		hi = hi.max(v)
	var packed := PackedVector2Array(poly)
	for k in 400:
		var p := Vector2(rng.randf_range(lo.x, hi.x), rng.randf_range(lo.y, hi.y))
		if not Geometry2D.is_point_in_polygon(p, packed):
			continue
		var ok := true
		for q: Vector2 in avoid:
			if p.distance_to(q) < min_d:
				ok = false
				break
		if ok:
			return p
	return null


static func _nearest(p: Vector2, list: Array) -> Dictionary:
	var best: Dictionary = list[0]
	for n in list:
		if p.distance_to(n.pos) < p.distance_to(best.pos):
			best = n
	return best


static func _weighted(rng: RandomNumberGenerator, table: Array) -> int:
	var total := 0
	for row in table:
		total += row[1]
	var x := rng.randi() % total
	for row in table:
		x -= row[1]
		if x < 0:
			return row[0]
	return table[0][0]
