# Godot project (milestone 1)

Godot **4.7** (standard build, GDScript). Open `game/project.godot` in the Godot editor; the first open imports the assets (takes a minute).

## Play

- **F5** (or the Play button) runs `scenes/main.tscn`.
- **Main menu** (`main_menu.gd`): choose a mode on the left (**Campaign**, **Demon King's Spy**, **Practice room**), type your name, then **Create lobby** (you host, others join you) or **Join lobby** with the host's address. Port **7777** (UDP).
- **Hero-select lobby** (`hero_select.gd`, stage built by `arena.gd` `build_hero_select`): a fixed 3D hall, no walking. The party stands on five pedestals (you in front, ready heroes glow and cheer). Left: party list with ready states and, for the host, the XP split. Right: your hero (role, line, right-click ability; spy mode adds the spy rules). Bottom: the five hero cards and **Lock in** (needs a pick; click again to step out and change hero). The header shows the address friends join with and a Copy button.
  - When everyone has locked in the host runs a **3 s countdown** (anyone stepping out or joining cancels it), then everyone sees the **loading screen** for 3.5 s: in spy mode it is the secret role card (one random player is the spy when there are 2+ players; only you see your role), otherwise a mode card. Then the run starts: Campaign and Spy open the kingdom map, Practice opens the practice room.
  - **Demon King's Spy:** exactly **3 levels**, one combat site in each region, on a single route to Castle Valdren. No extra camps, merchants, mystery sites or mini-boss stops. Levels 1 and 2 have **8 main + 5 side areas** (13 total, versus a normal Campaign level's 6 + 4). Level 3 is **entry → sacrificial altar → combat room → boss**, with no side branches. Heroes have a **1.5× closer camera** in levels (orthographic size 16 instead of 24); the imposter keeps the usual view. Changing role in Debug updates the view immediately. Late joiners receive the same mode/layout and their private role even with debug tools disabled. During Lights Out, heroes see a small circle with a short gradient into complete black.
