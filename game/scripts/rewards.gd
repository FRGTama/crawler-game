extends RefCounted
## Reward cards and relics (docs/07-decision-log.md, 2026-12-09 "Challenge rooms, relics, downed").
## Opening a chest offers 3 cards; the player keeps one. A card is a Dictionary:
##   {type: "gold" | "xp" | "stat" | "relic", id: String, amount: int}
## gold / xp: amount = how much. stat: amount = rank (1-3, the stat card is taken that many times).
## relic: amount = 1. The host rolls the cards (so every peer agrees on what a chest holds); the picker
## applies the card to their own Progress (trusted-friends prototype, like XP).

enum Tier { COMMON, RARE, UNIQUE, MYTHICAL, LEGENDARY }

const TIER_NAMES := ["Common", "Rare", "Unique", "Mythical", "Legendary"]
const TIER_COLORS := [
	Color(0.68, 0.68, 0.68),  # common: gray
	Color(0.3, 0.55, 1.0),    # rare: blue
	Color(0.68, 0.35, 0.95),  # unique: purple
	Color(0.92, 0.22, 0.2),   # mythical: red
	Color(1.0, 0.78, 0.2),    # legendary: gold
]

## Relics. `st` adds to Progress.stats() (units: hp/mana/armor flat;
## dmg, melee, spell, bow, speed, aspd, crit in %). `fx` = special effects run by loot.gd on the owner:
##   regen_hp: HP per second, kill_hp / kill_mana: restored when an enemy you damaged dies.
## `revive` = one-time revive charge (revive.gd uses Progress.has_revive_relic() / use_revive_relic()).
## Relics stack: picking the same one twice doubles it.
const RELICS := {
	"purifying_heart": {"name": "Purifying Heart", "tier": Tier.UNIQUE, "st": {}, "revive": true, "cleanse": true, "fixed": true,
		"desc": "One use. Use the revive relic action to cleanse all your curses or cleanse and revive a fallen ally. Can save you when the whole party falls."},
	"black_heart": {"name": "Black Heart", "tier": Tier.UNIQUE, "st": {"hp": -15}, "curse": true, "fixed": true, "desc": "Cursed: -15 max HP."},
	"blunted_fang": {"name": "Blunted Fang", "tier": Tier.UNIQUE, "st": {"dmg": -15}, "curse": true, "fixed": true, "desc": "Cursed: -15% damage."},
	"blood_veil": {"name": "Blood Veil", "tier": Tier.UNIQUE, "st": {"sight": -1}, "curse": true, "fixed": true, "desc": "Cursed: limits your sight."},
	# Common (gray)
	"whetstone": {"name": "Whetstone", "tier": Tier.COMMON, "st": {"dmg": 8},
		"desc": "+8% damage"},
	"oaken_charm": {"name": "Oaken Charm", "tier": Tier.COMMON, "st": {"hp": 20},
		"desc": "+20 max HP"},
	"travelers_boots": {"name": "Traveler's Boots", "tier": Tier.COMMON, "st": {"speed": 7},
		"desc": "+7% move speed"},
	"lucky_coin": {"name": "Lucky Coin", "tier": Tier.COMMON, "st": {"crit": 4},
		"desc": "+4% crit chance"},
	"rusty_buckler": {"name": "Rusty Buckler", "tier": Tier.COMMON, "st": {"armor": 8, "mana": 10},
		"desc": "+8 armor, +10 max mana"},
	# Rare (blue)
	"swift_boots": {"name": "Swiftwind Boots", "tier": Tier.RARE, "st": {"speed": 10, "aspd": 8},
		"desc": "+10% move speed, +8% attack speed"},
	"brawler_wraps": {"name": "Brawler's Wraps", "tier": Tier.RARE, "st": {"melee": 15, "armor": 6},
		"desc": "+15% melee damage, +6 armor"},
	"hawkeye_lens": {"name": "Hawkeye Lens", "tier": Tier.RARE, "st": {"spell": 12, "bow": 12, "crit": 3},
		"desc": "+12% spell and bow damage, +3% crit chance"},
	"troll_moss": {"name": "Troll Moss", "tier": Tier.RARE, "st": {"hp": 15}, "fx": {"regen_hp": 1.5},
		"desc": "+15 max HP, regenerate 1.5 HP per second"},
	"vampire_fang": {"name": "Vampire Fang", "tier": Tier.RARE, "st": {"dmg": 4}, "fx": {"kill_hp": 6},
		"desc": "+4% damage. Heal 6 HP whenever an enemy you damaged dies"},
	# Unique (purple)
	"phoenix_feather": {"name": "Phoenix Feather", "tier": Tier.UNIQUE, "st": {}, "revive": true,
		"desc": "One use: interact with a fallen teammate (even a skeleton) to revive them. Saves you instead if the whole party is down."},
	"siphon_ring": {"name": "Siphon Ring", "tier": Tier.UNIQUE, "st": {"mana": 30}, "fx": {"kill_mana": 12},
		"desc": "+30 max mana. Restore 12 mana whenever an enemy you damaged dies"},
	"berserker_torc": {"name": "Berserker Torc", "tier": Tier.UNIQUE, "st": {"dmg": 15, "aspd": 10, "armor": -5},
		"desc": "+15% damage, +10% attack speed, -5 armor"},
	# Mythical (red)
	"bloodstone_heart": {"name": "Bloodstone Heart", "tier": Tier.MYTHICAL, "st": {"hp": 60, "armor": 15},
		"fx": {"regen_hp": 1.0}, "desc": "+60 max HP, +15 armor, regenerate 1 HP per second"},
	"stormcaller_sigil": {"name": "Stormcaller Sigil", "tier": Tier.MYTHICAL, "st": {"dmg": 20, "aspd": 15, "speed": 5},
		"desc": "+20% damage, +15% attack speed, +5% move speed"},
	"soul_lantern": {"name": "Soul Lantern", "tier": Tier.MYTHICAL, "st": {"dmg": 10, "mana": 20},
		"fx": {"kill_hp": 10, "kill_mana": 15},
		"desc": "+10% damage, +20 max mana. Whenever an enemy you damaged dies: heal 10 HP, restore 15 mana"},
	# Legendary (gold)
	"crown_of_valdren": {"name": "Crown of Valdren", "tier": Tier.LEGENDARY,
		"st": {"dmg": 25, "hp": 40, "crit": 10, "speed": 8}, "fx": {"regen_hp": 2.0},
		"desc": "+25% damage, +40 max HP, +10% crit chance, +8% move speed, regenerate 2 HP per second"},
}

