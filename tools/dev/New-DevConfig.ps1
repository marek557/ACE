#Requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$DatDirectory,
    [ValidateNotNullOrEmpty()][string]$DatabaseUser = 'ace_dev',
    [ValidateRange(1, 65535)][int]$DatabasePort = 3306
)
$ErrorActionPreference = 'Stop'
if ($DatabaseUser -ieq 'root') { throw 'Use a dedicated development DB account, not root.' }
$root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$output = Join-Path $root 'artifacts/dev/server'
$template = Join-Path $output 'Config.js.example'
$target = Join-Path $output 'Config.js'
if (-not (Test-Path -LiteralPath $template -PathType Leaf)) { throw 'Run Build-Dev.ps1 first.' }
if (Test-Path -LiteralPath $target) { throw "Config already exists: $target. It will not be overwritten." }

$dats = (Resolve-Path -LiteralPath $DatDirectory).Path
foreach ($file in @('client_cell_1.dat', 'client_portal.dat', 'client_local_English.dat')) {
    if (-not (Test-Path -LiteralPath (Join-Path $dats $file) -PathType Leaf)) {
        throw "Required local DAT file missing: $file"
    }
}
if (-not (Test-Path -LiteralPath (Join-Path $dats 'client_highres.dat') -PathType Leaf)) {
    Write-Warning 'Optional client_highres.dat is missing.'
}

$config = Get-Content -LiteralPath $template -Raw | ConvertFrom-Json -AsHashtable -Depth 100
$config.Server.WorldName = 'Doctide Development'
$config.Server.Network.Host = '127.0.0.1'
$config.Server.Network.Port = 9000
$config.Server.Network.MaximumAllowedSessions = 8
$config.Server.DatFilesDirectory = $dats
$mods = Join-Path $output 'LocalMods'
if (Test-Path -LiteralPath $mods) {
    if (@(Get-ChildItem -LiteralPath $mods -Force).Count -ne 0) {
        throw 'LocalMods already contains files. Use an empty folder for the first boot.'
    }
} else {
    New-Item -ItemType Directory -Path $mods | Out-Null
}
$config.Server.ModsDirectory = $mods
$config.Server.WorldDatabasePrecaching = $false
$config.Server.Accounts.AllowAutoAccountCreation = $true
foreach ($key in @('AutoServerUpdateCheck', 'AutoUpdateWorldDatabase', 'AutoApplyDatabaseUpdates', 'AutoApplyWorldCustomizations', 'PurgeDeletedCharacters', 'PurgeOrphanedBiotas', 'PruneDeletedCharactersFromFriendLists', 'PruneDeletedObjectsFromShortcutBars', 'PruneDeletedCharactersFromSquelchLists')) {
    $config.Offline[$key] = $false
}
$config.DDD.EnableDATPatching = $false
$secret = Read-Host 'Password for the local development MySQL account' -AsSecureString
if ($secret.Length -eq 0) { $secret.Dispose(); throw 'A non-empty password is required.' }
try {
    $password = ConvertFrom-SecureString -SecureString $secret -AsPlainText
    foreach ($name in @('Authentication', 'Shard', 'World', 'Log', 'TownControl')) {
        if (-not $config.MySql.Contains($name)) { throw "Config template missing DB section $name." }
        $config.MySql[$name].Host = '127.0.0.1'
        $config.MySql[$name].Port = $DatabasePort
        $config.MySql[$name].Username = $DatabaseUser
        $config.MySql[$name].Password = $password
    }
    $json = ConvertTo-Json -InputObject $config -Depth 100
    # CreateNew ensures an existing configuration is never overwritten.
    $stream = [System.IO.File]::Open($target, [System.IO.FileMode]::CreateNew)
    try {
        $bytes = [System.Text.UTF8Encoding]::new($false).GetBytes($json)
        $stream.Write($bytes, 0, $bytes.Length)
    } finally { $stream.Dispose() }
} finally {
    $secret.Dispose()
    Remove-Variable password, json, config, bytes -ErrorAction SilentlyContinue
}
Write-Host "Created $target (ignored by Git; contains a local database password)."
Write-Host 'Database creation, SQL import, and server startup are separate steps. See docs/DEVELOPMENT.md.'
