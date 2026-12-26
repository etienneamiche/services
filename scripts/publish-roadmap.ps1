#Requires -Version 7.4
<#
.SYNOPSIS
    Ouvre les issues d'une roadmap : un milestone par version, une issue par feature, et leur numéro écrit dans ROADMAP.md.

.DESCRIPTION
    Lit ROADMAP.md du projet <Name> : une version est un titre « ## v0.1 — Nom », une feature une ligne « 1. **Titre** » et
    les lignes en retrait qui la suivent. Chaque feature sans numéro reçoit une issue `feature`, sa carte en « Idée » dans le
    Project, et « (#n) » après son titre.

    Se relance sans risque : une feature qui a son numéro n'est pas touchée, et une issue du même titre et du même milestone
    est reprise au lieu d'être créée deux fois. ROADMAP.md est modifié, jamais commité.

    new-project.ps1 le lance à la création du projet. Le lancer à la main pour les versions ajoutées ensuite.

.PARAMETER Name
    Nom du projet, dans repos.yaml.
.PARAMETER Version
    Seulement ces versions. Par défaut, toutes celles qui ont des lignes numérotées.

.EXAMPLE
    ./scripts/publish-roadmap.ps1 -Name wiki -WhatIf
    ./scripts/publish-roadmap.ps1 -Name wiki -Version v0.2
#>
[CmdletBinding(SupportsShouldProcess)]
param([Parameter(Mandatory)] [string] $Name, [string[]] $Version)

$ErrorActionPreference = 'Stop'
# -WhatIf ne doit pas s'appliquer au chargement des modules : il afficherait leurs alias.
$whatIf = $WhatIfPreference
$WhatIfPreference = $false
Import-Module (Join-Path $PSScriptRoot 'lib' 'Services.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'lib' 'Roadmap.psm1') -Force
$config = Read-ReposConfig
$WhatIfPreference = $whatIf

$repo = $config.repos | Where-Object { $_.name -eq $Name } | Select-Object -First 1
if (-not $repo) { Write-Host "« $Name » n'est pas dans repos.yaml." -ForegroundColor Red; exit 1 }
$file = Join-Path $repo.fullPath 'ROADMAP.md'
if (-not (Test-Path -LiteralPath $file)) { Write-Host "$file absent." -ForegroundColor Red; exit 1 }
$slug = "$($config.owner)/$Name"

# Une erreur de format se corrige dans le fichier : elle s'annonce avant toute création, sans conseiller de relancer.
try { $features = @(ConvertFrom-Roadmap -Lines @(Get-Content -LiteralPath $file) | Where-Object { -not $Version -or $_.Version -in $Version }) }
catch { Write-Host "$file : $($_.Exception.Message)." -ForegroundColor Red; exit 1 }
if (-not $features) { Write-Host "$file : aucune feature à publier. Une version « ## v0.1 — Nom », puis des lignes « 1. **Titre** »." -ForegroundColor Red; exit 1 }

if (-not $PSCmdlet.ShouldProcess($slug, 'créer les milestones et les issues de ROADMAP.md')) {
    $features | Format-Table Version, Issue, Title -AutoSize | Out-Host
    exit 0
}

$board = Join-Path $repo.fullPath '.harness' 'tools' 'board.ps1'
$noCard = [System.Collections.Generic.List[int]]::new()
try {
    # Out-Host au fil de l'eau : en cas d'arrêt, on voit ce qui est déjà créé.
    Publish-Roadmap -Path $file -Repo $slug -Version $Version -OnCreated {
        param($number)
        if (Test-Path -LiteralPath $board) { pwsh -NoProfile -File $board -Issue $number -Status 'Idée' -Repo $slug *> $null; if ($LASTEXITCODE -eq 0) { return } }
        $noCard.Add($number)
    } | ForEach-Object { Write-Host "$($_.Version)  #$($_.Issue)  $($_.Titre)  ($($_.Etat))" }
}
catch {
    Write-Host "Arrêt : $($_.Exception.Message)" -ForegroundColor Red
    Write-Host 'Relancer la même commande reprend où elle s''est arrêtée.' -ForegroundColor Yellow
    exit 1
}
if ($noCard.Count) {
    # Une relance ne les reprend pas : elle ramènerait en « Idée » les cartes déjà avancées.
    Write-Host "Sans carte dans le Project : $(($noCard | ForEach-Object { "#$_" }) -join ', ')." -ForegroundColor Yellow
    if (-not (Test-Path -LiteralPath $board)) { Write-Host "$board absent : installer le harness dans le projet, puis placer les cartes." -ForegroundColor Yellow }
    else { foreach ($n in $noCard) { Write-Host "  pwsh -NoProfile -File '$board' -Issue $n -Status 'Idée' -Repo $slug" -ForegroundColor Yellow } }
}
Write-Host 'ROADMAP.md porte les numéros : à commiter dans le projet.'
exit 0
