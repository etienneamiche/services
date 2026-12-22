#Requires -Version 7.4
<#
.SYNOPSIS
    Etat de l'écosystème : versions en retard, CI, publications en attente, PR ouvertes et conventions de chaque dépôt.

.DESCRIPTION
    Pour chaque dépôt actif de repos.yaml, sur sa branche par défaut de GitHub :
      - versions    : harness et templates en retard sur leur dernier tag (comme harness-status.ps1) ;
      - CI          : dernier passage de chaque workflow, en échec ou non ;
      - publication : commits arrivés depuis la dernière version ;
      - PR          : PR ouvertes, et celles qui ne sont liées à aucune issue (hors Renovate) ;
      - commits     : messages hors convention depuis la dernière version (30 au plus ; pas dans project-ideas).

    Avec -Package, liste plutôt les dépôts qui déclarent un paquet npm ou NuGet, et la version demandée.

    Lecture seule, sauf -IssueTitle. Les failles connues (CVE) ne sont pas vérifiées. L'état des postes et des fichiers du
    harness, c'est harness-doctor.ps1.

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
    git -C $repo.fullPath fetch --quiet --tags origin 2>$null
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

    $failed = $rows.Count -gt 0
    foreach ($group in $uses | Group-Object Depot) {
        $slug = "$($config.owner)/$($group.Name)"
        $open = gh issue list --repo $slug --state open --limit 500 --json title,url | ConvertFrom-Json
        if ($LASTEXITCODE -ne 0) { Write-Host "$slug : issues illisibles." -ForegroundColor Red; $failed = $true; continue }
        $known = @($open | Where-Object title -ceq $IssueTitle)
        if ($known) { Write-Host "$slug : déjà ouverte, $($known[0].url)"; continue }
        if (-not $PSCmdlet.ShouldProcess($slug, "issue « $IssueTitle »")) { continue }
        $files = ($group.Group | ForEach-Object { "- ``$($_.Fichier)`` : $($_.Version)" }) -join "`n"
        $url = gh issue create --repo $slug --title $IssueTitle --label bug --body "$IssueBody`n`n## Où ``$Package`` est déclaré`n`n$files".Trim()
        if ($LASTEXITCODE -ne 0) { Write-Host "$slug : issue refusée." -ForegroundColor Red; $failed = $true } else { Write-Host "$slug : $url" -ForegroundColor Green }
    }
    exit ([int] $failed)
}

# --- L'état de chaque dépôt -----------------------------------------------------------
$versions = @(Get-BrickVersions -Config @{ repos = $repos })
foreach ($repo in $repos | Where-Object { $heads.ContainsKey($_.name) }) {
    $slug = "$($config.owner)/$($repo.name)"
    $ref = "origin/$($heads[$repo.name])"

    $mine = @($versions | Where-Object Depot -eq $repo.name)
    $late = @($mine | Where-Object Etat -ne 'à jour')
    if ($late) { Add-Row $repo.name 'versions' 'WARN' (($late | ForEach-Object { "$($_.Brique) $($_.Installee) : $($_.Etat) ($($_.Derniere))" }) -join ', ') }
    elseif ($mine) { Add-Row $repo.name 'versions' 'OK' (($mine | ForEach-Object { "$($_.Brique) $($_.Installee)" }) -join ', ') }

    $runs = gh run list --repo $slug --branch $heads[$repo.name] --limit 50 --json workflowName,conclusion,status,url | ConvertFrom-Json
    if ($LASTEXITCODE -ne 0) { Add-Row $repo.name 'CI' 'FAIL' 'passages illisibles' }
    elseif ($runs) {
        # La liste va du plus récent au plus ancien : le premier passage terminé de chaque workflow.
        $last = @($runs | Where-Object status -eq 'completed' | Group-Object workflowName | ForEach-Object { $_.Group[0] })
        $red = @($last | Where-Object conclusion -notin 'success', 'skipped', 'neutral')
        if ($red) { Add-Row $repo.name 'CI' 'WARN' (($red | ForEach-Object { "$($_.workflowName) : $($_.conclusion) $($_.url)" }) -join ', ') }
        elseif ($last) { Add-Row $repo.name 'CI' 'OK' ($last.workflowName -join ', ') }
    }

    $tag = git -C $repo.fullPath describe --tags --abbrev=0 $ref 2>$null
    $range = $tag ? "$tag..$ref" : $ref
    if ($tag) {
        $count = [int] (git -C $repo.fullPath rev-list --count --no-merges $range)
        Add-Row $repo.name 'publication' ($count ? 'INFO' : 'OK') ($count ? "$count commit(s) depuis $tag" : "tout est dans $tag")
    }

    $prs = gh pr list --repo $slug --state open --limit 100 --json number,headRefName,closingIssuesReferences | ConvertFrom-Json
    if ($LASTEXITCODE -ne 0) { Add-Row $repo.name 'PR' 'FAIL' 'PR illisibles' }
    elseif ($prs) {
        $alone = @($prs | Where-Object { $_.headRefName -notlike 'renovate/*' -and -not $_.closingIssuesReferences })
        $list = ($prs | ForEach-Object { "#$($_.number)" }) -join ', '
        if ($alone) { Add-Row $repo.name 'PR' 'WARN' "$($prs.Count) ouverte(s) : $list ; sans issue liée : $(($alone | ForEach-Object { "#$($_.number)" }) -join ', ')" }
        else { Add-Row $repo.name 'PR' 'INFO' "$($prs.Count) ouverte(s) : $list" }
    }

    $subjects = @(git -C $repo.fullPath log --no-merges --max-count=30 --format=%s $range)
    # Les idées se commitent sans issue.
    $bad = @($subjects | Where-Object { $repo.kind -ne 'ideas' } | Where-Object { -not (Test-CommitSubject $_) })
    if ($bad) { Add-Row $repo.name 'commits' 'WARN' "$($bad.Count) hors convention : $(($bad | Select-Object -First 3) -join ' | ')" }
}
$rows | Format-Table Depot, Controle, Etat, Detail -AutoSize -Wrap | Out-Host
$warn = @($rows | Where-Object Etat -eq 'WARN').Count
$fail = @($rows | Where-Object Etat -eq 'FAIL').Count
Write-Host "$fail échec(s), $warn avertissement(s)." -ForegroundColor ($fail ? 'Red' : $warn ? 'Yellow' : 'Green')
exit ([int] ($fail -gt 0))
