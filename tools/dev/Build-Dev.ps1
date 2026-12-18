#Requires -Version 5.1
[CmdletBinding()]
param(
    [ValidateSet('Debug', 'Release')]
    [string]$Configuration = 'Debug'
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$project = Join-Path $root 'Source/ACE.Server/ACE.Server.csproj'
$output = Join-Path $root 'artifacts/dev/server'

Push-Location $root
try {
    if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) {
        throw 'Install the x64 .NET 8 SDK before building.'
    }
    $sdk = & dotnet --version
    if ($LASTEXITCODE -ne 0 -or $sdk -notmatch '^8\.0\.') {
        throw 'A supported .NET 8 SDK could not be selected. See global.json.'
    }
    Write-Host "Building ACE Server with SDK $sdk ($Configuration, x64)"
    & dotnet build $project --configuration $Configuration '-p:Platform=x64' --output $output
    if ($LASTEXITCODE -ne 0) { throw "Build failed (exit $LASTEXITCODE)." }
    foreach ($file in @('ACE.Server.dll', 'Config.js.example', 'starterGear.json', 'DatabaseSetupScripts/Base/LogBase.sql', 'DatabaseSetupScripts/Base/TownControlBase.sql')) {
        if (-not (Test-Path -LiteralPath (Join-Path $output $file) -PathType Leaf)) {
            throw "Expected build output missing: $file"
        }
    }
    Write-Host "Build complete: $output"
    Write-Host 'No server was started and no database was changed.'
} finally {
    Pop-Location
}
