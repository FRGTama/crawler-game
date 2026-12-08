# Crawler Game (working title)

A co-op, roguelite, isometric 3D dungeon crawler for a small group of friends (2–5 players), set in a fallen medieval kingdom the party is retaking.

**Status:** prototype. Design is settled for characters, world map and level structure (interactive mock-ups exist). Godot 4.7 project in `game/` has milestone 1: host/join co-op, isometric camera, move/dodge/attack, seeded arena, skeleton waves.

## One-paragraph pitch

Each run, the party marches across a procedurally generated map of the Fallen Kingdom of Valdren: three regions, each ending in a stronghold mini boss, and a single final boss in the capital. Every site on the map is a short procedurally generated level built from hand-made chunks. Characters have no classes: you pick an **Origin** (perk + drawback) and grow on a Path of Exile-style web stat graph where taking a branch **gate** commits you to that branch and its three subclasses. Runs are roguelite; players can **retreat** from a battle to reset it without losing run progress.

## References

| Game | What we take from it |
|---|---|
| Minecraft Dungeons | Co-op isometric combat, mission map, camp hub, chunk-stitched procedural levels |
| Path of Exile | Web-shaped passive tree with starting positions and keystones |
| Slay the Spire | Branching map with room types and placement rules (adapted, not copied visually) |
| Lethal Company, Muck, The Forest, Minecraft, CS2 | What the friend group already plays; tone of co-op chaos and short sessions |

## Repo layout

```
README.md                 this file
docs/                     design + decision documentation (start at docs/README.md)
prototypes/stat-graph/    standalone HTML prototype of the stat graph (open in a browser)
prototypes/world-map-canvas/  source of the map + level generator mock-ups (Claude design canvas files)
game/                     Godot 4.7 project (open game/project.godot; see game/README.md)
```

## Quick links

- Design docs index: [docs/README.md](docs/README.md)
- Decision log: [docs/07-decision-log.md](docs/07-decision-log.md)
- Open questions: [docs/08-open-questions.md](docs/08-open-questions.md)
- Mock-ups and artifacts: [docs/09-artifacts.md](docs/09-artifacts.md)
