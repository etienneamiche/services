#Requires -Version 7.4
<#
.SYNOPSIS
    Met à jour le harness et les briques d'un projet à leur dernier tag (pour l'instant « React seul » et « .NET seul »).

.DESCRIPTION
    Dans le dossier du projet :
      1. contrôles, avant toute écriture : projet connu (repos.yaml, sinon dossier -Local), archi acceptée,
         briques de repos.yaml présentes sur le disque, arbre Git propre, outils présents ;
      2. copier update du harness à la racine (modules déduits de l'archi), puis de template-react dans frontend/
         et de template-dotnet dans backend/, chacun au dernier tag. Copier ne garde pas les questions cachées
         (has_backend, api, back_port, has_frontend, postgres, db_port) : elles sont repassées par --data depuis
         archi, theme et ports de repos.yaml, ou, pour un projet -Local, depuis les briques et les ports du disque ;
      3. pnpm install dans frontend/, pour suivre le package.json mis à jour.

    Le harness passe en premier : son copier update refuse un dépôt dont un dossier a changé, alors que celui
    d'une brique ne regarde que son propre dossier.

    Rien n'est commité : les changements restent dans l'arbre de travail, les conflits marqués en ligne
    (<<<<<<< / >>>>>>>) et inscrits comme non fusionnés dans l'index. Le script liste les fichiers en conflit ;
    la relecture, les tests et la PR dans l'app restent à faire. En cas d'échec, il dit à quelle étape il s'est
    arrêté ; git restore --source=HEAD --staged --worktree . puis git clean -fd remettent le projet dans son
    état d'avant, conflits compris.

    Limite de Copier : une question cachée (when: false) l'est aussi dans les deux rendus qu'il compare pour sa
    fusion, l'ancienne et la nouvelle version, même passée par --data. Un fichier qui dépend d'une telle réponse
    pourrait garder son ancien contenu, sans signal, ou recevoir la variante des valeurs par défaut. Le script
    refuse donc tout le projet, avant toute écriture, dès qu'une brique a une réponse cachée non enregistrée dans
    son fichier de réponses (« .NET + React », base) : les briques partagent ces réponses croisées. Seules
    « React seul » et « .NET seul » se mettent à jour ainsi, jusqu'à ce que les templates enregistrent ces réponses.
    Le harness, sans réponse cachée, reste à jour par son propre copier update.

.PARAMETER Name
    Nom du projet : son entrée de repos.yaml, ou son dossier services/<Name> pour un projet -Local.

.EXAMPLE
    ./scripts/update-project.ps1 -Name demo-stack
    ./scripts/update-project.ps1 -Name demo-stack -WhatIf
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)] [string] $Name
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib' 'Services.psm1') -Force

# -WhatIf ne doit pas s'appliquer au chargement de powershell-yaml : il afficherait ses alias.
$whatIf = $WhatIfPreference
$WhatIfPreference = $false
Import-Module powershell-yaml -ErrorAction SilentlyContinue
$WhatIfPreference = $whatIf

function Stop-Update([string] $Message) {
    Write-Host $Message -ForegroundColor Red
    exit 1
}

# --- 1. Contrôles : rien n'est écrit avant qu'ils passent -----------------------------
$root = Get-ServicesRoot
$config = Read-ReposConfig
try { $state = Resolve-ProjectState -Name $Name -Config $config -Root $root }
catch { Stop-Update $_.Exception.Message }
$path = $state.Path

$tools = @('git', 'copier') + @(if ($state.Archi.Frontend -eq 'react') { 'pnpm' })
$missing = @($tools | Where-Object { -not (Get-Command $_ -ErrorAction SilentlyContinue) })
if ($missing) { Stop-Update "Outils absents : $($missing -join ', '). Lancer scripts/setup-workstation.ps1." }

$dirty = git -C $path status --porcelain
if ($LASTEXITCODE -ne 0) { Stop-Update "$path n'est pas un dépôt Git." }
if ($dirty) { Stop-Update "$path a des changements non commités : les commiter ou les mettre de côté, puis relancer." }

