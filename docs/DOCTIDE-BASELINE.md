# Doctide baseline audit

Snapshot: [76240f84](https://github.com/marek557/ACE/commit/76240f84aa03786867fcc63f4bc29d3523dfcad3), 2026-09-03, from Zaiustide/ACE. Original branches preserved in the fork (11 at creation). Keep this commit on master; develop on `development`.

## Measured comparison

Compared complete recursive Git file trees for the snapshot and the fork's [ACEmulator-master reference, 07c68c29](https://github.com/marek557/ACE/commit/07c68c292f138a06c4e0c96895339e762b07bcfd). GitHub reports 309 commits ahead and none behind for these refs. This is a **fork-internal historical baseline, not a pristine upstream ACE release**; it already includes custom code, therefore these counts are a lower bound on Doctide's total divergence from vanilla ACE.

| Area | Added | Modified | Deleted |
| --- | ---: | ---: | ---: |
| Content/sql | 341 | 63 | 1 |
| Source/ACE.Server | 26 | 156 | 0 |
| Source/ACE.Database | 7 | 12 | 0 |
| Source/ACE.Entity | 0 | 8 | 0 |
| Source/ACE.Common | 1 | 2 | 0 |
| Database | 8 | 0 | 0 |
| Mods/CustomClothingBase | 6 | 0 | 0 |
| .gitignore | 0 | 1 | 0 |
| **Total** | **389** | **242** | **1** |

405 content SQL paths changed (334 weenie, 31 quest, 21 landblock, 19 patch files). The tree comparison counts paths by blob SHA, not individual lines or features; it does not prove behavior or completeness.

## Custom systems to preserve and test

| System | Source anchors and findings |
| --- | --- |
| Arena/PvP | `Managers/ArenaManager.cs`, `Entity/Arena`, log models; custom arena rules, ratings, match recording; same-IP matching disabled by default. |
| Bounties | `WorldObjects/Player_Bounty.cs`, `Entity/Bounties`, `BountyContract.cs`; bounty system default on, contract cooldowns/rewards and tracked targets. |
| Town/dungeon control | `Entity/TownControl`, `Entity/DungeonControl`, `Player_TownControl.cs`, `Player_ZergControl.cs`; additional database, reward and eligibility rules. |
| Seasons and XP | `Managers/RollingLevelCapManager.cs`, `Managers/SeasonLeaderboardManager.cs`, `Player_Xp.cs`; rolling cap, catch-up and season board flags. Latest commit describes leaderboard engine as part 1; follow-up reward flow is not confirmed. |
| Anti-abuse | `Models/Auth/AccountIpBinding.cs`, `AuthenticationDatabase.cs`, `AuthenticationHandler.cs`, `PropertyManager.cs`; optional IP binding, PvP XP zerg penalty, allegiance cooldown. |
| Loot and tinkering | `Factories/LootGenerationFactory*.cs`, custom rating/mutation data, `Player_Tinker.cs`, `WorldObject_TinkeringLotto.cs`; broad changes in treasure tables, ratings, and equipment. |
| World content | `Content/sql`; new/changed objects, custom quest and landblock SQL, event/patch directory. A complete production world dump is not established. |
| Persistence | `Database/Updates`, new log/auth/world models; five configured DB connections instead of three. Legacy PKKills SQL also present. |
| Mods | `Mods/CustomClothingBase` contains prebuilt binaries; isolate for baseline boot until reviewed. |

All server paths in the table are relative to `Source/ACE.Server` unless they name another directory/model. Property defaults are code defaults, not the settings of the live Doctide shard. Do not assume everything is enabled or that the live server database was published.

## Immediate setup risks

- `Config.js.example` configures Authentication, Shard, World, Log and TownControl; `Config.js.docker` only covers three. The stock `Database/Create/create_mysql.sql` also creates only three.
- `Program_DbUpdates.cs` patches just Authentication, Shard and World, and appends to its applied list even after certain SQL errors. The out-of-box setup likewise only explicitly configures those three; several base scripts drop existing data. Do not use it on an occupied instance.
- `DatabaseManager.Initialize` expects a valid world, player object (human), shard and TownControl. Log models have newly added tables and need their SQL migrations.
- Automatic world updating can change or remove custom data. Disable it and apply audited updates manually on an isolated local copy.
- The inherited Docker image workflow publishes to upstream-named Docker Hub tags. Do not enable its scheduled publishing workflow or supply registry secrets without replacing/reviewing it.
- The code is independently developed open-source server software; retain its LICENSE and attribution. Do not distribute proprietary client DAT files.