- In the practice room the host presses **Esc** (or "Back to lobby") to bring everyone back to the hero-select lobby (picks kept, ready reset). Friends who join mid-run drop straight into the current room with the hero they last previewed in the menu.
- **Campaign** (`world_map.gd`, `world_map_ui.gd`, `level_gen.gd`, `arena.gd` `build_level`, campaign section of `main.gd`):
  - **Kingdom map** full screen for everyone: 3 regions, sites rolled from the run seed. Hover/click a site for info (combat sites show areas, ~minutes and area names). The **host** clicks a site with a bright pulsing ring and presses **Travel**; guests see "The host picks the next site". The host can abandon the run.
  - **Turns:** every site the party enters on the map costs **1 turn** (shown on the map and in the level HUD). Level difficulty scales with the turn, not the region: enemy points ×(1 + 0.07 per turn after the first, max ×2.2), challenge waves 3 + turn/4 (max 5), elite chance 8% + 2.5% per turn (max 50%), two-buff elites and normal-area elites from turn 4. Running away from a level still spent its turn, so later levels get harder.
  - **Combat sites** (Level, Mini boss, Mystery, Final boss) build an **open level** (Dungeon Souls style): irregular halls that flow into each other through wide openings (2-4 tiles), with side areas and loops instead of rooms joined by corridors. Each area is **dark** until someone walks in: then its torches and candles light up one after another and its enemies rise (each player carries a dim lantern). An area's reward comes only when **every enemy it spawned is dead** (loot/secret area: a chest; boss area: a boss chest and the exit; exit area: the exit). Boss areas start with a **Skeleton Champion** (big, 500 HP). No checkpoints: every level has one **sacrificial altar** area, two areas before the exit or boss area.
  - **Minimap** (top-right, `minimap.gd`): unexplored floor greyed out, explored parchment, rooms still fighting orange, cleared rooms pale, players as dots, open exit, unclaimed chests, sealed rooms outlined red. **M** toggles a big map.
  - **Challenge rooms** (the big rubble rooms, role `challenge`, `challenge.gd`): walking in **seals the doorways** with gates; players inside at that moment are the challengers, anyone outside stays out. Waves: 3 + turn/4 (max 5), each ~25% bigger, scaled by the number of challengers; elite chance 8% + 2.5% per turn (max 50%). Gates cover every opening into the area. After the last wave the gates open and a **per-player chest** appears: each challenger picks their own card. If every challenger is down for 3 s the challenge fails (gates open, no chest).
  - **Elites** (`enemy.gd` `elite` bitmask): random buffs, each with its own glow ring and light: health ×2.2 (green), damage ×1.6 (red), reach ×1.45 (purple), speed ×1.45 (cyan); from turn 4 they can roll two. "Elite" label, ×2.5 XP, 3% chance to drop a one-time elite chest (2% of its relic cards are Mythical). From turn 4 on, 5% of normal-area enemies are elites too.
  - **Chests** (`loot.gd`, cards and relics in `rewards.gd`): **E** to open. Outside challenge rooms a chest is one-time: the first player to open it picks 1 of 3 cards and it's done. Cards: gold, XP, stat cards (fixed picks like LoL Arena augments, ranks I-III) or relics. Click a card or press 1/2/3. Gold, relics and stat cards show bottom-right.
  - **Relics:** Common (gray) 5, Rare (blue) 5, Unique (purple) 3, Mythical (red) 3, Legendary (gold) 1, see `RELICS` in `rewards.gd`. Mythical only from mini boss and elite chests, Legendary only from the final boss and hidden boss chests.
  - **Downed, not dead** (`revive.gd`, `player.gd` `down_state`): at 0 HP in a level you are knocked down for **120 s**. A teammate **holds E** next to you for 3 s to revive you (35% HP, 1.5 s invulnerable). After 120 s the body turns into a **skeleton**: it comes back when the level ends, at the level's **sacrificial altar** (a living player inside the altar's red circle presses E, picks a fallen teammate and sacrifices 40% of their own max HP; if nobody can afford it alone, everyone in the circle splits the cost; nobody can sacrifice themselves to 0 HP. The fallen player rises in front of the altar with 50% HP and 3 s invulnerable), or with the **Phoenix Feather** relic (E on a skeleton, **F** on a downed teammate; also saves you automatically if the whole party is down). If everyone is down for 3 s the party retreats to the map (site not cleared). The practice room keeps the 3 s respawn.
  - **Exit:** glowing ring in the last room (opens on arrival, or when the boss room is cleared on boss levels). The host presses **E** on it; guests see a waiting prompt. Mystery sites are dead ends: the party continues from where it came.
  - **Run away (vote):** anyone presses **V** (or the HUD button) to call a vote to leave the level; the caller votes yes. A window top-left shows who called it, yes and no counts and a 180 s timer; **F1** yes, **F2** no. It resolves as soon as everyone has voted (majority; a draw is discarded). At timeout: 2+ players who didn't vote = discarded, exactly 1 = the majority of cast votes wins (draw discarded). 10 s cooldown before the next vote. A pass sends the party back to the map, site not cleared. Going back in keeps the same layout, rerolls the mobs (and costs a new turn) and keeps the loot: opened chests stay opened. **Esc never leaves a level** (it only closes menus and the big map).
  - **Non-combat sites** (placeholders): supply cache +40 XP × region, camp +30 XP × region, merchant and event show a message only.
  - Clearing the final boss at Castle Valdren retakes the kingdom and returns everyone to the hero-select lobby. Late joiners land on the map or in the current level.
- **Movement and combat.** Use **WASD** to move, **Left click / J** to attack, **Right click / K** for your class ability, and **Space / Shift** to dodge. Movement stays available while in-level menus are open.
- **Interaction.** Use **E** to interact, **M** to expand the dungeon map, and **F** to use a revive relic. In Campaign, **V** calls a retreat vote (**F1** yes, **F2** no).
- **Mana and abilities.** Mana starts at 100, increases with rewards, and regenerates at 7/s. The bottom-center HUD shows ability icons, keybinds, cooldowns, and available upgrades.
- **Classes** (numbers in `player.gd`):
  - **Knight:** sword slash. Right click (hold) **blocks**, only the Knight can: front half, stops 80% of the damage, costs 4 mana per blocked hit (with no mana the guard breaks), slows you to 40%. **Parry:** raise the block at most 0.5 s before a hit lands: no damage, that one enemy flashes white and is stunned for 5 s (circling stars). One parry per raise.
  - **Barbarian:** slower, harder axe. Hits chain into a combo: side sweep → vertical chop → long wind-up spin hitting all around. Pause ~0.8 s and it restarts. Right click: **whirlwind**, spins for 2 s moving toward the cursor, hitting everything around every half turn (35 mana, 7 s).
  - **Mage:** magic missiles. Right click (hold): charge a big missile; you move slower; at 1 s the orb flashes white: release to launch (explodes on impact, 30 mana). Releasing before the flash fizzles it: 8 mana and a 2.5 s cooldown.
  - **Rogue:** fast knife slashes. Right click: **dash** 6 m toward the cursor, through enemies, cutting each one; untouchable while dashing (25 mana, 4 s).
  - **Archer:** arrows (crossbow model, the pack has no bow). Right click: **3 arrows** in quick succession; auto attacks pause ~1 s after (20 mana, 5 s).
