#Requires -Version 7.4
<#
.SYNOPSIS
    Crée un projet : le socle de /start-project (cadrage §9, étape 5), sans étape d'infra.

.DESCRIPTION
    Dans services/<Name>/ :
      1. contrôles, avant toute écriture : nom libre (repos.yaml, disque, GitHub), archi acceptée,
         outils présents, @marblestudio/ui construit dans libs ;
      2. git init, harness (Copier, dernier tag, kind app et modules déduits de l'archi) à la racine,
         template-react (dernier tag) dans frontend/, puis pnpm install ;
      3. premier commit sur main, branche develop (gitflow) ;
      4. codegraph init ;
      5. sauf -Local : dépôt GitHub privé, main et develop poussées, develop par défaut, entrée dans
         repos.yaml (archi, thème et ports), labels et Project par github-setup.ps1.

    Ports : le premier bloc libre de 10 ports à partir de 5200 (front +0, back +1, db +2, cadrage §3),
    hors des ports de repos.yaml et de ceux des projets -Local présents sur le disque. Aucun port ne se choisit à la main.

    Phase 5 : seule l'archi « React seul » existe (cadrage §3). Les autres sont refusées.
    En cas d'échec, le script dit à quelle étape il s'est arrêté et ce qui est déjà fait ;
    il ne supprime rien.

.PARAMETER Name
    Nom du projet et du dépôt : minuscules, chiffres et tirets.
.PARAMETER Theme
    Thème de @marblestudio/ui, fixé à la création (cadrage §11).
.PARAMETER Local
    S'arrête avant GitHub et repos.yaml (essais). Le projet reste lançable par launch.ps1 <Name>.

.EXAMPLE
    ./scripts/new-project.ps1 -Name carnet -Description "Carnet de recettes partagé" -Theme app
    ./scripts/new-project.ps1 -Name essai -Local
    ./scripts/new-project.ps1 -Name carnet -WhatIf
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)] [string] $Name,
    [string] $Description = '',
    [ValidateSet('tech', 'app', 'spare')] [string] $Theme = 'app',
    [ValidateSet('react', 'none')] [string] $Frontend = 'react',
    [ValidateSet('none', 'dotnet', 'python')] [string] $Backend = 'none',
    [switch] $Postgres,
    [ValidateSet('none', 'forward-auth', 'oidc')] [string] $Auth = 'none',
    [switch] $Local
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib' 'Services.psm1') -Force

# -WhatIf ne doit pas s'appliquer au chargement de powershell-yaml : il afficherait ses alias.
$whatIf = $WhatIfPreference
$WhatIfPreference = $false
Import-Module powershell-yaml -ErrorAction SilentlyContinue
$WhatIfPreference = $whatIf

$root = Get-ServicesRoot
$config = Read-ReposConfig
$owner = $config.owner
$path = Join-Path $root $Name
$harnessSource = "gh:$owner/harness"
$reactSource = "gh:$owner/template-react"

function Stop-NewProject([string] $Message) {
    Write-Host $Message -ForegroundColor Red
    exit 1
}

# --- 1. Contrôles : rien n'est écrit avant qu'ils passent -----------------------------
$refusal = Test-ProjectName -Name $Name -Config $config -Root $root
if ($refusal) { Stop-NewProject $refusal }

try { $archi = Resolve-ProjectArchi -Frontend $Frontend -Backend $Backend -Postgres $Postgres.IsPresent -Auth $Auth }
catch { Stop-NewProject $_.Exception.Message }

# Un registre des ports en erreur pourrait cacher un port pris : on le corrige avant d'en attribuer un.
$portErrors = @(Test-PortRegistry -Config $config -Root $root | Where-Object Level -eq 'FAIL')
if ($portErrors) { Stop-NewProject "Registre des ports en erreur (repos.yaml) : $(($portErrors | ForEach-Object Message) -join ' ')" }

$tools = @('git', 'copier', 'pnpm', 'codegraph') + @(if (-not $Local) { 'gh' })
$missing = @($tools | Where-Object { -not (Get-Command $_ -ErrorAction SilentlyContinue) })
if ($missing) { Stop-NewProject "Outils absents : $($missing -join ', '). Lancer scripts/setup-workstation.ps1." }

$ui = Join-Path $root 'libs' 'node' 'ui'
if (-not (Test-Path -LiteralPath (Join-Path $ui 'dist') -PathType Container)) {
    Stop-NewProject "@marblestudio/ui n'est pas construit ($ui\dist absent) : pnpm --dir libs/node install, puis pnpm --dir libs/node -r build."
}

if (-not $Local) {
    if (-not $owner) { Stop-NewProject 'owner vide dans repos.yaml.' }
    gh auth status --hostname github.com *> $null
    if ($LASTEXITCODE -ne 0) { Stop-NewProject 'La CLI GitHub n''est pas connectée : gh auth login, puis relancer.' }
    # Seule l'erreur « dépôt introuvable » veut dire « nom libre » : toute autre erreur (réseau, jeton, limite) arrête.
    $view = gh repo view "$owner/$Name" --json name 2>&1 | Out-String
    if ($LASTEXITCODE -eq 0) { Stop-NewProject "Le dépôt $owner/$Name existe déjà sur GitHub." }
    if ($view -notmatch 'Could not resolve to a Repository') {
        Stop-NewProject "Impossible de vérifier que $owner/$Name est libre sur GitHub : $($view.Trim())"
    }
    $global:LASTEXITCODE = 0
}

