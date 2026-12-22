#Requires -Version 7.4
<#
.SYNOPSIS
    Propage une version du harness : une branche, une issue et une PR par dépôt en retard.

.DESCRIPTION
    Pour chaque dépôt actif de repos.yaml dont le harness est en retard sur la version visée :
      1. un worktree Git dans .worktrees/<dépôt>, sur une branche chore/harness-vX.Y.Z partie de la branche par défaut
         de GitHub : le dossier de travail du dépôt n'est jamais touché, même s'il a des changements en cours ;
      2. contrôle des fichiers du harness : un fichier modifié à la main (et commité) ou absent arrête ce dépôt ;
      3. copier update vers la version visée ; le conflit sans objet du manifeste est résolu (Resolve-ManifestConflict) ;
      4. le doctor du dépôt, hors réseau ;
      5. commit (le pre-commit du dépôt tourne), push, issue et PR, puis suppression du worktree.

    Ne fusionne jamais : chaque PR passe par la revue auditor et ta validation.
    Les dépôts passent l'un après l'autre : deux copier update simultanés se disputent le cache de Copier.
    Un conflit réel ou un doctor en échec arrête le dépôt concerné, sans commit ni PR. Son worktree est gardé, pour
    finir à la main ; les autres dépôts continuent. Un dépôt dont la branche existe déjà est passé.

.PARAMETER Name
    Dépôts à traiter, même si leur copie locale paraît à jour : seule compte alors la branche par défaut de GitHub. Par
    défaut, tous ceux dont la copie locale est en retard.

.PARAMETER Version
    Version visée (vX.Y.Z). Par défaut, le dernier tag du harness.

.EXAMPLE
    ./scripts/harness-sync.ps1 -WhatIf
    ./scripts/harness-sync.ps1
    ./scripts/harness-sync.ps1 -Name libs, template-react
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string[]] $Name,
    [ValidatePattern('^v\d+\.\d+\.\d+$')] [string] $Version
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib' 'Services.psm1') -Force

$root = Get-ServicesRoot
$whatIf = $WhatIfPreference
$WhatIfPreference = $false
$config = Read-ReposConfig
$WhatIfPreference = $whatIf

$missing = @('git', 'copier', 'gh' | Where-Object { -not (Get-Command $_ -ErrorAction SilentlyContinue) })
if ($missing) { Write-Host "Outils absents : $($missing -join ', '). Lancer scripts/setup-workstation.ps1." -ForegroundColor Red; exit 1 }

$versions = @(Get-BrickVersions -Config $config -Brick 'harness' -Latest $Version)
$unknown = @($Name | Where-Object { $_ -and $_ -notin $versions.Depot })
if ($unknown) { Write-Host "Dépôts inconnus, inactifs ou sans harness : $($unknown -join ', ')." -ForegroundColor Red; exit 1 }
$sync = Select-SyncTarget -Versions $versions -Name $Name
if (-not $sync.Targets -and -not $sync.Blind) { Write-Host 'Aucun dépôt en retard sur cette version du harness.' -ForegroundColor Green; exit 0 }

$results = @(
    foreach ($row in $sync.Blind) { [pscustomobject]@{ Depot = $row.Depot; Etat = 'mis de côté'; Detail = 'version du harness inconnue, installée ou publiée : vérifier .copier-answers.harness.yml' } }
    foreach ($target in $sync.Targets) {
        $repo = $config.repos | Where-Object name -eq $target.Depot
        $to = $target.Derniere
        $slug = "$($config.owner)/$($target.Depot)"
        if (-not $PSCmdlet.ShouldProcess($slug, "harness $($target.Installee) → $to : branche chore/harness-$to, issue et PR")) { continue }
        Write-Host "`n→ $($target.Depot) : harness $($target.Installee) → $to" -ForegroundColor Cyan
        Invoke-RepoSync -Slug $slug -RepoPath $repo.fullPath -Worktree (Join-Path $root '.worktrees' $target.Depot) -Branch "chore/harness-$to" `
            -Title "Harness $to" -Subject "chore(harness): update to $to" -Update {
            param($path)
            $from = (Get-ProjectBricks -Path $path).harness._commit
            if (-not (Test-Path (Join-Path $path '.harness' 'manifest.json'))) { throw 'manifeste du harness absent : impossible de savoir si ses fichiers sont intacts (post-install.ps1 le crée)' }
            $drift = Get-HarnessDrift -Path $path
            if ($drift) { throw "fichiers du harness modifiés à la main ou absents : $($drift -join ', ')" }
            Invoke-CopierUpdate -Path $path -Dir $path -Answers '.copier-answers.harness.yml' -Ref $to -Harness
            "Mise à jour du harness de $from en $to, par ``copier update``. Le détail est dans le [CHANGELOG du harness](https://github.com/$($config.owner)/harness/blob/$to/CHANGELOG.md)."
        }
    }
)
if ($results) { $results | Format-Table Depot, Etat, Detail -AutoSize -Wrap | Out-Host }
# Un aperçu n'a rien tenté : une version inconnue ne le met pas en échec.
exit ([int] [bool] ($results | Where-Object { $_.Etat -eq 'arrêté' -or ($_.Etat -eq 'mis de côté' -and -not $WhatIfPreference) }))
