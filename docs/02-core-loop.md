# 02 · Core loop

## Run structure (current)

```
Party start (banner, south of the map)
  → Region I: The Ashen March   → sites → Fort Greywall   (mini boss)
  → Region II: The Drowned Vale → sites → Saltmere Keep   (mini boss)
  → Region III: The Hollow Crown→ sites → Castle Valdren  (FINAL boss)
```

- One map = one run. Only one final boss per run (Castle Valdren).
- At each fork the party chooses the next site (vote or host decides; not final).
- Each site is a procedurally generated level (see [05-level-design](05-level-design.md)).
- A **camp** site always sits just before each stronghold.

## Site types

| Site | What it is |
|---|---|
| Party start | Where the run begins |
| Level | Standard procedural level |
| Event | Non-combat or mixed encounter |
| Merchant | Shop |
| Supply cache | Loot |
| Camp | Rest / prepare before a stronghold |
| Mini boss | Stronghold boss at the end of regions I and II |
| Mystery (`?`) | Off the main route on a dotted path. Rolls **an extra perk or a hidden boss**, revealed on arrival |
| Final boss | Castle Valdren, end of region III |

## Roguelite rules

- **Roguelite chosen** (2026-12-08): new map each run from a seed.
- **Retreat (decided, details later):** a player/party can run from a battle to **reset** it. This prevents losing the whole run when unprepared, while keeping current run progress. Levels have retreat points at the entry and at a mid-level checkpoint. Cost/limits to be designed with level design.
- **Planned later:** revives and "get out of jail" items, because the friends don't want to replay old content.

## Meta progression

Not designed yet. See [08-open-questions](08-open-questions.md).
