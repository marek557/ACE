# Doctide Ubuntu VM installer — v1.0.0

This is a first-boot **private development** installer for Marek's ACE fork. It builds the actual fork on the target VM; it is not a precompiled DEB and does not bundle game/client assets. No DNS, port forwarding, VPS, WireGuard or LAN segmentation is configured here.

## 1. Prepare the VM

- Ubuntu Server **24.04 LTS, amd64/x86_64**, fresh dedicated VM with systemd. Do not use an existing database/server.
- Suggested starting resources: 4 vCPU, 8 GB RAM (16 GB preferred), 40 GB disk or more. The script requires 20 GiB free in `/var/lib`.
- Internet access to Ubuntu package repositories, GitHub and NuGet. No credentials for the public source repository are needed.
- Take a hypervisor snapshot **before** installing. This bootstrap deliberately refuses existing installation paths and ACE schemas; it cannot safely resume after a failed SQL import.
- The original fork uses .NET 8 and MySQL 8.0. Both have reached upstream end-of-life. This version uses the Ubuntu-distributed baseline packages to validate compatibility, not as a recommendation to expose them publicly. Upgrade to supported versions and retest before going public.

## 2. Copy the installer and run

Extract the installer ZIP on your computer, then copy `install-doctide.sh` to the VM (for example with SCP or WinSCP).

On the Ubuntu VM:

```bash
chmod +x install-doctide.sh
sudo bash ./install-doctide.sh
```

Type `INSTALL` when prompted. If you already have the required, lawfully obtained client DAT files on the VM, you may instead run:

```bash
sudo bash ./install-doctide.sh --dat-dir /home/YOUR_USER/ace-dats
```

If you need noninteractive setup, `--yes` bypasses only the explicit confirmation; it still checks the target and refuses existing installations. Allow several minutes or longer for the build and 2,296 custom SQL imports. Internet download speed, disks and CPU affect duration. Do not run multiple installers concurrently.

### What is installed

- Ubuntu apt packages: Git, curl, unzip, Python, OpenSSL, .NET 8 SDK/runtime and MySQL server; MySQL binds to `127.0.0.1` and its X listener is disabled.
- The original Doctide fork, from `marek557/ACE` at fixed development commit `f312217468006f595bec08c933826572104c6d62`. No gameplay code modifications.
- Upstream world release `v0.9.294` (June 20, 2026), selected as the latest published world snapshot preceding the Sept 3 Doctide baseline. SHA-256 is checked against the release's published digest. **Exact live Doctide database compatibility has not been established**; this is a reproducible starting candidate.
- Base schemas: `ace_auth`, `ace_shard`, `ace_world`, `ace_log`, `ace_town_control`, and legacy `ace_pk_kills`.
- Additional IP binding, log indexes/season/stuck-character, dungeon, town-control archive and legacy migrations; shard scripts and custom world SQL. The bootstrap skips redundant arena/rare-log migrations (already present in LogBase) and the empty voting migration. It repairs a missing semicolon in the archive SQL and adds four non-null unsigned town reward fields missing from the base schema, initialized to zero. These are installer-level compatibility changes; reward settings need later review. SQL errors halt installation and the successful file list is recorded.
- Two separate Linux service users, temporary DB installer credentials which are removed, and a generated runtime DB account with only data access on five schemas (no global or DDL access). No default password is printed. The plaintext runtime DB credential remains in root-owned, service-group-readable Config.js, which is required by the fork.
- Root-owned server binaries, a private working directory, and a disabled/stopped systemd unit named `doctide.service`. Auto-update, destructive offline features, automatic account creation, client DAT patching and repository mod DLL loading are disabled. The bundled custom SQL is installed for later inspection.

## 3. Supply the required DAT files (if not supplied during installation)

Upload the three files from a compatible client you already have rights to use to a user-owned folder, e.g. `~/ace-dats`. The fourth is optional according to the fork's DatManager. The installer does not obtain or redistribute these files.

