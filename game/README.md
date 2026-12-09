# Godot project (milestone 1)

Godot **4.7** (standard build, GDScript). Open `game/project.godot` in the Godot editor; the first open imports the assets (takes a minute).

## Play

- **F5** (or the Play button) runs `scenes/main.tscn`.
- Menu: pick your **character** with < > (3D preview; Knight, Barbarian, Mage, Rogue, Hooded Rogue; looks only, duplicates allowed), then **Host game** (you play and others join you) or **Join game** with the host's IP. Port **7777** (UDP).
- **Tavern lobby ("The Last Hearth"):** everyone spawns in a 3D tavern and can walk around; party list top-left.
  - The host walks to the **War Table** and presses **E** to open level select:
    - **Practice room**: the test arena with endless skeleton waves, for tuning mechanics.
    - **Campaign**: greyed out until the kingdom map is built.
  - Guests near the war table see "The host chooses the level".
- In the practice room the host presses **Esc** (or "Back to lobby") to bring everyone back to the tavern. Friends who join mid-session drop straight into the current room.
- Controls: **E** interact · **WASD** move · **Left click / J** attack (aims at the mouse) · **Right click / K** block (hold) · **Space / Shift** dodge (invulnerable while rolling) · **Tab** stat graph.
- **Block:** hold to raise the shield toward the mouse. Attacks from the front half do no damage but stagger you for 0.15 s (half the normal 0.3 s hit stagger). You move at 40% speed and can't attack while blocking; dodge cancels it. Hits from behind land normally.
- **XP and levels:** kills give XP (minion 10, rogue 15, warrior 25). Host picks the split in the tavern panel: **Damage-weighted** (share of damage dealt) or **Shared** (full XP to everyone). XP bar bottom-left. Level-ups give +1 stat-graph point. All stats come from graph nodes (no separate stat points). Progress lasts until you leave the session.
- **Stat graph (Tab):** click a node next to your owned nodes to allocate, click again to refund. Taking a gate locks the other branches. Pick an origin while nothing is allocated. Stats marked `*` affect gameplay now (HP, damage, melee damage, crit, move speed, armor, attack speed); the rest are shown only, keystone effects not yet implemented.
- Skeleton waves spawn from the north half of the room; clear a wave and a bigger one comes 3 s later. Dying respawns you after 3 s.

### Test multiplayer on one PC

Debug → Customize Run Instances → enable multiple instances (2), then press Play: host in one window, join `127.0.0.1` in the other.

### Play with friends over the internet

Prototype uses direct IP, so the host needs port 7777 UDP forwarded, or everyone joins the same Tailscale / ZeroTier network and uses the host's VPN IP. Room codes / Steam come later (docs/06-tech-plan.md).

## Export a single .exe

1. Editor → Manage Export Templates → Download and Install (one time).
2. Project → Export → **Windows Desktop** (preset included, **Embed PCK** on) → Export Project.
3. Output: `build/CrawlerGame.exe` at the repo root (git-ignored). Send that one file to friends.

## Layout

```
project.godot          engine settings, autoloads (Inputs, Net, Progress)
export_presets.cfg     Windows single-exe preset
scenes/main.tscn       world root: arena, players, enemies, spawners, camera
scenes/player.tscn     player body + replication
scenes/enemy.tscn      skeleton body + replication
scripts/inputs.gd      input actions (registered in code)
scripts/net.gd         ENet host/join
scripts/main.gd        menu, lobby, level select, HUD, level seed, waves, hit resolution (host)
scripts/arena.gd       tavern lobby (fixed layout, war table) + seeded 7x7-tile practice room
scripts/player.gd      movement, dodge, attack, damage, respawn
scripts/enemy.gd       skeleton AI (host only), damage, death
scripts/iso_camera.gd  orthographic 45-degree follow camera
scripts/combat_fx.gd   hitbox zone meshes + white hit flash
scripts/health_bar.gd  enemy HP bar (shows on damage, fades after 2 s)
scripts/progress.gd    autoload: local level, XP, origin, allocated graph nodes, stat totals
scripts/stat_graph.gd  stat graph data + layout (70 nodes, ported from prototypes/stat-graph)
scripts/stat_graph_ui.gd  Tab screen: drawn graph, origin, totals
scripts/character_preview.gd  main menu 3D character preview
assets/kaykit/         CC0 models (characters, skeletons, dungeon) + licenses
```

## Tuning combat

All numbers are constants at the top of the scripts:
- `scripts/player.gd`: speed, dodge (`DODGE_SPEED` × `DODGE_TIME` = distance), attack cooldown/damage, `HIT_STUN`, and the sword sweep: `ATTACK_ANIM`, `SWING_CURVE` (blade angle over time, sampled from the animation; drives the hit timing), `MELEE_RANGE`, `MELEE_INNER`, and the slash trail look: `TRAIL_LIFE`, `TRAIL_BASE`.
- `scripts/enemy.gd`: per-type hp/speed/damage in `KINDS`, `ATTACK_REACH` / `ATTACK_MIN_DOT` / `ATTACK_INNER` (red zone), `ATTACK_HIT_DELAY` (wind-up), `HIT_STUN`.
- `scripts/health_bar.gd`: `SHOW_TIME` (2 s) and `FADE_TIME`.
- Block: `BLOCK_SPEED_MULT`, `BLOCK_MIN_DOT` (0 = front half), `BLOCK_STUN` in `player.gd`.
- XP/levels: `XP_REWARD` in `enemy.gd`; `xp_to_next`, `BASE` in `progress.gd`; node values in `stat_graph.gd`. Armor: 50 armor halves damage (`receive_damage`).

## Test shortcuts

Command-line args after `--`: `--host` (host and open the lobby), `--host --practice` (go straight to the practice room), `--join=127.0.0.1`.

## Networking model (prototype)

- Host is authoritative for: level seed, enemy spawning and AI, hit resolution on enemies.
- Each player owns its own movement (client-authoritative; fine among friends, revisit later).
- Enemies hurt players via an RPC from the host to the owning player.
- Arena is rebuilt on every peer from the host's seed.

## Verified

Headless runs on Godot 4.7.2: project imports with no errors; host + client connect, the client receives the seed, both players spawn and replicate, waves spawn, hits from host and client land, enemies damage both players. Rendering, input feel and animations still need a check in the editor.
