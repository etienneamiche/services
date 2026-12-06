#Requires -Version 7.4
<#
.SYNOPSIS
    Lance une app en local, depuis la racine services.

.DESCRIPTION
    Délègue au scripts/launch.ps1 de l'app, fourni par son harness. Le dossier de l'app vient de
    repos.yaml, sinon services/<App> (projet généré par new-project.ps1 -Local).
    Refuse une app « planned », absente du disque ou sans scripts/launch.ps1.

.PARAMETER DryRun
    Transmis au script de l'app : affiche les commandes sans les lancer.

.EXAMPLE
    ./scripts/launch.ps1 carnet
    ./scripts/launch.ps1 carnet -DryRun
#>
param(
    [Parameter(Mandatory, Position = 0)] [string] $App,
    [switch] $DryRun
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib' 'Services.psm1') -Force

try { $launch = Resolve-LaunchScript -App $App -Config (Read-ReposConfig) }
catch {
    Write-Host $_.Exception.Message -ForegroundColor Red
    exit 1
}

$arguments = @('-NoProfile', '-File', $launch) + @(if ($DryRun) { '-DryRun' })
pwsh @arguments
exit $LASTEXITCODE
