# 08 · Open questions

| Area | Question | Current guess / default |
|---|---|---|
| Stat graph | Lock to 1 branch, or allow 2 adjacent (hybrid)? | Prototype has a toggle; default 1 |
| Stat graph | Respec: never, costly, or free in camp? | – |
| Stat graph | Final node count, values, keystone list | Placeholders from prototype |
| Origins | Final list and numbers | 5 placeholder origins |
| Retreat | Cost and limits (per level? per run? item-gated?) | Built without cost: back to the map, site not cleared, re-pick allowed |
| Survival | Revives, escape items: how they work and are earned | Planned later |
| Meta progression | What carries over between runs? | Not discussed |
| Map | How the party picks a fork (vote vs host) | Host decides for now (decision #34); vote still possible later |
| Mystery sites | Perk system design (shrines); hidden boss reveal conditions | Shrine gives 60 XP × region as a placeholder; 50/50 shrine or hidden boss |
| Isle of Ravens | What it is and how it is reached | Mystery, off-route |
| Levels | Target length per level | Assumed ~6–12 min |
| Art | Long-term style beyond KayKit placeholders | KayKit in use (decision #21) |
| Networking | Relay with room codes vs Steam lobbies | ENet direct IP for prototype |
| Combat | Controls and abilities | Prototype uses WASD + mouse-aim attack + dodge; abilities not designed |
| Progression | Persist between sessions (save file)? XP curve, level cap | Session-only for now |
| Keystones | Implement keystone effects; which non-wired stats to wire next | Display-only |
| Block | Knight-only now: 4 mana per blocked hit, 0.5 s parry window (decision #33). Should parry also cost mana? | Parry is free |
| Camp hub | Between-run hub and NPCs in a roguelite context | Earlier design had camp NPCs; needs revisit |
| Map sites | Real rewards for supply cache, camp, merchant, event | Placeholders: cache +40 XP × region, camp +30 XP × region, merchant/event message only |
| Levels | Threat tuning (budget per room, `THREAT_SCALE`, champion stats) | `THREAT_SCALE` 2.0, champion 500 HP / 22 dmg; needs playtests |
| Levels | Hand-made prefab chunks vs generated rooms | Generated per role for now; prefabs may come later |
| Levels | Does the exit need the whole party nearby? | Host alone presses E; guests wait |
