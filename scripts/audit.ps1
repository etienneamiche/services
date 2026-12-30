#Requires -Version 7.4
<#
.SYNOPSIS
    Etat de l'écosystème : versions en retard, CI, publications en attente, PR ouvertes et conventions de chaque dépôt.

.DESCRIPTION
    Pour chaque dépôt actif de repos.yaml, sur sa branche par défaut de GitHub :
      - branches    : main par défaut, et pas de branche develop ;
      - versions    : harness et templates en retard sur leur dernier tag (comme harness-status.ps1) ;
      - CI          : dernier passage terminé de chaque workflow, en échec ou non ;
      - publication : commits arrivés depuis la dernière version (dans libs, paquet par paquet) ;
      - PR          : PR ouvertes, et celles qui ne sont liées à aucune issue (hors Renovate) ;
      - commits     : messages hors convention depuis la dernière version, ou les derniers sans tag (30 au plus ; pas dans
                      project-ideas ; dans libs, depuis le dernier tag, tous paquets confondus).

    Avec -Package, liste plutôt les dépôts qui déclarent un paquet npm ou NuGet, et la version demandée.

    Un contrôle illisible est un FAIL, et n'arrête pas les autres. Rien n'est écrit sur GitHub sans -IssueTitle ; dans les
    dépôts locaux, seul git fetch --prune --tags passe. Les failles connues (CVE) ne sont pas vérifiées. L'état des postes
    et des fichiers du harness, c'est harness-doctor.ps1.

.PARAMETER Name
    Dépôts à examiner. Par défaut, tous les dépôts actifs.

.PARAMETER Package
    Nom exact d'un paquet : « react », « Npgsql »…

.PARAMETER IssueTitle
    Avec -Package : ouvre une issue `bug` de ce titre dans chaque dépôt concerné, sauf s'il en a déjà une ouverte.

.PARAMETER IssueBody
    Le corps de ces issues ; la liste des fichiers concernés du dépôt y est ajoutée.

.EXAMPLE
    ./scripts/audit.ps1
    ./scripts/audit.ps1 -Package Npgsql
    ./scripts/audit.ps1 -Package Npgsql -IssueTitle "Npgsql 10.0.1 perd des connexions" -WhatIf
#>
[CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'State')]
param(
    [string[]] $Name,
    [Parameter(ParameterSetName = 'Package', Mandatory)] [ValidatePattern('^@?[\w./-]+$')] [string] $Package,
    [Parameter(ParameterSetName = 'Package')] [string] $IssueTitle,
    [Parameter(ParameterSetName = 'Package')] [string] $IssueBody = ''
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib' 'Services.psm1') -Force
$whatIf = $WhatIfPreference
$WhatIfPreference = $false
$config = Read-ReposConfig
$WhatIfPreference = $whatIf

$repos = @($config.repos | Where-Object { $_.status -eq 'active' -and (-not $Name -or $_.name -in $Name) })
$unknown = @($Name | Where-Object { $_ -and $_ -notin $repos.name })
if ($unknown) { Write-Host "Dépôts inconnus ou inactifs : $($unknown -join ', ')." -ForegroundColor Red; exit 1 }

# La branche par défaut de GitHub, à jour : ni le dossier de travail, ni la branche courante ne comptent.
$heads = @{}
$rows = [System.Collections.Generic.List[object]]::new()
function Add-Row([string] $Repo, [string] $Item, [string] $State, [string] $Detail) {
    $rows.Add([pscustomobject]@{ Depot = $Repo; Controle = $Item; Etat = $State; Detail = $Detail })
}
foreach ($repo in $repos) {
    if (-not (Test-Path (Join-Path $repo.fullPath '.git'))) { Add-Row $repo.name 'dépôt' 'FAIL' 'non cloné (pull-all.ps1)'; continue }
    $branch = gh repo view "$($config.owner)/$($repo.name)" --json defaultBranchRef --jq .defaultBranchRef.name 2>$null
    if ($LASTEXITCODE -ne 0 -or -not $branch) { Add-Row $repo.name 'dépôt' 'FAIL' 'illisible sur GitHub'; continue }
    # --prune : sans lui, une branche develop supprimée sur GitHub resterait signalée.
    git -C $repo.fullPath fetch --quiet --prune --tags origin 2>$null
    if ($LASTEXITCODE -ne 0) { Add-Row $repo.name 'dépôt' 'FAIL' 'git fetch impossible'; continue }
    $heads[$repo.name] = $branch
}

# --- Un paquet ----------------------------------------------------------------------
if ($Package) {
    $uses = @(foreach ($repo in $repos | Where-Object { $heads.ContainsKey($_.name) }) {
            Get-PackageUses -Path $repo.fullPath -Ref "origin/$($heads[$repo.name])" -Package $Package |
                Select-Object @{ n = 'Depot'; e = { $repo.name } }, Version, Fichier
        })
    $rows | Format-Table Depot, Etat, Detail -AutoSize | Out-Host
    if (-not $uses) { Write-Host "« $Package » n'est déclaré dans aucun dépôt lu." -ForegroundColor Green; exit ([int] ($rows.Count -gt 0)) }
    $uses | Format-Table Depot, Version, Fichier -AutoSize | Out-Host
    if (-not $IssueTitle) { exit ([int] ($rows.Count -gt 0)) }

    $issues = @(foreach ($group in $uses | Group-Object Depot) {
            Open-PackageIssue -Slug "$($config.owner)/$($group.Name)" -Package $Package -Title $IssueTitle -Body $IssueBody -Uses $group.Group -WhatIf:$WhatIfPreference
        })
    $issues | Format-Table Depot, Etat, Detail -AutoSize -Wrap | Out-Host
    exit ([int] ($rows.Count -gt 0 -or [bool] ($issues | Where-Object Etat -in 'refusée', 'illisible')))
}

# --- L'état de chaque dépôt -----------------------------------------------------------
$read = @($repos | Where-Object { $heads.ContainsKey($_.name) })
$refs = @{}
foreach ($repo in $read) { $refs[$repo.name] = "origin/$($heads[$repo.name])" }
$versions = @(Get-BrickVersions -Config @{ repos = $read } -Refs $refs)
foreach ($repo in $read) {
    $mine = @($versions | Where-Object Depot -eq $repo.name)
    # Une erreur imprévue dans un dépôt ne coûte pas l'examen des autres.
    try { Get-RepoAudit -Slug "$($config.owner)/$($repo.name)" -Path $repo.fullPath -Branch $heads[$repo.name] -Kind $repo.kind -Versions $mine | ForEach-Object { $rows.Add($_) } }
    catch { Add-Row $repo.name 'examen' 'FAIL' "interrompu : $($_.Exception.Message)" }
}
$rows | Format-Table Depot, Controle, Etat, Detail -AutoSize -Wrap | Out-Host
$warn = @($rows | Where-Object Etat -eq 'WARN').Count
$fail = @($rows | Where-Object Etat -eq 'FAIL').Count
Write-Host "$fail échec(s), $warn avertissement(s)." -ForegroundColor ($fail ? 'Red' : $warn ? 'Yellow' : 'Green')
exit ([int] ($fail -gt 0))
