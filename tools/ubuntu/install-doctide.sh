#!/usr/bin/env bash
# Doctide Ubuntu bootstrap: pinned fork, isolated fresh VM, no automatic public exposure.
set -Eeuo pipefail
umask 077

VERSION=1.0.0
REPO=https://github.com/marek557/ACE.git
SOURCE_SHA=f312217468006f595bec08c933826572104c6d62
WORLD_TAG=v0.9.294
WORLD_SHA=aa8275a2fd8edd8c2b95092d2407ece4616ba7b8d7eab1405719bbbfa80c8f89
WORLD_NAME="ACE-World-Database-${WORLD_TAG}.sql"
WORLD_URL="https://github.com/ACEmulator/ACE-World-16PY-Patches/releases/download/${WORLD_TAG}/${WORLD_NAME}.zip"
STATE=/var/lib/doctide-install
WORK="$STATE/work"
SOURCE="$WORK/source"
PUBLISH="$WORK/publish"
ROOT=/opt/doctide
APP="$ROOT/server"
DATA=/var/lib/doctide
LOG="$STATE/install.log"
MANIFEST="$STATE/imported-sql.tsv"
UNIT=/etc/systemd/system/doctide.service
MYSQL_CONF=/etc/mysql/mysql.conf.d/99-doctide-local.cnf
BUILD_USER=doctide-build
RUN_USER=doctide
DB_USER=doctide_runtime
BOOT_USER=doctide_bootstrap
SCHEMAS=(ace_auth ace_shard ace_world ace_log ace_town_control ace_pk_kills)
DAT_SOURCE=''
ASSUME_YES=0
BOOT_CREATED=0
STEP=preflight

usage() {
    cat <<'EOF'
Doctide Ubuntu installer 1.0.0
Usage: sudo bash install-doctide.sh [--dat-dir /path/to/client/dats] [--yes]
       bash install-doctide.sh --help

Target: fresh dedicated Ubuntu Server 24.04 LTS amd64 VM with systemd.
Requires internet access to Ubuntu apt, GitHub and NuGet. Recommended: 4 vCPU,
8 GB RAM (16 GB preferred), 40 GB free disk. No existing MySQL/ACE installation.
The installer builds the pinned fork on the VM, imports the world and custom
SQL, installs a disabled systemd service, and creates private configurations.
It never opens router/firewall ports or starts the game service. Client DATs
are not included: provide files you already have rights to use, or copy later.
Run on a VM snapshot first. Do not rerun over a partial or existing install.
.NET 8 and MySQL 8.0 are legacy baseline dependencies; private testing only.
EOF
}
die(){ printf 'ERROR: %s\n' "$*" >&2; exit 1; }
step(){ STEP=$*; printf '\n[%s] %s\n' "$(date -Is)" "$STEP"; }
root_sql(){ /usr/bin/mysql --no-defaults --protocol=socket --user=root --batch --skip-column-names "$@"; }
as_build(){ runuser -u "$BUILD_USER" -- env HOME="$WORK" DOTNET_CLI_HOME="$WORK" DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1 "$@"; }
boot_sql(){ as_build /usr/bin/mysql --defaults-file="$WORK/bootstrap.cnf" --binary-mode --local-infile=0 --skip-reconnect --default-character-set=utf8mb4 --max-allowed-packet=256M --batch --skip-column-names "$@"; }
cleanup(){
    local rc=$?
    trap - EXIT
    if (( BOOT_CREATED )); then
        if ! printf "DROP USER IF EXISTS '%s'@'127.0.0.1';\n" "$BOOT_USER" | root_sql >/dev/null 2>&1; then
            printf 'WARNING: temporary MySQL account %s could not be removed. Remove it before using this VM.\n' "$BOOT_USER" >&2
            rc=1
        fi
    fi
    rm -f -- "$WORK/bootstrap.cnf" "$STATE/runtime.cnf" "$STATE/runtime.password"
    unset BOOT_PASSWORD DB_PASSWORD || true
    if (( rc != 0 )); then
        printf '\nInstallation stopped (step: %s; exit: %s).\n' "$STEP" "$rc" >&2
        printf 'The game service was not started. Inspect %s; do not rerun on this partial VM. Restore the fresh snapshot and resolve the reported error.\n' "$LOG" >&2
    fi
    exit "$rc"
}