## Stat cards (League of Legends Arena style fixed picks). Permanent for the session, stack.
## A card comes in rank I-III (amount); rank N gives N times the stat.
const STAT_CARDS := {
	"vitality": {"name": "Vitality", "st": {"hp": 15}},
	"might": {"name": "Might", "st": {"dmg": 6}},
	"swiftness": {"name": "Swiftness", "st": {"speed": 5}},
	"iron_skin": {"name": "Iron Skin", "st": {"armor": 8}},
	"focus": {"name": "Focus", "st": {"mana": 20}},
	"precision": {"name": "Precision", "st": {"crit": 4}},
	"frenzy": {"name": "Frenzy", "st": {"aspd": 6}},
}
const RANK_NAMES := ["", "I", "II", "III"]


## Every level offers three different rank-I stats from the same pool used by chests.
static func roll_level_stats(rng: RandomNumberGenerator) -> Array:
	var pool := STAT_CARDS.keys()
	var cards := []
	for i in 3:
		var id: String = pool.pop_at(rng.randi_range(0, pool.size() - 1))
		cards.append({"type": "stat", "id": id, "amount": 1})
	return cards


## Chest sources: card type weights [gold, xp, stat, relic], relic tier weights [C, R, U, M, L] and
## stat card rank weights [I, II, III]. `guarantee` = one of the 3 cards is always a relic of that tier.
## Tama's rules: Legendary only from "boss" (final boss, hidden boss); Mythical only from "miniboss"
## (guaranteed) and very rarely "elite" (2% of elite relic cards); challenge chests have no Mythical.
const SOURCES := {
	"loot": {"types": [30, 25, 30, 15], "tiers": [70, 30, 0, 0, 0], "ranks": [80, 20, 0]},
	"secret": {"types": [20, 20, 30, 30], "tiers": [50, 40, 10, 0, 0], "ranks": [60, 35, 5]},
	"challenge": {"types": [15, 15, 35, 35], "tiers": [45, 40, 15, 0, 0], "ranks": [55, 35, 10]},
	"elite": {"types": [20, 20, 30, 30], "tiers": [40, 38, 20, 2, 0], "ranks": [60, 35, 5]},
	"miniboss": {"types": [20, 20, 30, 30], "tiers": [20, 45, 35, 0, 0], "ranks": [30, 50, 20],
		"guarantee": Tier.MYTHICAL},
	"boss": {"types": [15, 15, 30, 40], "tiers": [10, 35, 35, 20, 0], "ranks": [0, 50, 50],
		"guarantee": Tier.LEGENDARY},
}
const TYPES := ["gold", "xp", "stat", "relic"]
const GOLD_RANGE := [20, 40]  # x (region + 1)
const XP_RANGE := [30, 60]    # x (region + 1)
const BOSS_SCALE := {"miniboss": 2, "boss": 3}  # gold / xp multiplier for boss chests


