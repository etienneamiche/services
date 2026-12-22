#Requires -Version 7.4
<#
.SYNOPSIS
    Affiche la version du harness et des templates de chaque dépôt, comparée au dernier tag publié.

.DESCRIPTION
    Lit les fichiers de réponses de Copier dans les dépôts actifs de repos.yaml, tels qu'ils sont sur le disque
    (pull-all.ps1 les met à jour), et le dernier tag de chaque source. N'écrit rien.
    Etat : à jour, retard (correctif, mineur ou majeur, selon le premier chiffre qui change), en avance (version de
    développement) ou inconnu.

.PARAMETER Late
    N'affiche que les retards.

.EXAMPLE
    ./scripts/harness-status.ps1
    ./scripts/harness-status.ps1 -Late
#>
[CmdletBinding()]
param([switch] $Late)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib' 'Services.psm1') -Force

$rows = @(Get-BrickVersions -Config (Read-ReposConfig))
$behind = @($rows | Where-Object Etat -like 'retard*')
$shown = $Late ? $behind : $rows
if ($shown) { $shown | Format-Table Depot, Brique, Installee, Derniere, Etat -AutoSize | Out-Host }
if ($behind) { Write-Host "$($behind.Count) brique(s) en retard : harness-sync.ps1 propage le harness, update-project.ps1 met à jour les briques d'une app." -ForegroundColor Yellow }
elseif (-not $rows) { Write-Host 'Aucun dépôt lu : rien de cloné (pull-all.ps1) ?' -ForegroundColor Yellow }
elseif ($rows.Etat -contains 'inconnu') { Write-Host 'Aucun retard connu, mais des versions sont inconnues.' -ForegroundColor Yellow }
else { Write-Host 'Aucun retard.' -ForegroundColor Green }