while (($#)); do
    case "$1" in
        --help|-h) usage; exit 0;;
        --dat-dir) (($# >= 2)) || die '--dat-dir requires a directory'; DAT_SOURCE=$2; shift 2;;
        --yes) ASSUME_YES=1; shift;;
        *) die "Unknown option: $1 (use --help)";;
    esac
done
[[ $(id -u) == 0 ]] || die 'Run via sudo on the target VM.'
[[ -r /etc/os-release ]] || die 'Cannot identify OS.'
# shellcheck disable=SC1091
. /etc/os-release
[[ ${ID:-} == ubuntu && ${VERSION_ID:-} == 24.04 && $(uname -m) == x86_64 ]] || die 'This installer targets Ubuntu Server 24.04 LTS x86_64 (amd64).'
[[ $(ps -p 1 -o comm=) == systemd ]] || die 'Run in a real Ubuntu VM with systemd, not WSL or a container.'
for path in "$STATE" "$ROOT" "$DATA" "$UNIT" "$MYSQL_CONF" /var/lib/mysql; do
    [[ ! -e $path && ! -L $path ]] || die "Existing path detected: $path. Use a fresh VM; no data will be overwritten."
done
for account in "$BUILD_USER" "$RUN_USER"; do
    ! getent passwd "$account" >/dev/null && ! getent group "$account" >/dev/null || die "Existing account/group: $account"
done
! command -v mysqld >/dev/null && ! command -v mariadbd >/dev/null || die 'An existing database server was detected; use a fresh VM.'
if [[ -n $DAT_SOURCE ]]; then
    DAT_SOURCE=$(realpath -e -- "$DAT_SOURCE") || die 'DAT directory not found.'
    [[ -d $DAT_SOURCE ]] || die 'DAT path is not a directory.'
    for dat in client_cell_1.dat client_portal.dat client_local_English.dat; do
        [[ -f $DAT_SOURCE/$dat && -s $DAT_SOURCE/$dat ]] || die "Missing/empty DAT: $dat"
    done
fi
# Conservative warning, not an allocation guarantee.
free_kb=$(df -Pk /var/lib | awk 'NR==2 { print $4 }')
[[ $free_kb =~ ^[0-9]+$ ]] && (( free_kb >= 20*1024*1024 )) || die 'At least 20 GiB free space under /var/lib required; 40 GB recommended.'
if (( ! ASSUME_YES )); then
    printf 'This creates a private ACE baseline on a NEW Ubuntu VM, installs packages and imports disposable schemas.\n'
    printf 'Snapshot the VM first. .NET 8/MySQL 8.0 are upstream end-of-life; do not expose the server publicly.\n'
    read -r -p 'Type INSTALL to proceed: ' reply
    [[ $reply == INSTALL ]] || die 'Cancelled by user.'
fi
install -d -m 0700 "$STATE"
touch "$LOG"; chmod 0600 "$LOG"
exec > >(tee -a "$LOG") 2>&1
trap cleanup EXIT

step 'Install build dependencies from Ubuntu repositories'
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends ca-certificates curl git unzip python3 openssl iproute2 dotnet-sdk-8.0
/usr/bin/dotnet --list-sdks | grep -E '^8\.0\.' >/dev/null || die 'Ubuntu .NET 8 SDK unavailable.'

step 'Create separate build and runtime service users'
useradd --system --user-group --no-create-home --home-dir "$WORK" --shell /usr/sbin/nologin "$BUILD_USER"
useradd --system --user-group --no-create-home --home-dir "$DATA" --shell /usr/sbin/nologin "$RUN_USER"
chgrp "$BUILD_USER" "$STATE"; chmod 0710 "$STATE"
install -d -o "$BUILD_USER" -g "$BUILD_USER" -m 0700 "$WORK"
install -d -o root -g "$RUN_USER" -m 0750 "$ROOT" "$APP"
install -d -o "$RUN_USER" -g "$RUN_USER" -m 0750 "$DATA"
install -d -o root -g "$RUN_USER" -m 0750 "$DATA/Dats" "$DATA/LocalMods"

