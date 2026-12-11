# 05 · Level design

## Demon King's Spy variant (2026-12-10)

Spy mode is a three-level run. Its first two levels use 8 main areas and 5 side areas, about 30% more areas than a normal Campaign level (6 main + 4 side). The final level has exactly four areas in a chain: entry → sacrificial altar → combat room → final boss. It has no side branches or shortcuts. The altar remains two areas before the boss. Room triggers, challenges, loot, turn scaling, retreat and boss completion use the existing systems.

In Spy levels, a hero's orthographic camera size is 16 instead of the normal 24 (1.5× closer, one-third less visible width at the same aspect ratio). The imposter keeps size 24. Camera framing updates on role changes and resets outside Spy levels. Ordinary Campaign levels and framing are unchanged.

Each hero sees along open floor until a wall, closed gate or large structural pillar breaks line of sight. Those features cast shadows that shift as the hero moves. Barrels, tables and altars can block movement while remaining transparent to sight. The layout stays dimly readable in shadow. Players, enemies, bodies, labels and chests appear when the hero has a clear line of sight. The minimap retains explored terrain and applies the same sight rules to teammate and chest markers. The imposter keeps normal dungeon lighting and camera framing. Role changes and late joins apply the correct view.

## Decision

Each map site is a level built from **hand-made chunks stitched along a mostly linear main path with short side branches**, seeded per site. This is how Minecraft Dungeons builds its levels.

## Why not the alternatives

| Option | Verdict for isometric 3D co-op |
|---|---|
| Fully open field | Rejected. Empty space, hard navigation, poor pacing, camera struggles when players spread out, high solo-dev cost |
| Castle Crashers-style linear lane | Rejected. A 2D side-scroller idea; wastes the 3D/isometric view; low variety |
| **Chunks + branches** | **Chosen.** Walls frame the camera, fights placed per chunk, party stays together, high variety while every chunk still looks designed |

"Open" survives as a chunk **type** (battlefield, field camp) so levels can have open moments without being open worlds.

## Generation (as implemented in the mock-up)

1. **Main path:** self-avoiding random walk on a 7×7 grid, biased forward. Length by site type: level 6, mini boss 7, mystery 4, final boss 8.
2. **Side branches:** 1–2 chunks attached to middle path chunks (level 2, mini boss 1, mystery 1, final boss 2). First is **loot**, second **secret**.
3. **Roles:**
   - first chunk = **entry** (retreat point)
   - middle chunk = **checkpoint** (retreat point) when path length ≥ 6
   - last chunk = exit / mini boss arena / perk shrine or hidden boss (mystery, 50/50) / final boss throne
   - other path chunks weighted: corridor 40, ambush 30, arena 30, challenge (open field) 18; no repeats in a row; arena and challenge never adjacent; at least one arena
4. **Chunk names** come from a per-region library (e.g. Ashen March: Collapsed barn, Ruined watchtower yard; Drowned Vale: Bog causeway, Flooded mill floor; Hollow Crown: Cathedral nave, Throne room).
5. **Threat budget per chunk** = base × region multiplier (×1 / ×1.3 / ×1.6) × party scale (0.6 + 0.2 × players). Base: corridor 2, ambush 4, arena 6, challenge 5 per wave base, loot 2, secret 3, exit 1, mini boss 12, hidden boss 14, final boss 20.
6. **Estimated length:** ~1.1 min per main chunk + 0.7 per side chunk + 2 for boss ends → roughly 6–12 min per level (assumption, not decided).

## In-game (Godot, 2026-12-09)

Layout: `game/scripts/level_gen.gd` (port of the mock-up `gen()` above, same rules and per-region names). 3D build: `build_level()` in `game/scripts/arena.gd`.

**Rooms instead of prefabs (for now).** The "hand-made chunk prefabs with sockets" plan is replaced by rooms generated per role; prefab scenes may come later (open question).

- Tile grid of 4 m tiles; chunk centres 10 tiles apart; one room per chunk, joined by **2-tile (8 m) hallways**.
- Room size by role:

| Size (tiles) | Roles |
|---|---|
| 4×4 | entry, corridor, checkpoint, loot, secret, revive shrine, exit, shrine |
| 6×6 | ambush, arena, hidden boss |
| 8×8 | challenge (open field), mini boss, final boss |

- **Walls** auto-placed where floor meets empty: north/west edges full walls, south/east low barriers (camera never hidden). Challenge rooms use barriers all round.
- Region sets for floor, wall and banner pieces.
- **Furnishing by role:** pillars in arenas and boss rooms, cover in ambush rooms, coins in loot/secret (the chest appears on clear), a column in shrines, an altar in revive shrines, banner + "Checkpoint" label in checkpoints, torches on north and west walls plus candle clusters, all unlit until the room is entered. Cover never sits on a room's centre lines, so doorways stay connected.

**Encounters (host):**
- Side rooms: the first is a loot room; a second one is a secret room or (50%) a **revive shrine**.
- Levels are dark. When a player first walks in, the room's lights come on one after another and its enemies spawn. The room owns those enemies: its reward comes only when all of them are dead. Budget = base × region mult × (0.6 + 0.2 × players) × `THREAT_SCALE` 2.0. Entry, checkpoint and shrine have base 0.
- Boss rooms start with a **Skeleton Champion** (warrior model ×1.6, 500 HP, 22 dmg, cost 12, 150 XP).
- **Checkpoint** room moves the respawn point (only used by the practice room now: level deaths are downs, decision #38).
- Rewards on clear: loot / secret rooms spawn a one-time chest; boss rooms a boss chest (mini boss: Mythical guaranteed, final / hidden boss: the Legendary); the mystery shrine gives 60 XP × region number.
- **Challenge rooms** seal their doorways and run waves (decision #36); clearing them opens the gates and spawns a per-player chest.
- **Exit ring** in the last room opens when that room is cleared (exit room, boss room or mystery shrine). Host presses **E** at it to finish; guests see a waiting prompt.

**Enemy pathing in levels:** AStarGrid2D over floor tiles (pillars and cover blocked), straight line when clear, refreshed every 0.3 s. Enemies ignore players farther than 28 m.

## Isometric constraints

- Fixed camera ~45°, orthographic. Walls between camera and players fade or cut away.
- Max 2–3 height levels per chunk, connected by ramps.
- Rooms wider than deep relative to the camera.

## Retreat (to detail)

Retreat points at entry and checkpoint. Retreating resets the level from that point without losing run progress. Costs and limits are open.

Built so far: host presses **Esc** (or the button) in a level → back to the map, site not cleared, can be re-picked (fresh level each time, same layout from the seed). Checkpoint only moves the respawn point.