$plan = @(Get-UpdatePlan -State $state)
$refusal = Get-UpdateRefusal -Plan $plan
if ($refusal) { Stop-Update $refusal }
Write-Host "Projet $Name ($path), archi « $($state.Archi.Name) », réponses depuis $($state.Source)." -ForegroundColor Cyan
Write-Host "Ports : $(($state.Ports.Keys | ForEach-Object { "$_ $($state.Ports[$_])" }) -join ', ')." -ForegroundColor Cyan

# --- 2 et 3. Mises à jour, brique par brique ----------------------------------------
$titles = @{ harness = 'harness'; react = 'template-react (frontend/)'; dotnet = 'template-dotnet (backend/)' }
$done = [System.Collections.Generic.List[string]]::new()
$current = ''

function Invoke-Step([string] $Title, [scriptblock] $Action) {
    if (-not $PSCmdlet.ShouldProcess($path, $Title)) { return }
    $script:current = $Title
    Write-Host "→ $Title" -ForegroundColor Cyan
    $global:LASTEXITCODE = 0
    & $Action
    if ($LASTEXITCODE -ne 0) { throw "code de sortie $LASTEXITCODE" }
    $done.Add($Title)
}

try {
    foreach ($step in $plan) {
        $dir = if ($step.Dir) { Join-Path $path $step.Dir } else { $path }
        $data = $step.Data | ForEach-Object { '--data'; $_ }
        Invoke-Step "$($titles[$step.Brick]) depuis $($step.From), au dernier tag" {
            Push-Location $dir
            try { copier update --quiet --trust --defaults --conflict inline --answers-file $step.Answers @data }
            finally { Pop-Location }
        }
    }
    if ($state.Archi.Frontend -eq 'react') {
        Invoke-Step 'pnpm install (frontend/)' { pnpm --dir (Join-Path $path 'frontend') install }
    }
}
catch {
    Write-Host "`nArrêt à l'étape « $current » : $($_.Exception.Message)" -ForegroundColor Red
    if ($done.Count) { Write-Host "Déjà fait : $($done -join ' ; ')." -ForegroundColor Yellow }
    Write-Host "Rien n'est commité : git -C $path restore --source=HEAD --staged --worktree . puis git -C $path clean -fd remettent le projet dans son état d'avant." -ForegroundColor Yellow
    exit 1
}

if ($WhatIfPreference) { exit 0 }

# --- Bilan --------------------------------------------------------------------------
$after = Get-ProjectBricks -Path $path
$versions = foreach ($step in $plan) { "$($step.Brick) $($step.From) → $($after[$step.Brick]._commit)" }
Write-Host "`nProjet $Name mis à jour : $($versions -join ', ')." -ForegroundColor Green

# -z : un chemin par entrée, tel quel (ni guillemets ni octal), et chaque fichier d'un dossier non suivi.
$changed = @((git -C $path status --porcelain=v1 -z --untracked-files=all) -split "`0" | Where-Object { $_ } | ForEach-Object { $_.Substring(3) })
# Copier inscrit chaque conflit en ligne comme non fusionné dans l'index.
$conflicts = @((git -C $path diff --name-only -z --diff-filter=U) -split "`0" | Where-Object { $_ })
if (-not $changed) {
    Write-Host 'Aucun fichier modifié : le projet était déjà à jour.'
    exit 0
}
Write-Host "$($changed.Count) fichier(s) modifié(s), non commité(s)."
if ($conflicts) {
    Write-Host "Conflits à résoudre ($($conflicts.Count)) :" -ForegroundColor Yellow
    $conflicts | ForEach-Object { Write-Host "  $_" -ForegroundColor Yellow }
}
Write-Host 'Reste à faire : relire le diff, lancer les tests du projet, puis commiter sur une branche et ouvrir sa PR.'
exit 0