- **XP and levels.** Kills give XP (minion 10, rogue 15, warrior 25, champion 150). The host chooses **Damage-weighted** or **Shared** XP in the lobby. On each level-up, pick one of three stat cards for an immediate bonus and spend the ability point through the bottom-center HUD. Chests can also offer stat cards, XP, gold, and relics.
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
scripts/main.gd        game flow, lobby state (picks, ready, countdown, spy roles), HUD, level seed, waves, hit resolution (host), campaign flow
scripts/arena.gd       hero-select stage, tavern (map backdrop), seeded 7x7-tile practice room, campaign level rooms + enemy pathing
scripts/player.gd      classes, movement, dodge, attacks, abilities, mana, damage, respawn
scripts/enemy.gd       skeleton AI (host only, grid pathing in levels), champion, damage, death
scripts/world_map.gd   kingdom map generator (seeded sites and routes)
scripts/world_map_ui.gd  campaign map screen (drawn in code)
scripts/level_gen.gd   level layout generator (chunks, roles, names, threat budget)
scripts/iso_camera.gd  orthographic 45-degree follow camera
scripts/combat_fx.gd   hitbox zone meshes, white hit flash, bursts, stun stars
scripts/projectile.gd  arrows and missiles (host checks hits)
scripts/spin.gd        spins the stun stars
tools/                 test scripts: measure.gd (swing angles), class_test.gd, guest_test.gd, shots.gd, campaign_test.gd, guest_level_test.gd,
                       rooms_test.gd, challenge_test.gd, loot_test.gd, revive_test.gd, feature_shots.gd
