extends Node
## Local player's run progression. It survives player respawns and travel between levels.
## Stat cards and relics apply directly to the player's base stats.

signal changed
signal leveled_up(new_level: int)

const R := preload("res://scripts/rewards.gd")
const BASE := {hp = 100, crit = 5, mana = 100}

var level := 1
var xp := 0
var ability_points := 0
var _skill_ranks := {}
var gold := 0
var stat_cards: Array = []          # stat cards from levels and chests (stack)
var relics: Array = []              # relic ids held (stack); a used Phoenix Feather is removed
var _level_choices: Array[Dictionary] = []
var _reward_rng := RandomNumberGenerator.new()


func _ready() -> void:
	_reward_rng.randomize()
	reset()


func reset() -> void:
	level = 1
	xp = 0
	ability_points = 0
	_skill_ranks.clear()
	gold = 0
	stat_cards = []
	relics = []
	_level_choices.clear()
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
func has_purifying_heart() -> bool:
	return "purifying_heart" in relics


func has_curses() -> bool:
	return relics.any(func(id: String) -> bool: return R.RELICS[id].get("curse", false))


func clear_curses() -> void:
	relics = relics.filter(func(id: String) -> bool: return not R.RELICS[id].get("curse", false))
	changed.emit()


func use_revive_relic(purify := false) -> bool:
	if purify:
		if not has_purifying_heart():
			return false
		relics.erase("purifying_heart")
		changed.emit()
		return true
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
		ability_points += 1
		_level_choices.append({"level": level, "cards": R.roll_level_stats(_reward_rng)})
	if gained > 0:
		leveled_up.emit(level)
	changed.emit()


func next_level_choice() -> Dictionary:
	return {} if _level_choices.is_empty() else _level_choices.front()


func choose_level_stat(card: Dictionary) -> bool:
	if _level_choices.is_empty() or card not in _level_choices.front().cards:
		return false
	_level_choices.pop_front()
	apply_card(card)
	return true


func skill_rank(skill: StringName) -> int:
	return _skill_ranks.get(skill, 0)


func upgrade_skill(skill: StringName) -> bool:
	if skill.is_empty() or ability_points <= 0:
		return false
	ability_points -= 1
	_skill_ranks[skill] = skill_rank(skill) + 1
	changed.emit()
	return true


# ---------------------------------------------------------------- stats

## Base stats plus all stat cards and relics held this run.
func stats() -> Dictionary:
	var t := BASE.duplicate()
	var add := func(st: Dictionary, times: float) -> void:
		for k in st:
			t[k] = t.get(k, 0.0) + st[k] * times
	for id in stat_cards:
		add.call(R.STAT_CARDS[id].st, 1.0)
	for id in relics:
		add.call(R.RELICS[id].st, 1.0)
	return t