```bash
for f in client_cell_1.dat client_portal.dat client_local_English.dat; do
  sudo install -o root -g doctide -m 0640 "$HOME/ace-dats/$f" "/var/lib/doctide/Dats/$f"
done
# Optional:
if test -f "$HOME/ace-dats/client_highres.dat"; then
  sudo install -o root -g doctide -m 0640 "$HOME/ace-dats/client_highres.dat" /var/lib/doctide/Dats/
fi
```

Never use another person's account credentials or copy DATs into a public repo.

## 4. First smoke test

```bash
sudo systemctl start doctide
sudo systemctl status doctide --no-pager
sudo journalctl -u doctide -n 100 --no-pager
sudo ss -lunp | grep -E ':900[01]([[:space:]]|$)'
```

Expected game listeners: `127.0.0.1:9000` and `127.0.0.1:9001` UDP. MySQL should listen only on `127.0.0.1:3306`; look with `sudo ss -ltnp`. The game service will not autostart after a reboot unless you explicitly enable it. Do not change the bind address or enable router forwarding yet. The service status alone is not proof of a successful startup: look for database, DAT and world initialization messages and both listening sockets. If not ready, stop and inspect the first error.

To set up a private administrator from the ACE console, stop the service (only during the empty-server test), then launch interactively under the service account:

```bash
sudo systemctl stop doctide
sudo -u doctide -H bash -c 'cd /var/lib/doctide && ACE_NONINTERACTIVE_CONSOLE=false exec /usr/bin/dotnet /opt/doctide/server/ACE.Server.dll'
```

After ACE reports the command prompt ready, type `accountcreate YOUR_ADMIN YOUR_UNIQUE_TEST_PASSWORD 5` at the ACE prompt (not the shell). Use a unique no-space test password and do not paste it into ChatGPT or a recorded terminal session. Type `shutdown` at the ACE prompt to request an orderly shutdown. Check the console output. Account 5 is the Admin access level. Keep automatic account creation disabled until access is configured. You can then start the systemd unit again. Neither foreground nor service mode is reachable from another machine until network rules and binding are changed. The untested noninteractive systemd stop path may not perform a full graceful world shutdown; before real player data exists, validate and implement a graceful shutdown mechanism.

## 5. Paths and logs

| Path | Purpose |
|---|---|
| `/opt/doctide/server` | Compiled server, root-owned deployment files |
| `/opt/doctide/server/Config.js` | Private server/database configuration; do not share |
| `/opt/doctide/Content` | Original custom SQL for inspection |
| `/var/lib/doctide` | Runtime working directory, logs and DATs |
| `/var/lib/doctide/Dats` | Supplied local client DATs |
| `/var/lib/doctide-install/install.log` | Root-readable installer output |
| `/var/lib/doctide-install/imported-sql.tsv` | Successful import ledger, ordered, with checksums |
| `/var/lib/doctide-install/installed.txt` | Success marker and pinned versions |
| `/var/lib/doctide-install/work/source` | Source checkout and build workspace (restricted) |

If the installer stops, take the last 100 lines with `sudo tail -n 100 /var/lib/doctide-install/install.log`. If startup fails, obtain journal output with `sudo journalctl -u doctide -n 100 --no-pager`. Redact passwords, connection strings, player details and IPs before sharing. Never share Config.js. Do not rerun over partial data or delete schemas to make an error go away; restore the fresh VM snapshot and report the first failure. If no installer log exists, the failure occurred before system changes.

## Validation and limits

Verified in the preparation environment: Bash syntax, option rejection/help, embedded Python syntax, ZIP single-member extraction, the town-control SQL delimiter repair against the original file, and the loopback config generator against the actual Doctide template. The code paths and SQL names are based on the pinned repository; no Ubuntu VM, .NET SDK, MySQL server, DATs or unrestricted GitHub/NuGet access were available here, so full compilation, SQL execution, startup and client testing remain unverified. Custom SQL is imported with fail-fast semantics, deterministic C-locale file order; the complete set may still contain dependency/order issues. The first boot is not a production deployment and the old runtime/database versions must be addressed before public access.

The next phase is to review the first boot, migrate supported dependencies, configure network isolation and the public UDP gateway, test source-IP preservation, and verify a safe operational/backup procedure.