scripts/rooms.gd       level rooms: triggers, per-room enemies and rewards, lights, darkness, lanterns, explored tiles
scripts/minimap.gd     minimap (top-right, M for the big map)
scripts/challenge.gd   challenge rooms: gates, waves, elite rolls, per-player chest
scripts/loot.gd        chests, card offers, relic effects, gold/relic HUD
scripts/reward_ui.gd   the 3-card picker
scripts/rewards.gd     card types, stat cards, relics, chest sources and odds
scripts/vote.gd        run-away vote (window, rules, cooldown)
scripts/altar.gd       sacrificial altar visuals and the sacrifice pulse
scripts/revive.gd      downed players, hold-E revive, skeletons, altar sacrifices, Phoenix Feather, party wipe
scripts/health_bar.gd  enemy HP bar (shows on damage, fades after 2 s)
scripts/progress.gd    autoload for local XP, level-up choices, ability upgrades, gold, stats and relics
scripts/rewards.gd     stat cards and chest reward tables
scripts/ability_hud.gd action icons, cooldowns and rank upgrades
scripts/character_preview.gd  3D character preview (main menu, loading screen)
scripts/main_menu.gd   main menu (mode list, mode card, create / join)
scripts/hero_select.gd hero-select lobby UI, pedestal models, countdown text, loading / role screen
scripts/menu_style.gd  shared colours, fonts, hero blurbs and mode texts for the menu and lobby
assets/kaykit/         CC0 models (characters, skeletons, dungeon) + licenses
assets/fonts/          map lettering: Cinzel, IM Fell English, Alegreya Sans (OFL licences alongside)
```

## Tuning combat

All numbers are constants at the top of the scripts:
- `scripts/player.gd`: speed, dodge (`DODGE_SPEED` × `DODGE_TIME` = distance), attack cooldown/damage, `HIT_STUN`, and the sword sweep: `ATTACK_ANIM`, `SWING_CURVE` (blade angle over time, sampled from the animation; drives the hit timing), `MELEE_RANGE`, `MELEE_INNER`, and the slash trail look: `TRAIL_LIFE`, `TRAIL_BASE`.
- `scripts/enemy.gd`: per-type hp/speed/damage in `KINDS` (kind 3 = champion, `CHAMPION_SCALE`), `AGGRO_RANGE` / `REPATH_TIME` (levels), `ATTACK_REACH` / `ATTACK_MIN_DOT` / `ATTACK_INNER` (red zone), `ATTACK_HIT_DELAY` (wind-up), `HIT_STUN`.
- `scripts/health_bar.gd`: `SHOW_TIME` (2 s) and `FADE_TIME`.
- Block / parry: `BLOCK_SPEED_MULT`, `BLOCK_MIN_DOT` (0 = front half), `BLOCK_STUN`, `BLOCK_REDUCTION`, `BLOCK_MANA`, `PARRY_WINDOW`, `PARRY_STUN` in `player.gd`.
- Classes: each class has its own block of constants in `player.gd` (damage, cooldowns, mana, ability numbers). Melee swings are in `SWINGS` (animation, speed, reach, sampled weapon angle over time; re-measure with `tools/measure.gd`). Projectile speed / size / range / blast in `STATS` in `projectile.gd`. `MANA_REGEN` in `player.gd`.
- Campaign: `THREAT_BASE` / `THREAT_SCALE` / `TURN_STEP` / `SIDE_COUNT` / `LOOP_CHANCE` / `SHRINE_BACK` in `level_gen.gd`; `AREA_TILES`, `CELL_PITCH`, `OPENING_MIN/MAX` in `arena.gd`; `VOTE_TIME`, `COOLDOWN` in `vote.gd`; `SHRINE_HP_COST` and friends in `revive.gd`; `SITE_XP`, `ROOM_XP`, `EXIT_RANGE` in `main.gd`.
- XP rewards live in `enemy.gd`, level thresholds and base stats in `progress.gd`, and stat card values in `rewards.gd`. 50 armor halves damage in `receive_damage`.

## Test shortcuts

### Spy visibility

In Demon King's Spy levels, heroes can see down open corridors and through open doorways. Walls and closed gates cast shadows based on each hero's position. The dungeon layout stays dimly readable in shadow, and players, enemies, bodies, name tags and chests appear when the hero has a clear line of sight. The minimap keeps explored terrain and shows live teammate and chest markers in sight. The HUD counts visible enemies. The imposter keeps normal camera framing and room lighting. Debug role swaps update the view immediately.

`tools/spy_test.gd` checks 200 seeds, nine built Spy levels, the complete three-level run, camera/fog for host and guests, wall occlusion, and a late joiner with debug disabled. Run `godot --headless -s res://tools/spy_test.gd -- --port=7861`. Use `--sweep-only` for generation only; without `--headless`, `--shot=DIR` captures the map, both role views and the finale layout.

### Debug event lab

During a run, the **host** clicks **Debug [F3]** at the top of the screen, or presses **F3**. Select a player and use the panel to:
- Switch them to **Imposter** or **Hero** (one imposter at a time, including solo testing).
- Simulate a **teleport trap** to another clear area or **25 raw damage**. These trigger effects directly; trap placement, chest triggers and debuffs are not implemented yet.
- Restore HP/mana, knock down a player, turn them into a skeleton, grant a level or a Phoenix Feather.
- Spawn normal/elite reward chests or an elite enemy, defeat enemies in the selected player's area, or teleport to a chosen area (challenge gates can be bypassed for testing).
- From the kingdom map, enter a reachable combat site using normal travel (spends a turn).

**Esc** closes the panel without leaving the level. Gameplay input is blocked while it is open; the world and timers keep running, including the party-wipe timer. Guests cannot run debug commands; the host can target them and late joiners receive their current role. Returning to the lobby clears role overrides.

Enabled automatically in editor/debug builds. For release testing, launch **every instance** with `-- --debug-tools`. Use `-- --no-debug-tools` to disable it in any build. Debug rewards change session progress just like real rewards; leave the session to reset progress.

`tools/debug_test.gd` runs 30 checks with a real guest and late joiner (roles, owner-only effects, safe teleport, UI input, chests and events). Run `godot --headless -s res://tools/debug_test.gd -- --port=7851`; add `--no-debug-tools` for 5 disabled-mode checks. For screenshots, run without `--headless` and add `--shot=DIR` (directory must exist).

