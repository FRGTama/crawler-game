# 03 · Character build

## Decision

- **No classes.** Players choose an **Origin**, then grow on a **web-shaped stat graph** inspired by Path of Exile (referenced, not copied 1:1).
- Taking a branch **gate** commits you to that branch (locks the others). Inside the branch you can mix its three subclasses freely.
- No separate stat points (removed 2026-12-09, decision #31): stats come only from graph nodes.

Why: the user wants flexibility (level anywhere) but still diversity (commitment creates distinct builds). Gates give the "once you choose a path it locks" behaviour the user remembered from PoE-like trees.

## Origins (working set)

Origin = starting position on the graph + one perk + one drawback.

| Origin | Bonus | Drawback | Starts near |
|---|---|---|---|
| Monk | +20 mana, +10% healing | −5 armor | Arcane |
| Grave-digger | +15% undead damage, sees in dark | −20% light radius | between Arcane and Finesse |
| Hunter | +5% crit | −15 max HP | Finesse |
| Deserter | +8% damage | −15% gold from loot | between Finesse and Might |
| Miner | +20% carry weight | −5% move speed | Might |

## Graph structure (prototype: 70 nodes)

```
core ring (10 nodes, origins start on it)
  └─ gate (one per branch)  ← taking one locks other gates
       └─ 4 approach nodes (linked side by side, a small web)
            └─ 3 subclasses, each entered from 2 approach nodes
                 ├─ 3 path nodes
                 ├─ 1 notable (alternate route that skips the middle node)
                 └─ 1 keystone (build-defining rule)
            neighbouring subclasses cross-linked near their ends
```

Every branch has the identical shape so none is biased (user requirement: 3 subclasses each, more ways into them).

## Branches, subclasses, keystones (placeholders)

| Branch | Subclass | Keystone |
|---|---|---|
| Arcane | Pyromancer | Inferno: burning spreads; you take 10% of burn damage |
| Arcane | Frost Witch | Absolute Zero: crits freeze; −25% cast speed |
| Arcane | Summoner | Bone Legion: +2 skeletons; −30% own damage |
| Finesse | Assassin | Ambush: first hit from stealth always crits; −20 max HP |
| Finesse | Ranger | Eagle Eye: +50% range; −30% melee damage |
| Finesse | Duelist | Riposte: parry counters for 150%; −15 max HP |
| Might | Berserker | Blood Rage: below 50% HP +40% damage; potions heal half |
| Might | Guardian | Bulwark: no dodge roll; +30% block, taunts |
| Might | Warlord | War Banner: allies nearby +15% damage; −10% move speed |

Warlord was added partly because party auras suit co-op.

## Prototype rules (as implemented)

- Graph points = level + 1. No separate stat points: all stats come from graph nodes (like Path of Exile), so the path to your subclass decides your stats.
- A node can be allocated if adjacent to an owned node and not locked.
- Refund allowed if the rest of the allocation stays connected to the origin.
- Changing origin resets the graph.
- Toggle in the prototype: lock to **1 branch** or allow **2 branches** (hybrid). Not decided.

## In-game implementation (2026-12-09)

- `game/scripts/stat_graph.gd` (data/layout), `progress.gd` (autoload state), `stat_graph_ui.gd` (Tab screen).
- Lock mode: **1 branch** (strict) in the game.
- Base: 100 HP, 5% crit. Everything else from origin + nodes.
- XP to next level = 25 + 25 × level (50, 75, 100, …).
- Wired stats: hp, dmg, melee, crit (×1.5 damage), speed, armor (50 armor halves damage), aspd. Others display only; keystone effects not implemented.

## Open

Lock strength, respec cost, final node count and values. See [08-open-questions](08-open-questions.md).