# --- 2 à 5. Création, étape par étape ----------------------------------------------
$steps = [ordered]@{
    Init     = 'git init (branche main)'
    Harness  = 'harness (Copier, dernier tag)'
    React    = 'template-react dans frontend/ (Copier, dernier tag)'
    Install  = 'pnpm install (frontend/)'
    Commit   = 'premier commit, puis branche develop'
    Index    = 'codegraph init'
    Repo     = "dépôt GitHub privé $owner/$Name"
    Push     = 'push de main et develop, develop par défaut'
    Entry    = 'entrée dans repos.yaml'
    Setup    = 'labels et Project (github-setup.ps1)'
}
if ($Local) { foreach ($k in 'Repo', 'Push', 'Entry', 'Setup') { $steps.Remove($k) } }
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

$modules = ConvertTo-Json -Compress -InputObject @($archi.Modules)
$block = Get-NextPortBlock -Config $config -Root $root
$ports = Get-ProjectPorts -Block $block -Archi $archi
Write-Host "Ports : $(($ports.Keys | ForEach-Object { "$_ $($ports[$_])" }) -join ', ') (bloc $block)." -ForegroundColor Cyan

try {
    Invoke-Step $steps.Init { git init --quiet --initial-branch main $path }

    Invoke-Step $steps.Harness {
        copier copy --quiet --trust --defaults `
            --data "project_name=$Name" --data "description=$Description" `
            --data kind=app --data "modules=$modules" `
            $harnessSource $path
    }

    Invoke-Step $steps.React {
        copier copy --quiet --trust --defaults `
            --data "project_name=$Name" --data "theme=$Theme" --data "port=$($ports.front)" `
            $reactSource (Join-Path $path 'frontend')
    }

    Invoke-Step $steps.Install { pnpm --dir (Join-Path $path 'frontend') install }

    Invoke-Step $steps.Commit {
        $versions = foreach ($answers in '.copier-answers.harness.yml', 'frontend/.copier-answers.react.yml') {
            (Get-Content (Join-Path $path $answers) | Select-String '^_commit:\s*(\S+)').Matches.Groups[1].Value
        }
        git -C $path add --all
        if ($LASTEXITCODE -ne 0) { return }
        git -C $path commit --quiet -m "chore: create project from harness $($versions[0]) and template-react $($versions[1])"
        if ($LASTEXITCODE -ne 0) { return }
        git -C $path switch --quiet --create develop
    }

    Invoke-Step $steps.Index {
        Push-Location $path
        try { codegraph init --yes } finally { Pop-Location }
    }

    if (-not $Local) {
        Invoke-Step $steps.Repo {
            gh repo create "$owner/$Name" --private --description $Description | Out-Null
        }

        Invoke-Step $steps.Push {
            git -C $path remote add origin "git@github.com:$owner/$Name.git"
            if ($LASTEXITCODE -ne 0) { return }
            git -C $path push --quiet --set-upstream origin main develop
            if ($LASTEXITCODE -ne 0) { return }
            gh repo edit "$owner/$Name" --default-branch develop | Out-Null
        }

        Invoke-Step $steps.Entry {
            $file = Join-Path $root 'repos.yaml'
            $text = (Get-Content $file -Raw).TrimEnd("`r", "`n")
            $entry = Format-RepoEntry -Name $Name -Theme $Theme -Archi $archi -Ports $ports
            Set-Content -LiteralPath $file -Value "$text`n`n$entry`n" -NoNewline -Encoding utf8NoBOM
        }

        Invoke-Step $steps.Setup { & (Join-Path $PSScriptRoot 'github-setup.ps1') }
    }
}
catch {
    Write-Host "`nArrêt à l'étape « $current » : $($_.Exception.Message)" -ForegroundColor Red
    if ($done.Count) { Write-Host "Déjà fait : $($done -join ' ; ')." -ForegroundColor Yellow }
    $left = @($steps.Values | Where-Object { $_ -notin $done })
    Write-Host "Reste à faire : $($left -join ' ; ')." -ForegroundColor Yellow
    Write-Host "Rien n'a été supprimé : $path est resté tel quel." -ForegroundColor Yellow
    if ($Local -or $steps.Repo -notin $done) {
        Write-Host "Pour recommencer : corriger la cause, supprimer $path, puis relancer." -ForegroundColor Yellow
    }
    else {
        Write-Host "Le dépôt $owner/$Name existe déjà sur GitHub : une relance serait refusée, finir à la main les étapes restantes." -ForegroundColor Yellow
    }
    exit 1
}

if ($WhatIfPreference) { exit 0 }

Write-Host "`nProjet $Name créé dans $path (archi « $($archi.Name) », thème $Theme)." -ForegroundColor Green
if ($Local) {
    Write-Host 'Mode -Local : ni dépôt GitHub, ni entrée dans repos.yaml (son port reste pris tant que le dossier existe).'
}
else {
    Write-Host 'repos.yaml a changé : à commiter dans services.'
}
Write-Host "Lancer : ./scripts/launch.ps1 $Name (front sur http://localhost:$($ports.front))"
exit 0
