#Requires -Version 7.4
<#
.SYNOPSIS
    Met à jour le harness et les briques d'un projet à leur dernier tag.

.DESCRIPTION
    Dans le dossier du projet :
      1. contrôles, avant toute écriture : projet connu (repos.yaml, sinon dossier -Local), archi acceptée,
         briques de repos.yaml présentes sur le disque, même auth
         dans repos.yaml et dans chaque brique, arbre Git propre, outils présents ;
      2. copier update du harness à la racine (modules déduits de l'archi), puis de template-react dans frontend/
         et de template-dotnet dans backend/, chacun au dernier tag. Les réponses de liaison (has_backend, api,
         back_port, has_frontend, postgres, db_port, auth, google) sont repassées par --data depuis archi, theme et ports de
         repos.yaml, ou, pour un projet -Local, depuis les briques et les ports du disque ;
      3. pnpm install dans frontend/, pour suivre le package.json mis à jour.

    Le harness passe en premier : son copier update refuse un dépôt dont un dossier a changé, alors que celui
    d'une brique ne regarde que son propre dossier.

    Rien n'est commité : les changements restent dans l'arbre de travail, les conflits marqués en ligne
    (<<<<<<< / >>>>>>>) et inscrits comme non fusionnés dans l'index. Le script liste les fichiers en conflit ;
    la relecture, les tests et la PR dans l'app restent à faire. Un conflit ouvert l'arrête avant le copier update
    suivant, sauf celui du manifeste du harness (.harness/manifest.json) quand aucun autre fichier du harness
    n'est en conflit : sans objet, il le résout en le régénérant. C'est pourquoi un fichier du harness modifié à la main ou absent est refusé
    avant toute écriture : il serait signé par cette régénération.
    En cas d'échec, il dit à quelle étape il s'est arrêté et ce qui reste ; git restore --source=HEAD --staged
    --worktree . puis git clean -fd remettent le projet dans son état d'avant, conflits compris.

    Limite de Copier : l'ancien rendu de sa fusion ne lit que le fichier de réponses. Une brique créée avant
    template-react ou template-dotnet v0.4.0 n'y a pas ses réponses de liaison (elles étaient cachées) : sa fusion
    partirait de leurs valeurs par défaut, même passées par --data, et mettrait en conflit ou perdrait sans signal
    les fichiers qui en dépendent. Le script refuse donc tout le projet, avant toute écriture, dès qu'une brique a
    une réponse de liaison non enregistrée : les briques partagent ces réponses. Le README de chaque template dit
    comment les insérer à la main avant la première mise à jour.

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
if ($plan.Brick -contains 'harness') {
    $drift = Get-HarnessDrift -Path $path
    if ($drift) { Stop-Update "Fichiers du harness modifiés à la main ou absents : $($drift -join ', '). Les remettre à leur version (le doctor du projet les signale aussi), commiter, puis relancer." }
}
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

$steps = @(
    foreach ($step in $plan) {
        [pscustomobject]@{ Title = "$($titles[$step.Brick]) depuis $($step.From), au dernier tag"; Step = $step }
    }
    if ($state.Archi.Frontend -eq 'react') { [pscustomobject]@{ Title = 'pnpm install (frontend/)'; Step = $null } }
)
try {
    foreach ($item in $steps) {
        $step = $item.Step
        Invoke-Step $item.Title {
            if ($step) {
                $dir = if ($step.Dir) { Join-Path $path $step.Dir } else { $path }
                Invoke-CopierUpdate -Path $path -Dir $dir -Answers $step.Answers -Data $step.Data -Harness:($step.Brick -eq 'harness')
            }
            else { pnpm --dir (Join-Path $path 'frontend') install }
        }
    }
}
catch {
    Write-Host "`nArrêt à l'étape « $current » : $($_.Exception.Message)" -ForegroundColor Red
    if ($done.Count) { Write-Host "Déjà fait : $($done -join ' ; ')." -ForegroundColor Yellow }
    $left = @($steps.Title | Where-Object { $_ -notin $done })
    Write-Host "Reste à faire : $($left -join ' ; ')." -ForegroundColor Yellow
    $conflicts = (Get-ProjectChanges -Path $path).Conflicts
    if ($conflicts) { Write-Host "Conflits déjà inscrits ($($conflicts.Count)) : $($conflicts -join ', ')." -ForegroundColor Yellow }
    Write-Host "Rien n'est commité. Pour finir : résoudre les conflits, commiter, puis relancer ce script pour les briques restantes. Pour revenir en arrière : git -C $path restore --source=HEAD --staged --worktree . puis git -C $path clean -fd, conflits compris." -ForegroundColor Yellow
    exit 1
}

if ($WhatIfPreference) { exit 0 }

# --- Bilan --------------------------------------------------------------------------
$after = Get-ProjectBricks -Path $path
$versions = foreach ($step in $plan) { "$($step.Brick) $($step.From) → $($after[$step.Brick]._commit)" }
Write-Host "`nProjet $Name mis à jour : $($versions -join ', ')." -ForegroundColor Green

$changes = Get-ProjectChanges -Path $path
$changed = $changes.Changed
$conflicts = $changes.Conflicts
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
