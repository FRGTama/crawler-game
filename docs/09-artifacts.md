# 09 · Artifacts and mock-ups

Interactive mock-ups made during design. They are claude.ai artifacts owned by Tama's account (private unless shared). Source copies live in `prototypes/`.

| Artifact | Link | Status | Source in repo |
|---|---|---|---|
| Stat graph prototype | https://claude.ai/artifact/UirmfWQmsWwuB7y22f6FMN | **Current** (70 nodes, 3 branches × 3 subclasses) | `prototypes/stat-graph/index.html` (opens in any browser) |
| World map canvas: "Procedural kingdom map (roguelite)" artboard | https://claude.ai/artifact/NNDivhGaaCW3NeRvcsBwhE | **Current reference** for the map | `prototypes/world-map-canvas/Generator.dc.html` |
| World map canvas: "Level generator (isometric chunks)" artboard | same canvas | **Current** | `prototypes/world-map-canvas/Level.dc.html` |
| World map canvas: "World map — Kingdom of Valdren" artboard | same canvas | Outdated (hand-placed; final boss per region) | `prototypes/world-map-canvas/Main.dc.html` |
| Design board (whiteboard) | https://claude.ai/artifact/YbpHcXnA61XKCM5Kk2ggFr | Partly outdated (pre-roguelite: final boss per island, old open questions) | – (lives in claude.ai only) |

## Notes for whoever picks this up

- `.dc.html` files are Claude design-canvas components: markup plus a `Component` class whose `renderVals()` / `gen()` hold the logic. The generation algorithms are plain JavaScript and port directly to GDScript.
- All generators use a seeded PRNG (string hash → mulberry32-style generator), so the same seed always gives the same result. Keep that property in the engine.
