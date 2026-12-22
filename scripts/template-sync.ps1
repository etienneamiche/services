#Requires -Version 7.4
<#
.SYNOPSIS
    Propage les templates : une branche, une issue et une PR par app dont une brique est en retard.

.DESCRIPTION
    Pour chaque app active de repos.yaml dont le front (template-react) ou le back (template-dotnet) est en retard :
      1. un worktree Git dans .worktrees/<app>, sur une branche partie de la branche par défaut de GitHub : le dossier de
         travail de l'app n'est jamais touché ;
      2. copier update de chaque brique en retard, avec les réponses de liaison d'update-project.ps1, dont tous les refus
         valent ici aussi ; puis pnpm install si le front a changé, pour suivre son package.json ;
      3. le doctor de l'app, hors réseau ;
      4. commit, push, issue et PR, puis les contrôles de l'app (checks.yml) sur la PR.

    Le harness n'est pas mis à jour ici : harness-sync.ps1 lui ouvre sa propre PR.
    Ne fusionne jamais. Un conflit, un refus ou un doctor en échec arrête l'app concernée, sans PR ; les autres
    continuent. Un worktree gardé se finit à la main.

.PARAMETER Name
    Apps à traiter, même si leur copie locale paraît à jour. Par défaut, toutes celles dont la copie locale est en retard.

.EXAMPLE
    ./scripts/template-sync.ps1 -WhatIf
    ./scripts/template-sync.ps1 -Name demo-stack
#>
[CmdletBinding(SupportsShouldProcess)]
param([string[]] $Name)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib' 'Services.psm1') -Force

$root = Get-ServicesRoot
$whatIf = $WhatIfPreference
$WhatIfPreference = $false
$config = Read-ReposConfig
$WhatIfPreference = $whatIf

$missing = @('git', 'copier', 'gh', 'pnpm' | Where-Object { -not (Get-Command $_ -ErrorAction SilentlyContinue) })
if ($missing) { Write-Host "Outils absents : $($missing -join ', '). Lancer scripts/setup-workstation.ps1." -ForegroundColor Red; exit 1 }

$apps = @{ repos = @($config.repos | Where-Object { $_.kind -eq 'app' }) }
$versions = @(Get-BrickVersions -Config $apps | Where-Object Brique -ne 'harness')
$unknown = @($Name | Where-Object { $_ -and $_ -notin $versions.Depot })
if ($unknown) { Write-Host "Apps inconnues, inactives ou sans brique de template : $($unknown -join ', ')." -ForegroundColor Red; exit 1 }
$sync = Select-SyncTarget -Versions $versions -Name $Name
if (-not $sync.Targets -and -not $sync.Blind) { Write-Host 'Aucune app en retard sur ses templates.' -ForegroundColor Green; exit 0 }

$results = @(
    foreach ($row in $sync.Blind) { [pscustomobject]@{ Depot = $row.Depot; Etat = 'mis de côté'; Detail = "version de $($row.Brique) inconnue, installée ou publiée : vérifier son fichier de réponses" } }
    foreach ($group in $sync.Targets | Group-Object Depot) {
        $app = $group.Name
        $repo = $config.repos | Where-Object name -eq $app
        $slug = "$($config.owner)/$app"
        $bricks = @($group.Group)
        $offer = Get-TemplateSync -Bricks $bricks
        if (-not $PSCmdlet.ShouldProcess($slug, "$($offer.Moves) : branche $($offer.Branch), issue et PR")) { continue }
        Write-Host "`n→ $app : $($offer.Moves)" -ForegroundColor Cyan
        Invoke-RepoSync -Slug $slug -RepoPath $repo.fullPath -Worktree (Join-Path $root '.worktrees' $app) -Branch $offer.Branch `
            -Title $offer.Title -Subject $offer.Subject -Update { param($path) Invoke-TemplateUpdate -Path $path -Name $app -Config $config -Bricks $bricks }
    }
)
if ($results) { $results | Format-Table Depot, Etat, Detail -AutoSize -Wrap | Out-Host }
# Un aperçu n'a rien tenté : une version inconnue ne le met pas en échec.
exit ([int] [bool] ($results | Where-Object { $_.Etat -eq 'arrêté' -or ($_.Etat -eq 'mis de côté' -and -not $WhatIfPreference) }))