step 'Fetch and build the pinned fork as an unprivileged user'
as_build git init --quiet "$SOURCE"
as_build git -C "$SOURCE" remote add origin "$REPO"
as_build git -C "$SOURCE" fetch --no-tags --depth=1 origin "$SOURCE_SHA"
as_build git -C "$SOURCE" -c advice.detachedHead=false checkout --detach FETCH_HEAD
[[ $(as_build git -C "$SOURCE" rev-parse HEAD) == "$SOURCE_SHA" ]] || die 'Source commit mismatch.'
(
    cd "$SOURCE"
    as_build /usr/bin/dotnet --version
    as_build /usr/bin/dotnet publish Source/ACE.Server/ACE.Server.csproj -c Release -p:Platform=x64 --no-self-contained -o "$PUBLISH"
)
for file in ACE.Server.dll ACE.Server.deps.json ACE.Server.runtimeconfig.json Config.js.example starterGear.json log4net.config.example; do
    [[ -s $PUBLISH/$file ]] || die "Missing build output: $file"
done
# Runtime files are root-owned, not writable by either service account.
cp -a -- "$PUBLISH/." "$APP/"
chown -R root:"$RUN_USER" "$APP"
chmod -R u=rwX,g=rX,o= "$APP"
install -m 0640 -o root -g "$RUN_USER" "$PUBLISH/log4net.config.example" "$APP/log4net.config"
# Keep the open-source custom SQL with the installation for later dev work.
cp -a -- "$SOURCE/Content" "$ROOT/Content"
chown -R root:"$RUN_USER" "$ROOT/Content"
chmod -R u=rwX,g=rX,o= "$ROOT/Content"

step 'Download and verify the pinned upstream world release'
as_build curl --fail --location --silent --show-error --retry 3 --proto '=https' --proto-redir '=https' -o "$WORK/world.zip" "$WORLD_URL"
printf '%s  %s\n' "$WORLD_SHA" "$WORK/world.zip" | sha256sum --check -
# Exactly one SQL member with the published filename (with or without a subdirectory).
# Stream the selected ZIP member without extracting untrusted archive paths.
as_build python3 - "$WORK/world.zip" "$WORLD_NAME" "$WORK/world.sql" <<'PY'
import sys, zipfile, shutil, pathlib
archive, expected, output = sys.argv[1:]
with zipfile.ZipFile(archive) as z:
    matches = [i for i in z.infolist() if not i.is_dir() and pathlib.PurePosixPath(i.filename).name == expected]
    if len(matches) != 1:
        raise SystemExit(f'Expected exactly one {expected} in archive; found {len(matches)}')
    if matches[0].file_size > 4 * 1024**3:
        raise SystemExit('World SQL unexpectedly exceeds 4 GiB')
    with z.open(matches[0]) as src, open(output, 'xb') as dst:
        shutil.copyfileobj(src, dst)
PY
[[ -s $WORK/world.sql ]] || die 'Empty world SQL.'

step 'Install MySQL and bind only to loopback'
apt-get install -y mysql-server
install -m 0644 /dev/null "$MYSQL_CONF"
cat > "$MYSQL_CONF" <<'EOF'
[mysqld]
bind-address=127.0.0.1
mysqlx=0
max_allowed_packet=256M
EOF
systemctl restart mysql.service
root_sql -e 'SELECT VERSION();'
[[ $(root_sql -e 'SELECT @@bind_address;') == 127.0.0.1 ]] || die 'MySQL is not loopback-only.'
# If a distro variation has an X listener despite the override, do not proceed.
if ss -H -ltn 'sport = :33060' | grep -q .; then die 'Unexpected MySQL X listener.'; fi
[[ $(root_sql -e "SELECT COUNT(*) FROM information_schema.schemata WHERE schema_name IN ('ace_auth','ace_shard','ace_world','ace_log','ace_town_control','ace_pk_kills');") == 0 ]] || die 'Existing ACE databases detected.'
[[ $(root_sql -e "SELECT COUNT(*) FROM mysql.user WHERE User IN ('$BOOT_USER','$DB_USER');") == 0 ]] || die 'Existing ACE DB accounts detected.'