## Host: 3 different cards for one chest opening (no two cards share type + id). Deterministic from rng.
static func roll(rng: RandomNumberGenerator, source: String, region: int, difficulty := 0, fixed_relic := "") -> Array:
	var src: Dictionary = SOURCES.get(source, SOURCES.loot)
	var scale: int = (region + 1) * BOSS_SCALE.get(source, 1)
	var cards: Array = []
	if src.has("guarantee"):
		cards.append(_relic_card(_relic_of_tier(rng, src.guarantee)))
	if RELICS.has(fixed_relic):
		cards.append(_relic_card(fixed_relic))
	var tries := 0
	while cards.size() < 3 and tries < 60:
		tries += 1
		var c := _roll_one(rng, src, scale)
		if not _has_card(cards, c):
			cards.append(c)
	for fallback in [{"type": "gold", "id": "gold", "amount": GOLD_RANGE[1] * scale},
			{"type": "xp", "id": "xp", "amount": XP_RANGE[1] * scale}]:
		if cards.size() < 3 and not _has_card(cards, fallback):
			cards.append(fallback)
	# Shuffle so a guaranteed relic is not always the first card.
	for i in range(cards.size() - 1, 0, -1):
		var j := rng.randi() % (i + 1)
		var tmp = cards[i]
		cards[i] = cards[j]
		cards[j] = tmp
	for card in cards:
		if card.type in ["gold", "xp"]:
			card.amount = roundi(card.amount * (1.0 + minf(2.0, difficulty * 0.05)))
		elif card.type == "stat":
			card.amount = mini(3, card.amount + difficulty / 20)
	return cards


static func _has_card(cards: Array, c: Dictionary) -> bool:
	return cards.any(func(o: Dictionary) -> bool: return o.type == c.type and o.id == c.id)


static func _roll_one(rng: RandomNumberGenerator, src: Dictionary, scale: int) -> Dictionary:
	var type: String = TYPES[_weighted(rng, src.types)]
	match type:
		"gold":
			return {"type": "gold", "id": "gold", "amount": rng.randi_range(GOLD_RANGE[0], GOLD_RANGE[1]) * scale}
		"xp":
			return {"type": "xp", "id": "xp", "amount": rng.randi_range(XP_RANGE[0], XP_RANGE[1]) * scale}
		"stat":
			var keys := STAT_CARDS.keys()
			return {"type": "stat", "id": keys[rng.randi() % keys.size()], "amount": 1 + _weighted(rng, src.ranks)}
		_:
			return _relic_card(_relic_of_tier(rng, _weighted(rng, src.tiers)))


static func _relic_card(id: String) -> Dictionary:
	return {"type": "relic", "id": id, "amount": 1}


## A random relic of `tier` (falls back to the nearest lower tier that has relics).
static func _relic_of_tier(rng: RandomNumberGenerator, tier: int) -> String:
	for t in range(tier, -1, -1):
		var ids := relics_of_tier(t)
		if not ids.is_empty():
			return ids[rng.randi() % ids.size()]
	return RELICS.keys()[0]


static func relics_of_tier(tier: int) -> Array:
	return RELICS.keys().filter(func(id: String) -> bool: return RELICS[id].tier == tier and not RELICS[id].get("fixed", false))


static func _weighted(rng: RandomNumberGenerator, weights: Array) -> int:
	var total := 0
	for w in weights:
		total += w
	var x := rng.randi() % maxi(total, 1)
	for i in weights.size():
		x -= weights[i]
		if x < 0:
			return i
	return 0


## "+15 max HP" style text for a stat dict times n.
static func stat_text(st: Dictionary, n := 1) -> String:
	const LABELS := {"hp": "max HP", "mana": "max mana", "armor": "armor", "dmg": "% damage",
		"melee": "% melee damage", "spell": "% spell damage", "bow": "% bow damage", "speed": "% move speed",
		"aspd": "% attack speed", "crit": "% crit chance"}
	var parts: Array = []
	for k in st:
		var v = st[k] * n
		var lab: String = LABELS.get(k, " " + k)
		parts.append("%+d%s%s" % [v, "" if lab.begins_with("%") else " ", lab])
	return ", ".join(parts)


# ---------------------------------------------------------------- display

static func card_title(c: Dictionary) -> String:
	match c.type:
		"gold":
			return "%d Gold" % c.amount
		"xp":
			return "%d XP" % c.amount
		"stat":
			return "%s %s" % [STAT_CARDS[c.id].name, RANK_NAMES[clampi(int(c.amount), 1, 3)]]
		_:
			return RELICS[c.id].name


static func card_desc(c: Dictionary) -> String:
	match c.type:
		"gold":
			return "Coins for the road (merchants come later)."
		"xp":
			return "Experience, right now."
		"stat":
			return stat_text(STAT_CARDS[c.id].st, int(c.amount)) + "\nStat card: permanent for the run."
		_:
			return RELICS[c.id].desc


static func card_kind(c: Dictionary) -> String:
	match c.type:
		"gold":
			return "Gold"
		"xp":
			return "Experience"
		"stat":
			return "Stat card  ·  rank %s" % RANK_NAMES[clampi(int(c.amount), 1, 3)]
		_:
			return "%s relic" % TIER_NAMES[RELICS[c.id].tier]


static func card_color(c: Dictionary) -> Color:
	match c.type:
		"gold":
			return Color(0.95, 0.8, 0.35)
		"xp":
			return Color(0.55, 0.85, 0.45)
		"stat":
			return Color(0.85, 0.85, 0.8).lerp(Color(0.4, 0.9, 1.0), (int(c.amount) - 1) / 2.0)
		_:
			return TIER_COLORS[RELICS[c.id].tier]
