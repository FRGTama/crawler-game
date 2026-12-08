# 06 · Tech plan

## Engine: Godot 4 (GDScript)

Why over Unity:
- Free (MIT), light editor, fast iteration.
- Built-in high-level multiplayer (MultiplayerSpawner / MultiplayerSynchronizer, host-authoritative) fits 2–5 player co-op.
- GridMap + scene instancing suit chunk stitching; orthographic Camera3D gives the isometric view.
- **Single-exe distribution:** Windows export with **Embed PCK** produces one `.exe` (user requirement: click and play). Stay on **GDScript**, not the .NET build, so single-file export stays simple.

## Distribution

- One `.exe`, ~80–150 MB estimated with low-poly assets.
- Unsigned exe triggers Windows SmartScreen ("More info → Run anyway"). Fine for friends; code signing or Steam/itch avoids it.

## Networking plan

1. **Prototype:** ENet host/join by IP (Tailscale or ZeroTier if not on the same network).
2. **Before handing to friends:** either a small relay with room codes, or **Steam lobbies** via GodotSteam (needs a Steam app ID, $100 one-time fee).
- Host-authoritative. All procedural generation is seeded so clients rebuild identical maps and levels from the seed.
- Build networking from day 1; retrofitting it later is painful.

## Assets (proposed, not confirmed)

- Low-poly medieval: KayKit packs (Dungeon Remastered, Adventurers, Skeletons) and Kenney assets.
- Git LFS for models, textures, audio.

## Prototype scope (smallest playable slice)

1. Isometric camera, movement + dodge, one melee attack, health.
2. Multiplayer host/join, synced players and enemies.
3. Level generator ported to GDScript; 6–8 chunk scenes for one region.
4. 2 enemy types + spawner using the threat budget.
5. Run loop: entry → arena → retreat point → mini boss → exit → map.
6. Map screen with 1 region from the kingdom generator.
7. Stat graph with ~15 nodes and 1 gate.

Later: full stat graph, 3 regions, merchant/economy, Steam, survival items.

## Repo

- Remote: https://github.com/FRGTama/crawler-game
- Planned layout: `game/` (Godot project), `docs/`, `prototypes/`.
- `.gitignore` covers Godot's `.godot/` cache and export output; `.gitattributes` routes binary assets to LFS.
