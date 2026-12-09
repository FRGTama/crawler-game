# 07 · Decision log

All decisions made 2026-12-08 unless noted. Newest last.

| # | Decision | Why | Status |
|---|---|---|---|
| 1 | Game for 4–5 friends, medieval, Albion Online-inspired, procedural dungeons | Starting brief | Superseded by #4 |
| 2 | Recommended chunk-based procedural dungeons and NPC-driven economy for a small group | A real MMO economy needs many players | Superseded |
| 3 | Lobby-based co-op loop; picked "The Descent" (persistent mine) from 8 ideas | Friends play Lethal Company, Minecraft, Muck, The Forest, CS2 | Superseded; kept as flavour |
| 4 | Co-op dungeon clearing on a world map with unlocks, mini, hidden and final bosses; reference Minecraft Dungeons | User direction | Current |
| 5 | **No classes**; Origins with perk + drawback | Flexibility with diversity | Current |
| 6 | **PoE-style web stat graph**; gates lock other branches; subclasses inside branches; free stat points (removed by #31) | User wanted PoE-like "choose a path and lock" behaviour, not a 1:1 copy | Current |
| 7 | Each branch has **3 subclasses** and more approach routes into them | Avoid bias; more options leading into subclasses | Current |
| 8 | World map: medieval kingdom, "retaking a fallen kingdom" flavour | User direction | Current |
| 9 | **Roguelite** runs (new map each run) | User choice over persistent campaign | Current |
| 10 | Survival methods (revives, escape items) to be added later | Friends don't want to replay old content | Planned |
| 11 | Keep the kingdom layout; randomise sites **inside** regions instead of a Slay the Spire grid look | User preferred the original map | Current |
| 12 | **One map = one run with one final boss**; regions I–II end in mini bosses; fewer sites per region | User direction | Current |
| 13 | `?` sites = extra perk **or** hidden boss | User direction | Current |
| 14 | Only the latest artboard (procedural kingdom map) is the reference; older mock-ups not updated | User direction | Current |
| 15 | **Retreat** from battle to reset it without losing run progress | Prevents losing everything when unprepared | Current; details open |
| 16 | Levels are **chunk-based semi-linear**, not open field or Castle Crashers-style | Best fit for isometric 3D co-op | Current |
| 17 | **Godot 4 + GDScript** | Free, built-in multiplayer, simple single-exe export | Current |
| 18 | Final build = **single click-and-play `.exe`** (Embed PCK) | User requirement | Current |
| 19 | Git repo synced to github.com/FRGTama/crawler-game; docs kept in repo for handoff | User request | Current |
| 20 | Godot project in `game/`, targeting **Godot 4.7** (4.7.2) | User installed latest Godot | Current |
| 21 | Art: **KayKit** CC0 packs (Adventurers, Skeletons, Dungeon Remastered) | User asked to add assets now; consistent low-poly medieval style, Godot-ready glTF with animations | Current |
| 22 | Prototype networking: host-authoritative enemies/hits, client-owned player movement | Simple and responsive for a trusted friend group | Current (revisit for cheating/lag later) |
| 23 | No Git LFS for now | Assets ~45 MB; avoids LFS setup and quotas | Current |
| 24 | Host/join leads to a **lobby with level select**; the test arena becomes the **Practice room** for tuning mechanics (2026-12-09) | User request | Current |
| 26 | Combat readability first: damage-triggered enemy HP bars (2 s fade), white hit flash on all entities, visible player and enemy hitboxes, shorter dodge (2.4 m), keep stagger | User request after playtest ("combat is a bit meh, no indicators") | Current |
| 27 | Sword hitbox is a **sweep synced to the slice animation** (sampled blade angle over time); hits land when the blade passes an enemy. Spawns avoid all obstacles | User asked for the hitbox to follow the swing and reported spawns inside objects | Current |
| 28 | No pre-hit hitbox preview: player trail starts with the blade's sweep, enemy zone appears only at impact | User request | Current |
| 29 | Player swing shows a **white slash trail behind the blade** instead of a ground hitbox shape | User clarified they wanted a sword trail effect | Current |
| 25 | Lobby is a walkable **3D tavern**, not a menu; level select happens at the **War Table** (host, E key) | User wanted a tavern lobby | Current |
| 30 | **XP, levels, stat graph in-game, block** (2026-12-09): XP split host-toggleable (damage-weighted default / shared); progression per player, kept until leaving the session; full 70-node graph screen (Tab), HP/damage/melee/crit/speed/armor/attack speed wired, other stats display-only; right-click block: front half, no damage, slows to 40%, block stagger = half of hit stagger | User request + answers | Current |
| 31 | **No free stat points**: stats come only from stat-graph nodes (PoE-style); 1 graph point per level | User: stats shouldn't be upgradable independently of the path | Current (replaces free points from #30) |
| 32 | **Character select in the main menu**: 3D preview, 5 KayKit adventurers, looks only (stats stay on origin + graph), duplicates allowed | User request + answers | Current |
| 33 | **Five distinct classes + mana** (2026-12-09): Hooded Rogue becomes the **Archer** (crossbow model, no bow in KayKit). Class = model + left-click attack + right-click ability. Mana bar (base 100 + graph mana, 7/s regen). Knight is the only class that blocks: block stops 80% (4 mana per blocked hit, guard breaks without mana); raising it within 0.5 s before a hit = parry, single target, 5 s stun with white flash. Barbarian 3-hit combo (sweep, chop, spin) + whirlwind; Mage missile + hold-to-charge missile (flash at threshold, early release fizzles: 8 mana + 2.5 s cooldown); Rogue fast knife + dash through enemies with i-frames; Archer arrows + 3-arrow volley that also pauses auto attacks. Left click can be held to repeat | User request | Current (replaces "looks only" from #32) |
| 34 | **Campaign playable** (2026-12-09): War Table → Campaign runs the kingdom map (all 3 regions, prototype `gen()` rules) and generated levels. **Host picks** the next site (not a vote, for now). Levels are **rooms generated per role** joined by 8 m hallways on a tile grid (replaces hand-made chunk prefabs for now). Enemies spawn per room on entry (threat × 2.0), boss rooms get a Skeleton Champion, checkpoint moves respawn, exit ring ends the level (host, E). Retreat = back to the map, site not cleared. Cache/camp give XP; merchant/event are placeholders; mystery sites are dead ends | Next prototype-scope step (map, level generator, run loop); host-decides keeps the flow simple until voting is designed | Current (placeholders and retreat cost open) |
| 35 | **Rooms own their enemies; dark rooms; minimap** (2026-12-09): a room's reward (chest, exit, XP) comes only when every enemy it spawned is dead. Levels are dark; entering a room lights its torches/candles (staggered) and wakes it; players carry a dim lantern. Dungeon Souls style minimap (unexplored greyed out, M for the big map) | User request | Current |
| 36 | **Challenge rooms + elites**: the big rubble rooms ("open") become challenge rooms. Entering seals the doorways; players outside stay out. Waves = 3 + region (max 5), scaled by challengers and map progression (elite chance 8% + 5%/region + 1.5%/site, max 50%). Clear = gates open + per-player chest. All challengers down 3 s = failed (gates open, no chest). Elites: random buff (health, damage, reach, speed) with a glow colour per buff, 2 buffs possible from region 2, ×2.5 XP; 5% of normal-room enemies are elites from region 2 | User request; failure rule and normal-room elites are defaults | Current |
| 37 | **Chests, reward cards, relics**: chests offer 3 cards (gold, XP, stat cards, relics). Per-player picks only in challenge rooms; every other chest is one-time (first opener picks). Stat cards are fixed picks (LoL Arena style). Relic tiers Common gray, Rare blue, Unique purple, Mythical red, Legendary gold: 5 / 5 / 3 / 3 / 1 for now. Legendary only from final/hidden boss chests; Mythical from mini boss chests and rarely elites (3% elite chest drop); boss chests are one-time too | User request; counts per tier changed by the user mid-way | Current |
| 38 | **Downed instead of death** (campaign levels): 120 s revive window (teammate holds E 3 s, 35% HP), then skeleton: back after the level, at a revive shrine room (reviver pays 40% max HP + 50% max mana) or with the Phoenix Feather relic (Unique, one use; also self-saves when the whole party is down). Whole party down 3 s = retreat to the map. Practice room keeps the 3 s respawn | User request; numbers are defaults | Current |