step 'Create scoped bootstrap DB user (temporary)'
BOOT_PASSWORD=$(openssl rand -hex 24)
DB_PASSWORD=$(openssl rand -hex 24)
# Passwords are never passed as process arguments or written to the console log.
# SQL import runs without operating-system root or global database privileges.
printf "CREATE USER '%s'@'127.0.0.1' IDENTIFIED BY '%s';\n" "$BOOT_USER" "$BOOT_PASSWORD" | root_sql
BOOT_CREATED=1
for schema in "${SCHEMAS[@]}"; do
    grant_schema=${schema//_/\\_}
    printf 'GRANT ALL PRIVILEGES ON `%s`.* TO '\''%s'\''@'\''127.0.0.1'\'';\n' "$grant_schema" "$BOOT_USER" | root_sql
done
printf '[client]\nuser=%s\npassword=%s\nhost=127.0.0.1\nprotocol=tcp\n' "$BOOT_USER" "$BOOT_PASSWORD" > "$WORK/bootstrap.cnf"
chown "$BUILD_USER:$BUILD_USER" "$WORK/bootstrap.cnf"; chmod 0600 "$WORK/bootstrap.cnf"
boot_sql -e 'SELECT 1;' >/dev/null
printf 'phase\tsha256\tfile\n' > "$MANIFEST"

import_file(){
    local phase=$1 db=$2 sql=$3 hash label
    [[ -f $sql ]] || die "SQL file missing: $sql"
    label=${sql#"$SOURCE/"}
    printf '  %s: %s\n' "$phase" "$label"
    if [[ -n $db ]]; then
        boot_sql --database="$db" < "$sql" || die "SQL import failed: $label"
    else
        boot_sql < "$sql" || die "SQL import failed: $label"
    fi
    hash=$(sha256sum -- "$sql"); hash=${hash%% *}; hash=${hash#\\}
    printf '%s\t%s\t%s\n' "$phase" "$hash" "$label" >> "$MANIFEST"
}

step 'Import all six checked-in schemas on the empty instance'
for base in Authentication Shard World Log TownControl PKKills; do
    import_file base '' "$SOURCE/Database/Base/${base}Base.sql"
done
step 'Load the compatible-version candidate world release'
import_file world ace_world "$WORK/world.sql"
[[ $(boot_sql -e "SELECT COUNT(*) FROM ace_world.weenie WHERE class_Id=1 AND class_Name='human';") == 1 ]] || die 'World is missing required human template (WCID 1).'
printf 'World version row(s):\n'
boot_sql -e 'SELECT base_Version,patch_Version FROM ace_world.version;'

step 'Apply additional Doctide migrations'
UP="$SOURCE/Database/Updates"
import_file auth ace_auth "$UP/Authentication/2026-09-02-00-Add-Account-IP-Binding.sql"
# The checked-in LogBase already contains arena and rare tables. Replaying those
# older log updates would duplicate columns or recreate existing tables.
for sql in AddLogDbIndexes AddSeasonLeaderboardFeature AddStuckCharacterLogFeature; do
    import_file log ace_log "$UP/Log/$sql.sql"
done
# AddArchiveTables.sql has a missing semicolon at the end of the penultimate SELECT.
# Repair only that known delimiter, and add four unsigned, zero-initialized
# fields mapped by TownControlDbContext but absent from TownControlBase.sql.
python3 - "$UP/TownControl/AddArchiveTables.sql" "$WORK/TownControlArchive.fixed.sql" <<'PY'
import pathlib, re, sys
src, dst = map(pathlib.Path, sys.argv[1:])
s = src.read_text(encoding='utf-8-sig')
needle = r'^SELECT MAX\(event_id\) AS event_id FROM town_control_event GROUP BY town_id$'
fixed, count = re.subn(needle, lambda m: m.group(0) + ';', s, flags=re.MULTILINE)
if count != 1:
    raise SystemExit('Town-control archive migration no longer matches the pinned repair')
dst.write_text(fixed, encoding='utf-8')
PY
import_file town ace_town_control "$WORK/TownControlArchive.fixed.sql"
cat > "$WORK/TownControlAwards.sql" <<'SQL'
ALTER TABLE town
  ADD COLUMN attacker_awards_individual INT UNSIGNED NOT NULL DEFAULT 0,
  ADD COLUMN attacker_awards_total INT UNSIGNED NOT NULL DEFAULT 0,
  ADD COLUMN defender_awards_individual INT UNSIGNED NOT NULL DEFAULT 0,
  ADD COLUMN defender_awards_total INT UNSIGNED NOT NULL DEFAULT 0;
SQL
import_file town ace_town_control "$WORK/TownControlAwards.sql"
import_file legacy ace_pk_kills "$UP/PKKills/AddKillTypetoKill.sql"
import_file world-schema ace_world "$UP/World/dungeon_info_202603201744.sql"
# Apply shard fixes after loading the world, because some queries join ace_world.
while IFS= read -r -d '' sql; do import_file shard ace_shard "$sql"; done < <(find "$UP/Shard" -type f -name '*.sql' -print0 | LC_ALL=C sort -z)

step 'Apply custom content SQL in deterministic path order'
# This reproduces the fork's recursive path-based import approach without
# swallowing SQL errors, but uses stable C-locale sorting on Linux.
# Each file is explicitly checked; do not continue after partial mutations.
mapfile -d '' -t content_files < <(find "$SOURCE/Content/sql" -type f -iname '*.sql' -print0 | LC_ALL=C sort -z)
(( ${#content_files[@]} > 0 )) || die 'No custom content found.'
printf 'Importing %s content scripts (this can take several minutes).\n' "${#content_files[@]}"
for sql in "${content_files[@]}"; do import_file content ace_world "$sql"; done

step 'Verify required data and schemas'
boot_sql -e 'SELECT town_id,attacker_awards_individual,attacker_awards_total,defender_awards_individual,defender_awards_total FROM ace_town_control.town;'
boot_sql -e 'SELECT COUNT(*) FROM ace_world.dungeon_info; SELECT COUNT(*) FROM ace_world.weenie; SELECT COUNT(*) FROM ace_log.season_milestone; SELECT COUNT(*) FROM ace_log.stuck_character_log; SELECT COUNT(*) FROM ace_auth.account_ip_binding;'
[[ $(boot_sql -e "SELECT COUNT(*) FROM ace_world.weenie WHERE class_Id=1 AND class_Name='human';") == 1 ]] || die 'World content removed required human template.'
[[ $(boot_sql -e 'SELECT COUNT(*) FROM ace_town_control.town;') == 3 ]] || die 'Unexpected number of town rows.'

step 'Create non-administrative game database account'
printf "CREATE USER '%s'@'127.0.0.1' IDENTIFIED BY '%s';\n" "$DB_USER" "$DB_PASSWORD" | root_sql
for schema in ace_auth ace_shard ace_world ace_log ace_town_control; do
    grant_schema=${schema//_/\\_}
    printf 'GRANT SELECT, INSERT, UPDATE, DELETE ON `%s`.* TO '\''%s'\''@'\''127.0.0.1'\'';\n' "$grant_schema" "$DB_USER" | root_sql
done
printf '[client]\nuser=%s\npassword=%s\nhost=127.0.0.1\nprotocol=tcp\n' "$DB_USER" "$DB_PASSWORD" > "$STATE/runtime.cnf"
chmod 0600 "$STATE/runtime.cnf"
for schema in ace_auth ace_shard ace_world ace_log ace_town_control; do
    /usr/bin/mysql --defaults-file="$STATE/runtime.cnf" --batch --database="$schema" -e 'SHOW TABLES;' >/dev/null
done
printf '%s' "$DB_PASSWORD" > "$STATE/runtime.password"
chmod 0600 "$STATE/runtime.password"

step 'Generate an explicit loopback-only server configuration'
python3 - "$APP/Config.js.example" "$APP/Config.js" "$STATE/runtime.password" "$DATA" "$DB_USER" <<'PY'
import json, pathlib, sys
src, dst, secret, data, user = sys.argv[1:]
# Pinned upstream template has only whole-line // comments, no inline comments.
raw = pathlib.Path(src).read_text(encoding='utf-8-sig')
cfg = json.loads('\n'.join(line for line in raw.splitlines() if not line.lstrip().startswith('//')))
password = pathlib.Path(secret).read_text()
assert len(password) == 48 and all(c in '0123456789abcdef' for c in password)
server = cfg['Server']
server['WorldName'] = 'Doctide Development'
server['Network'].update(Host='127.0.0.1', Port=9000, MaximumAllowedSessions=8)
server['DatFilesDirectory'] = data + '/Dats'
server['ModsDirectory'] = data + '/LocalMods'
server['WorldDatabasePrecaching'] = False
server['Accounts']['AllowAutoAccountCreation'] = False
for key in ('AutoServerUpdateCheck','AutoUpdateWorldDatabase','AutoApplyDatabaseUpdates','AutoApplyWorldCustomizations','PurgeDeletedCharacters','PurgeOrphanedBiotas','PruneDeletedCharactersFromFriendLists','PruneDeletedObjectsFromShortcutBars','PruneDeletedCharactersFromSquelchLists'):
    cfg['Offline'][key] = False
cfg['Offline']['WorldCustomizationAddedPaths'] = []
cfg['DDD']['EnableDATPatching'] = False
for key, db in {'Authentication':'ace_auth','Shard':'ace_shard','World':'ace_world','Log':'ace_log','TownControl':'ace_town_control'}.items():
    assert key in cfg['MySql']
    cfg['MySql'][key].update(Host='127.0.0.1', Port=3306, Database=db, Username=user, Password=password)
with open(dst, 'x', encoding='utf-8') as f:
    json.dump(cfg, f, indent=2); f.write('\n')
PY
chown root:"$RUN_USER" "$APP/Config.js"; chmod 0640 "$APP/Config.js"
# Remove temporary credentials, and revoke the bootstrap account before enabling a service.
printf "DROP USER '%s'@'127.0.0.1';\n" "$BOOT_USER" | root_sql
BOOT_CREATED=0
rm -f -- "$WORK/bootstrap.cnf" "$STATE/runtime.cnf" "$STATE/runtime.password"
unset BOOT_PASSWORD DB_PASSWORD

step 'Install private systemd service (do not start or enable)'
cat > "$UNIT" <<'UNIT'
[Unit]
Description=Doctide ACE private development server
After=network.target mysql.service
Requires=mysql.service

[Service]
Type=simple
User=doctide
Group=doctide
WorkingDirectory=/var/lib/doctide
Environment=ACE_NONINTERACTIVE_CONSOLE=true
ExecStartPre=/usr/bin/test -s /var/lib/doctide/Dats/client_cell_1.dat
ExecStartPre=/usr/bin/test -s /var/lib/doctide/Dats/client_portal.dat
ExecStartPre=/usr/bin/test -s /var/lib/doctide/Dats/client_local_English.dat
ExecStart=/usr/bin/dotnet /opt/doctide/server/ACE.Server.dll
Restart=no
TimeoutStopSec=120
UMask=0027
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict
ReadWritePaths=/var/lib/doctide
ProtectHome=true

[Install]
WantedBy=multi-user.target
UNIT
chmod 0644 "$UNIT"
systemctl daemon-reload
systemd-analyze verify "$UNIT"

if [[ -n $DAT_SOURCE ]]; then
    step 'Copy your supplied client DAT files into the private DAT directory'
    for name in client_cell_1.dat client_portal.dat client_local_English.dat client_highres.dat; do
        if [[ -f $DAT_SOURCE/$name && -s $DAT_SOURCE/$name ]]; then
            install -o root -g "$RUN_USER" -m 0640 -- "$DAT_SOURCE/$name" "$DATA/Dats/$name"
        elif [[ $name != client_highres.dat ]]; then
            die "Required DAT disappeared: $name"
        fi
    done
fi
step 'Record installation metadata'
cat > "$STATE/installed.txt" <<EOF
installer=$VERSION
source=$SOURCE_SHA
world=$WORLD_TAG
world_archive_sha256=$WORLD_SHA
custom_sql_count=${#content_files[@]}
service=installed_not_started
EOF
chmod 0600 "$STATE/installed.txt"
printf '\nInstallation complete. Game service is NOT started or enabled.\n'
printf 'Code: %s\nData: %s\nConfig: %s/Config.js\nLog: %s\nSQL manifest: %s\n' "$APP" "$DATA" "$APP" "$LOG" "$MANIFEST"
printf 'After copying required DATs: sudo systemctl start doctide\n'
printf 'Check: sudo systemctl status doctide --no-pager; sudo journalctl -u doctide -n 100 --no-pager\n'
printf 'Keep loopback bindings; do not forward any ports. Read README for private admin setup and limitations.\n'
