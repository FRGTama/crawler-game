# 05 · Level design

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
   - other path chunks weighted: corridor 40, ambush 30, arena 30, open field 18; no repeats in a row; arena and open field never adjacent; at least one arena
4. **Chunk names** come from a per-region library (e.g. Ashen March: Collapsed barn, Ruined watchtower yard; Drowned Vale: Bog causeway, Flooded mill floor; Hollow Crown: Cathedral nave, Throne room).
5. **Threat budget per chunk** = base × region multiplier (×1 / ×1.3 / ×1.6) × party scale (0.6 + 0.2 × players). Base: corridor 2, ambush 4, arena 6, open 5, loot 2, secret 3, exit 1, mini boss 12, hidden boss 14, final boss 20.
6. **Estimated length:** ~1.1 min per main chunk + 0.7 per side chunk + 2 for boss ends → roughly 6–12 min per level (assumption, not decided).

## For the real engine

- Each chunk is a prefab scene with **sockets** (door positions on N/E/S/W), tags (role, region, open/closed) and spawn points.
- Stitching: walk the layout graph, pick a chunk whose sockets match the needed doors, rotate to fit, reject overlaps.
- Spawner spends the chunk's threat budget on enemy groups.

## Isometric constraints

- Fixed camera ~45°, orthographic. Walls between camera and players fade or cut away.
- Max 2–3 height levels per chunk, connected by ramps.
- Rooms wider than deep relative to the camera.

## Retreat (to detail)

Retreat points at entry and checkpoint. Retreating resets the level from that point without losing run progress. Costs and limits are open.
