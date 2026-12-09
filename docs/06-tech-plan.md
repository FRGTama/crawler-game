# 06 · Tech plan

## Engine: Godot 4.7 (GDScript)

Project lives in `game/`, built and checked against **Godot 4.7.2** (latest stable, Dec 2026).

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

## Assets (in use)

- **KayKit** (CC0, by Kay Lousberg), glTF `.glb`, textures embedded, licenses in `game/assets/kaykit/`:
  - Character Pack Adventures 1.0: Knight, Barbarian, Mage, Rogue, Rogue_Hooded (76 animations each)
  - Character Pack Skeletons 1.0: Skeleton Minion, Rogue, Warrior, Mage (95 animations)
  - Dungeon Remastered 1.0: 203 modular pieces (floors, walls, pillars, props, torches); 4 m tiles
- Total ~45 MB, so **no Git LFS yet**; revisit when assets grow.

## Milestone 1 (done, 2026-12-08)

In `game/` (details in `game/README.md`):
- ENet host/join by IP, port 7777, up to 5 players; command-line `-- --host` / `-- --join=IP` for testing.
- Isometric orthographic camera (45° yaw, ~35° pitch) following the local player.
- Player: WASD relative to camera, mouse-aimed melee (25 dmg), dodge roll with invulnerability, 100 HP, respawn after 3 s. Model picked per player from the 5 KayKit adventurers.
- Seeded 7×7-tile arena from KayKit dungeon pieces: far walls full height with a doorway and torches, camera-side edges low barriers, random pillars and props. Same seed on every peer.
- Skeleton waves on the host, threat budget `(6 + 3·wave) × (0.6 + 0.2·players)`; minion 2, rogue 3, warrior 4.
- Windows export preset with Embed PCK (single exe).
- **Combat feedback pass 1** (added 2026-12-09):
  - Enemy health bar appears on damage, fades 2 s after the last hit.
  - Every entity flashes white when damaged; hit stagger kept (Hit_A, 0.35 s enemies / 0.3 s players), replayed on back-to-back hits.
  - Player attack is a horizontal slice (`1H_Melee_Attack_Slice_Horizontal`). Its hitbox is a **sweep** that follows the sword: the blade's angle over time was sampled from the animation (wind-up to 0.20 s, sweep from +63° to −79° by 0.40 s). A **white slash trail** (ribbon between the blade's mid-point and tip, fading over 0.16 s) follows the weapon through the sweep only; no hitbox shape is drawn. The host hits each enemy within 2.6 m at the moment the blade passes its angle (enemies within 0.8 m are hit mid-swing).
  - Enemy attacks show their real hitbox as a red zone at the moment of impact (after the 0.35 s wind-up; nothing is drawn before the hit) (range 2.3 m, ±73°, plus 0.6 m all-round). Enemy hits now use that zone and can hit every player inside it.
  - Dodge shortened from 4.8 m to 2.4 m (12 m/s for 0.2 s).
  - Fixed: one-shot animations (death, attack) replaying 2–3 times.
  - Fixed: players and enemies spawning inside walls, pillars, props or rubble. Every collision box (and rubble floor tile) is recorded as a blocked footprint; spawn points are only taken from clear spots, with a nearest-clear-spot fallback.
- **Tavern lobby + level select** (added 2026-12-09): host/join → everyone spawns in a 3D tavern ("The Last Hearth", built from KayKit furniture) → host walks to the **War Table**, presses E → **Practice room** (test arena, endless waves; Esc returns everyone to the tavern) or Campaign (disabled placeholder). Late joiners enter whatever is running.
- Verified headless on 4.7.2 (import, host + client session, hits, damage, waves). Not yet verified: rendering, feel, animations in the editor.

- **Progression + block** (added 2026-12-09): XP from kills (host computes, damage-weighted or shared, host toggle in tavern), levels, Tab stat graph screen (full graph, origins; stats only from nodes), stats applied to the local player; right-click block. Verified headless (XP both modes, block front/back) and rendered HUD + graph.

- **Character select** (added 2026-12-09): main menu with 3D preview, class choice synced to all peers (`character` on player).
- **Classes + mana** (added 2026-12-09): `CLASSES` / `SWINGS` in `player.gd`. Melee swings use curves sampled from each animation (`tools/measure.gd`); the host resolves hits (`request_melee`, `request_area`, `request_dash`, `request_stun`). Arrows and missiles (`projectile.gd`) are spawned on every peer by the host; only the host's copy checks hits. Ability visuals replicate through `fx_state` (player) and `stunned` (enemy). Mana is owner-only. Verified headless (`tools/class_test.gd`, host + guest with `tools/guest_test.gd`) and rendered (`tools/shots.gd`).

## Prototype scope (smallest playable slice)

1. ~~Isometric camera, movement + dodge, one melee attack, health.~~ done (M1)
2. ~~Multiplayer host/join, synced players and enemies.~~ done (M1)
3. Level generator ported to GDScript; 6–8 chunk scenes for one region.
4. 2 enemy types + spawner using the threat budget.
5. Run loop: entry → arena → retreat point → mini boss → exit → map.
6. Map screen with 1 region from the kingdom generator.
7. ~~Stat graph~~ done: full 70-node graph (keystone effects pending).

Later: full stat graph, 3 regions, merchant/economy, Steam, survival items.

## Repo

- Remote: https://github.com/FRGTama/crawler-game
- Planned layout: `game/` (Godot project), `docs/`, `prototypes/`.
- `.gitignore` covers Godot's `.godot/` cache and export output (`build/`).
