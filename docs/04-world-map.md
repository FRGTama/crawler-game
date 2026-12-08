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

## Generation rules (as implemented in the mock-up)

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

## Mock-up

"Procedural kingdom map (roguelite)" artboard. See [09-artifacts](09-artifacts.md). Source: `prototypes/world-map-canvas/Generator.dc.html` (the `gen()` method holds the algorithm).
