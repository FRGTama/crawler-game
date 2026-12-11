# 04 · World map

## Decision

- Setting: **The Fallen Kingdom of Valdren.** Flavour: the party is retaking a fallen kingdom.
- The map art and region layout are **fixed** (hand-designed). Inside each region, **sites, routes and room types are rolled from the run seed.**
- One map = one run, one final boss.

Why: a Slay the Spire grid was prototyped first; the user preferred the kingdom layout and wanted only the nodes inside regions randomised, which keeps each region's identity while giving variety.

## Regions (fixed)

| # | Region | Stronghold | Boss |
|---|---|---|---|
| I | The Ashen March (south-west) | Fort Greywall | Mini boss |
| II | The Drowned Vale (south-east) | Saltmere Keep | Mini boss |
| III | The Hollow Crown (north, capital) | Castle Valdren | **Final boss** |
| – | Isle of Ravens (off the coast) | – | Mystery site, never on the main route |

## Generation rules (mock-up, ported 1:1 to `game/scripts/world_map.gd`)

Per region, from the run seed:

1. **Scatter sites** inside the region polygon: rejection sampling, min spacing ~78 px (map units), kept clear of labels, the entry and the stronghold. Default **4 sites per region** (range 2–7).
2. **Order them** by progress from the region entry toward its stronghold; split into 3 bands.
3. **Connect:** entry → every site in band 1; each site → nearest site in the next band; every site gets at least one parent; last band → stronghold.
4. **Extra forks:** add N extra links between adjacent bands (default 1, range 0–5).
5. **Room types:** band 1 = levels. Others weighted: level 50, event 25, supply cache 15, merchant 10. One site in the last band becomes a **camp**.
6. **Stronghold:** regions I–II = mini boss; region III = final boss.
7. **Mystery:** one extra site per region off the route, joined by a dotted path; rolls extra perk or hidden boss.
8. Each region's stronghold is the entry of the next region. The run starts at a party banner in the south.

Seed: same seed → same map for every player (host generates; clients use the same seed).

## In-game (Godot, 2026-12-09)

- War Table → **Campaign** starts a run with a random seed. All 3 regions, 4 sites per region, 1 extra fork.
- **Map screen** (`world_map_ui.gd`): full screen for everyone, drawn in code (region outlines, routes, site letters, legend).
  - Bright pulsing ring = reachable site; gold ring = where the party stands; walked routes in gold.
  - Hover/click shows site info: region, visited/reachable, and for combat sites a **level preview** (areas, ~minutes, main-path area names).
  - **Host picks** the next site and presses **Travel**; guests see "The host picks the next site". Host can **abandon** the run (back to the tavern).
- **Mystery** sites are dead ends: after one the party continues from the site it came from. **Isle of Ravens** is drawn but unreachable.
- What each site does:

| Site | Effect now |
|---|---|
| Level, Mini boss, Mystery, Final boss | Combat level from `level_gen.gd` (see [05](05-level-design.md)) |
| Supply cache | +40 XP × region number for everyone (placeholder) |
| Camp | +30 XP × region number for everyone (placeholder) |
| Merchant, Event | Message only; content comes later |

- Final boss cleared → "kingdom retaken", everyone back to the tavern.
- Late joiners get the map (or the current level).

## Demon King's Spy variant (2026-12-10)

Spy mode uses the same kingdom art with exactly one combat site per region: Fort Greywall level → Saltmere Keep level → Castle Valdren final level. There is a start banner and three directed routes; there are no extra mini-boss, camp, merchant, event or mystery stops. The host travels in order. Retreat still returns to the current point without clearing the site, and re-entry spends another turn. Site previews use the Spy level sizes. Campaign keeps its full generated map.

## Mock-up reference

"Procedural kingdom map (roguelite)" artboard. See [09-artifacts](09-artifacts.md). Source: `prototypes/world-map-canvas/Generator.dc.html` (the `gen()` method holds the algorithm).
