#Requires -Version 7.4
<#
.SYNOPSIS
    Propage les templates : une branche, une issue et une PR par app dont une brique est en retard.

.DESCRIPTION
    Pour chaque app active de repos.yaml dont le front (template-react) ou le back (template-dotnet) est en retard :
      1. un worktree Git dans .worktrees/<app>, sur une branche partie de la branche par défaut de GitHub : le dossier de
         travail de l'app n'est jamais touché ;
      2. copier update de chaque brique en retard, avec les réponses de liaison d'update-project.ps1, dont tous les refus
         valent ici aussi ; puis pnpm install, pour suivre le package.json ;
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

$versions = @(Get-BrickVersions -Config $config | Where-Object Brique -ne 'harness')
$unknown = @($Name | Where-Object { $_ -and $_ -notin $versions.Depot })
if ($unknown) { Write-Host "Apps inconnues, inactives ou sans brique de template : $($unknown -join ', ')." -ForegroundColor Red; exit 1 }
$blind = @($versions | Where-Object { (-not $Name -or $_.Depot -in $Name) -and $_.Etat -eq 'inconnu' })
if ($blind) { Write-Host "Version inconnue, installée ou publiée : $(($blind | ForEach-Object { "$($_.Depot) ($($_.Brique))" }) -join ', '). Vérifier le fichier de réponses de la brique." -ForegroundColor Red; exit 1 }
$late = @($versions | Where-Object { (-not $Name -or $_.Depot -in $Name) -and ($Name -or $_.Etat -like 'retard*') } | Group-Object Depot)
if (-not $late) { Write-Host 'Aucune app en retard sur ses templates.' -ForegroundColor Green; exit 0 }

$results = foreach ($group in $late) {
    $app = $group.Name
    $repo = $config.repos | Where-Object name -eq $app
    $slug = "$($config.owner)/$app"
    $title = "Templates : $(($group.Group | ForEach-Object { "$($_.Brique) $($_.Derniere)" }) -join ', ')"
    $branch = "chore/templates-$(($group.Group | ForEach-Object { "$($_.Brique)-$($_.Derniere)" }) -join '-')"
    $moves = ($group.Group | ForEach-Object { "$($_.Brique) $($_.Installee) → $($_.Derniere)" }) -join ', '
    if (-not $PSCmdlet.ShouldProcess($slug, "$moves : branche $branch, issue et PR")) { continue }
    Write-Host "`n→ $app : $moves" -ForegroundColor Cyan
    Invoke-RepoSync -Slug $slug -RepoPath $repo.fullPath -Worktree (Join-Path $root '.worktrees' $app) -Branch $branch `
        -Title $title -Subject "chore(templates): update $(($group.Group | ForEach-Object { "$($_.Brique) to $($_.Derniere)" }) -join ' and ')" -Update {
        param($path)
        # Versions, réponses et refus se lisent dans le worktree : le dossier de travail peut être en retard sur GitHub.
        $state = Resolve-ProjectState -Name $app -Config $config -Path $path
        $plan = @(Get-UpdatePlan -State $state | Where-Object Brick -ne 'harness')
        $refusal = Get-UpdateRefusal -Plan $plan
        if ($refusal) { throw $refusal }
        foreach ($step in $plan) {
            $target = $group.Group | Where-Object Brique -eq $step.Brick
            if (-not $target) { continue }
            Invoke-CopierUpdate -Path $path -Dir (Join-Path $path $step.Dir) -Answers $step.Answers -Data $step.Data -Ref $target.Derniere
        }
        # Un conflit dans package.json rendrait l'installation impossible : Invoke-RepoSync s'arrêtera sur lui.
        if ($state.Archi.Frontend -eq 'react' -and -not (Get-ProjectChanges -Path $path).Conflicts) {
            $out = pnpm --dir (Join-Path $path 'frontend') install --no-frozen-lockfile 2>&1 | Out-String
            if ($LASTEXITCODE -ne 0) { throw "pnpm install : $($out.Trim())" }
        }
        $lines = $group.Group | ForEach-Object {
            $source = $state.Bricks[$_.Brique]._src_path -replace '^gh:', 'https://github.com/'
            "- $($_.Brique) : $($state.Bricks[$_.Brique]._commit) → $($_.Derniere) ([notes de version]($source/releases/tag/$($_.Derniere)))"
        }
        "Mise à jour des templates de l'app, par ``copier update`` :`n`n$($lines -join "`n")"
    }
}
if ($WhatIfPreference) { exit 0 }

$results | Format-Table Depot, Etat, Detail -AutoSize -Wrap | Out-Host
exit ([int] [bool] ($results | Where-Object Etat -eq 'arrêté'))
