# Godot project (milestone 1)

Godot **4.7** (standard build, GDScript). Open `game/project.godot` in the Godot editor; the first open imports the assets (takes a minute).

## Play

- **F5** (or the Play button) runs `scenes/main.tscn`.
- Menu: pick your **class** with < > (3D preview and a one-line description; Knight, Barbarian, Mage, Rogue, Archer; duplicates allowed), then **Host game** (you play and others join you) or **Join game** with the host's IP. Port **7777** (UDP).
- **Tavern lobby ("The Last Hearth"):** everyone spawns in a 3D tavern and can walk around; party list top-left.
  - The host walks to the **War Table** and presses **E** to open level select:
    - **Practice room**: the test arena with endless skeleton waves, for tuning mechanics.
    - **Campaign**: greyed out until the kingdom map is built.
  - Guests near the war table see "The host chooses the level".
- In the practice room the host presses **Esc** (or "Back to lobby") to bring everyone back to the tavern. Friends who join mid-session drop straight into the current room.
- Controls: **E** interact · **WASD** move · **Left click / J** attack (aims at the mouse, hold to repeat) · **Right click / K** class ability · **Space / Shift** dodge (invulnerable while rolling) · **Tab** stat graph.
- **Mana:** blue bar under HP. Base 100 plus mana from the stat graph, regenerates 7/s. The line under the bars shows your ability, its cost and cooldown.
- **Classes** (numbers in `player.gd`):
  - **Knight:** sword slash. Right click (hold) **blocks**, only the Knight can: front half, stops 80% of the damage, costs 4 mana per blocked hit (with no mana the guard breaks), slows you to 40%. **Parry:** raise the block at most 0.5 s before a hit lands: no damage, that one enemy flashes white and is stunned for 5 s (circling stars). One parry per raise.
  - **Barbarian:** slower, harder axe. Hits chain into a combo: side sweep → vertical chop → long wind-up spin hitting all around. Pause ~0.8 s and it restarts. Right click: **whirlwind**, spins for 2 s moving toward the cursor, hitting everything around every half turn (35 mana, 7 s).
  - **Mage:** magic missiles. Right click (hold): charge a big missile; you move slower; at 1 s the orb flashes white: release to launch (explodes on impact, 30 mana). Releasing before the flash fizzles it: 8 mana and a 2.5 s cooldown.
  - **Rogue:** fast knife slashes. Right click: **dash** 6 m toward the cursor, through enemies, cutting each one; untouchable while dashing (25 mana, 4 s).
  - **Archer:** arrows (crossbow model, the pack has no bow). Right click: **3 arrows** in quick succession; auto attacks pause ~1 s after (20 mana, 5 s).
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
scripts/player.gd      classes, movement, dodge, attacks, abilities, mana, damage, respawn
scripts/enemy.gd       skeleton AI (host only), damage, death
scripts/iso_camera.gd  orthographic 45-degree follow camera
scripts/combat_fx.gd   hitbox zone meshes, white hit flash, bursts, stun stars
scripts/projectile.gd  arrows and missiles (host checks hits)
scripts/spin.gd        spins the stun stars
tools/                 test scripts: measure.gd (swing angles), class_test.gd, guest_test.gd, shots.gd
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
- Block / parry: `BLOCK_SPEED_MULT`, `BLOCK_MIN_DOT` (0 = front half), `BLOCK_STUN`, `BLOCK_REDUCTION`, `BLOCK_MANA`, `PARRY_WINDOW`, `PARRY_STUN` in `player.gd`.
- Classes: each class has its own block of constants in `player.gd` (damage, cooldowns, mana, ability numbers). Melee swings are in `SWINGS` (animation, speed, reach, sampled weapon angle over time; re-measure with `tools/measure.gd`). Projectile speed / size / range / blast in `STATS` in `projectile.gd`. `MANA_REGEN` in `player.gd`.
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

Classes (2026-12-09): `tools/class_test.gd` checks each class's attack and ability on the host (damage dealt, mana spent, parry stun 5 s, normal block 80%, dash i-frames, early-release fizzle); `tools/guest_test.gd` repeats the attacks from a joined client (arrows, missiles, dash, combo all land through the host). Run them with `godot --headless -s res://tools/class_test.gd -- --class=N` (0 Knight … 4 Archer).
