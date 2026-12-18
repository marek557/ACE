# Doctide development environment

This is the initial setup for the fork at https://github.com/marek557/ACE. The unmodified parent snapshot remains on `master`; all setup work belongs on `development`. See [the customization audit](DOCTIDE-BASELINE.md).

## 1. Build the C# server

Install Git, an **x64 .NET 8 SDK**, and optionally Visual Studio 2022 with the .NET desktop development workload or VS Code with C# tooling. PowerShell 7 is needed only for the configuration helper. MySQL 8.0 is the initial database target because the checked-in schema dumps were generated with MySQL 8.0.22. Do not reuse a live database instance.

From a terminal:

```powershell
git clone https://github.com/marek557/ACE.git
cd ACE
git switch development
git remote add doctide https://github.com/Zaiustide/ACE.git
.\tools\dev\Build-Dev.ps1
```

The script performs a normal local NuGet restore/build with x64 and reports errors. Output is `artifacts/dev/server`, which Git ignores. It does not install anything, start the server, or modify the database. Open `Source/ACE.sln` for debugging; use x64. Equivalent from a shell on any supported x64 host:

```sh
dotnet build Source/ACE.Server/ACE.Server.csproj -c Debug -p:Platform=x64 -o artifacts/dev/server
```

## 2. Create the local configuration

Supply the DAT files from your own lawfully obtained compatible client installation; do not commit or redistribute them. The server requires `client_cell_1.dat`, `client_portal.dat`, and `client_local_English.dat`; `client_highres.dat` is optional per DatManager.

From PowerShell 7 at the repo root:

```powershell
./tools/dev/New-DevConfig.ps1 -DatDirectory 'C:\ACE\Dats' -DatabaseUser 'ace_dev'
```

Adapt the DAT path to your PC. Enter the password for a dedicated local MySQL account (create it in the database step; never use an existing production credential). This produces a local, ignored `Config.js` with all five configured connections, a loopback-only game listener (UDP 9000 and 9001), no external update checks or automatic SQL mutation, and an empty local mod folder. The script does not load the repository's prebuilt mod DLLs. Keep `Config.js` private. Never port-forward the development server or MySQL.

## 3. Database bootstrap — not yet validated

The stock ACE setup is incomplete for this fork. Do **not** run the first-start setup wizard on an existing database. The base dumps include destructive DROP statements, some updates recreate tables, and the built-in patcher can mark failed scripts as applied.

Use a fresh, isolated local MySQL instance. Before running imports, verify it contains no existing ACE data and take a snapshot. Apply the repository base scripts to the fresh instance only:

- `Database/Base/AuthenticationBase.sql` (`ace_auth`)
- `Database/Base/ShardBase.sql` (`ace_shard`)
- `Database/Base/WorldBase.sql` (`ace_world`, schema only)
- `Database/Base/LogBase.sql` (`ace_log`)
- `Database/Base/TownControlBase.sql` (`ace_town_control`)
- `Database/Base/PKKillsBase.sql` (`ace_pk_kills`, legacy; reachability still to be verified)

Use a separate administrative account only for bootstrapping; grant the local runtime account access only to the five configured development schemas, not global privileges. The exact privilege set is to be tested.

**Do not boot yet:** the world schema alone does not contain the complete world. Select and record a compatible open world-data release from the original project (the upstream README links [ACE-World-16PY-Patches](https://github.com/ACEmulator/ACE-World-16PY-Patches/releases)). Do not automatically download the latest release or overwrite custom world content. We have not verified a specific compatible world snapshot.

Review and apply applicable migrations in order, fail immediately on SQL errors, and record applied files outside source control. Do not replay destructive arena/rare-table migrations if their tables already exist in LogBase. In particular:

| Schema | Additional work |
| --- | --- |
| Authentication | Account IP binding migration in `Database/Updates/Authentication/` |
| Shard | Check the checked-in shard migrations against the installed schema and content |
| World | Verify imported world version before applying `Database/Updates/World/dungeon_info_202603201744.sql`; then review custom content SQL and dependencies |
| Log | Compare base schema with models; add season leaderboard, stuck-character log, and indexes; inspect older log scripts for duplicates |
| TownControl | Review `AddArchiveTables.sql` against base; it drops and recreates an archive table |
| PKKills | Determine whether legacy kill table is still used before applying its update |

`Content/sql` contains original repository customizations across event, landblock, patch, quest, and weenie subfolders. Audit dependencies and apply to a **disposable** world copy only; don't use blind recursive import until the order, collisions, and destructive statements are understood.

## 4. First server smoke test (after database verification)

From the repo root, with the config generated and migrations validated:

```powershell
Set-Location artifacts/dev/server
dotnet ACE.Server.dll
```

Use the output directory as the working directory. The expected checkpoints are successful configuration, DAT loading, database initialization (including human/weenie 1, valid GUID ranges and TownControl), property initialization, and world/game-network startup. Stop and inspect the first startup error rather than repeatedly restarting.

On a completely new auth database, the first created account is automatically promoted to admin. Keep this first boot local and create your own test account before ever allowing another connection. Use disposable test account/character data and check login, character creation, zoning, logout/relogin, server restart, basic loot, and database persistence. Then validate arena, bounty, town-control, custom progression, and custom content individually. Enable the precompiled mod only after review.

## Status

Source audit and configuration/build helpers are prepared. Neither the helper scripts, restore/build, MySQL migration, world import, nor a client connection has been executed in the chat environment: .NET, MySQL, and PowerShell are not available there and the direct Git clone failed certificate validation. The build and smoke-test logs are the next evidence required. No proprietary client files are included.
