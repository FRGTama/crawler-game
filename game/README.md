# Godot project (milestone 1)

Godot **4.7** (standard build, GDScript). Open `game/project.godot` in the Godot editor; the first open imports the assets (takes a minute).

## Play

- **F5** (or the Play button) runs `scenes/main.tscn`.
- Menu: **Host game** (you play and others join you) or **Join game** with the host's IP. Port **7777** (UDP).
- Controls: **WASD** move · **Left click / J** attack (aims at the mouse) · **Space / Shift** dodge (invulnerable while rolling).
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
project.godot          engine settings, autoloads (Inputs, Net)
export_presets.cfg     Windows single-exe preset
scenes/main.tscn       world root: arena, players, enemies, spawners, camera
scenes/player.tscn     player body + replication
scenes/enemy.tscn      skeleton body + replication
scripts/inputs.gd      input actions (registered in code)
scripts/net.gd         ENet host/join
scripts/main.gd        menu/HUD, level seed, waves, hit resolution (host)
scripts/arena.gd       seeded 7x7-tile room from KayKit dungeon pieces
scripts/player.gd      movement, dodge, attack, damage, respawn
scripts/enemy.gd       skeleton AI (host only), damage, death
scripts/iso_camera.gd  orthographic 45-degree follow camera
assets/kaykit/         CC0 models (characters, skeletons, dungeon) + licenses
```

## Networking model (prototype)

- Host is authoritative for: level seed, enemy spawning and AI, hit resolution on enemies.
- Each player owns its own movement (client-authoritative; fine among friends, revisit later).
- Enemies hurt players via an RPC from the host to the owning player.
- Arena is rebuilt on every peer from the host's seed.

## Verified

Headless runs on Godot 4.7.2: project imports with no errors; host + client connect, the client receives the seed, both players spawn and replicate, waves spawn, hits from host and client land, enemies damage both players. Rendering, input feel and animations still need a check in the editor.