### Command-line shortcuts

Command-line args after `--`: `--host` (host and open the hero-select lobby), `--mode=spy|practice` (lobby mode), `--pick=N` (pick hero N and lock in once in the lobby), `--host --practice` (go straight to the practice room), `--host --campaign` (new run, kingdom map), `--host --level` (straight into the first site's level), `--join=127.0.0.1`.

## Networking model (prototype)

- Host is authoritative for: level seed, enemy spawning and AI, hit resolution on enemies.
- Each player owns its own movement (client-authoritative; fine among friends, revisit later).
- Enemies hurt players via an RPC from the host to the owning player.
- Arena, kingdom map and levels are rebuilt on every peer from the host's seeds (run seed, per-site seed).

## Verified

Headless runs on Godot 4.7.2: project imports with no errors; host + client connect, the client receives the seed, both players spawn and replicate, waves spawn, hits from host and client land, enemies damage both players. Rendering, input feel and animations still need a check in the editor.

Classes (2026-12-09): `tools/class_test.gd` checks each class's attack and ability on the host (damage dealt, mana spent, parry stun 5 s, normal block 80%, dash i-frames, early-release fizzle); `tools/guest_test.gd` repeats the attacks from a joined client (arrows, missiles, dash, combo all land through the host). Run them with `godot --headless -s res://tools/class_test.gd -- --class=N` (0 Knight … 4 Archer).

Campaign (2026-12-09): `tools/campaign_test.gd` checks 200 maps (final boss and every site reachable, same seed gives the same map), 40 levels (every room reachable, ~20–27 ms per build), an enemy walking around walls to a player, retreat, and a full run from the start to the final boss. `tools/guest_level_test.gd` joins a host in a level (`godot --headless -- --host --level`) and wakes and hits enemies from the guest. Run with `godot --headless -s res://tools/campaign_test.gd`. The class tests and the practice guest test still pass.

Challenge rooms, relics, revive (2026-12-09): every test takes `-- --port=N` (net.gd) so several can run at once.
- `tools/rooms_test.gd` (53 checks; `--guest` mode joins a `--host --level` host): rooms start dark, light up on entry, clear only when their enemies die, exit opens only after the exit room is cleared, explored tiles, minimap, late-join sync.
- `tools/challenge_test.gd` (38 checks; `--serve` + `--guest`): gates and collision, participants, leash, waves per region, forced elites and their stats/glow, completion, failure, retreat, guest sees gates and elites.
- `tools/loot_test.gd` (58 checks; `--serve` + `--guest` 24 checks): odds per source (no Legendary outside boss chests, Mythical only miniboss/elite), one-time and per-player chests, refusals, room chests, relic effects, HUD.
- `tools/revive_test.gd` (53 checks, starts its own guest): downed, enemies ignore downed players, hold-E revive, skeleton, shrine costs, feather, wipe -> map, practice respawn. `-- --revive-window=N` shortens the 120 s window.
- `tools/feature_shots.gd` renders the sealed challenge room with elites, the reward chest and a downed player (xvfb + lavapipe).
- `tools/lobby_test.gd` (37 checks per mode, starts its own guest; `-- --mode=spy|practice`): menu to lobby, lock in needs a pick, no hero change while locked in, countdown starts only when all are ready and cancels on step-out, loading screen, one spy dealt, both players spawn with their picked heroes, a level still builds, back to the lobby keeps picks, a quitting guest leaves the roster.
- `tools/lobby_shots.gd` renders the menu, the lobby (choosing, waiting, countdown) and the loading screens (xvfb + lavapipe).
- Open maps, votes, altars (2026-12-10): `tools/openmap_test.gd` (layout sweep: one connected blob per area, wide openings, loops, one altar exactly 2 areas from the end, no checkpoints, turn scaling, mob reroll per turn, area triggers by tile), `tools/vote_test.gd` (host + 2 guest processes: every vote outcome, cooldown, late join, disconnects, Esc, turns, chests staying opened after running away), `tools/revive_test.gd` now checks the HP-only sacrifice, the refusal and rising at the altar. `tools/altar_shots.gd` and `tools/campaign_shots.gd -- --open=N` render the altar and open levels.
