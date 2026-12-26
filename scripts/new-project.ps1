#Requires -Version 7.4
<#
.SYNOPSIS
    Crée un projet : le socle de /start-project (cadrage §9, étape 5), sans étape d'infra. Avec -Add, ajoute une
    brique à un projet existant.

.DESCRIPTION
    Dans services/<Name>/ :
      1. contrôles, avant toute écriture : nom libre (repos.yaml, disque, GitHub), archi acceptée,
         outils présents ;
      2. git init, harness (Copier, dernier tag, kind app et modules déduits de l'archi) à la racine,
         puis chaque brique de l'archi (dernier tag) : template-react dans frontend/ et pnpm install,
         template-dotnet dans backend/ (avec -Postgres : base locale, migrations et code EF généré).
         Avec un front et un back, chacun reçoit les réponses croisées : le front son client de
         l'API (api: openapi) et le port du back, le back has_frontend ;
      3. brouillons de services/drafts/<Name>/, s'il y en a : SPEC.md et INFRA.md copiés dans docs/, ARCHITECTURE.md et
         ROADMAP.md à la racine (les originaux partent une fois le dépôt poussé) ; puis premier commit sur main, branche develop (gitflow) ;
      4. codegraph init ;
      5. sauf -Local : dépôt GitHub privé, main et develop poussées, develop par défaut, entrée dans
         repos.yaml (archi, thème s'il y a un front, et ports), labels et Project par github-setup.ps1 ; avec une
         roadmap, ses milestones et ses issues par publish-roadmap.ps1, dont les numéros sont poussés sur develop.

    Ports : le premier bloc libre de 10 ports à partir de 5200 (front +0, back +1, db +2, cadrage §3),
    hors des ports de repos.yaml et de ceux des projets -Local présents sur le disque. Aucun port ne se choisit à la main.

    Archis disponibles : « React seul », « .NET seul », « .NET + BDD », « .NET + React » et
    « .NET + React + BDD » (cadrage §3). Celles qui ont un back acceptent -Auth. Les autres sont refusées.
    En cas d'échec, le script dit à quelle étape il s'est arrêté et ce qui est déjà fait ;
    il ne supprime rien.

    Avec -Add react|dotnet, dans le projet existant <Name> (entrée de repos.yaml, sinon dossier -Local) :
      1. contrôles, avant toute écriture : brique absente, archi visée acceptée, arbre Git propre, harness et
         briques présentes à leur dernier tag (sinon update-project.ps1 d'abord), réponses de liaison enregistrées,
         port libre, outils présents. Ajouter la seule base à un back existant est refusé : Program.cs et
         appsettings*.json, que l'app modifie, ne sont jamais réécrits par une mise à jour de template-dotnet ;
      2. copier update du harness (nouveaux modules), puis de la brique présente (nouvelles réponses de liaison,
         même version), puis copier copy de la nouvelle brique au dernier tag, à son port dans le bloc du projet ;
      3. avec un front : pnpm install, et, avec un back aussi, régénération du client de l'API depuis
         backend/openapi.json ;
      4. entrée de repos.yaml mise à jour (archi, thème avec un front, ports), pour un projet qui y est.
    Rien n'est commité, ni dans le projet ni dans services : le script liste les fichiers changés et les conflits.
    Comme update-project.ps1, il refuse un fichier du harness modifié à la main ou absent, s'arrête sur un conflit
    ouvert avant un copier update, et régénère le manifeste du harness s'il n'est en conflit avec aucun autre fichier du harness.

.PARAMETER Name
    Nom du projet et du dépôt : minuscules, chiffres et tirets.
.PARAMETER Theme
    Thème de @marblestudio/ui, fixé à la création (cadrage §11). Sans effet pour une app sans front.
.PARAMETER Frontend
    react (par défaut) ou none.
.PARAMETER Backend
    none (par défaut) ou dotnet ; python est en réserve.
.PARAMETER Postgres
    Ajoute la base Postgres au back .NET (archis « .NET + BDD » et « .NET + React + BDD ») : Docker est alors requis.
.PARAMETER Auth
    none (par défaut), forward-auth (Traefik exige la session Authelia) ou oidc (l'app connecte elle-même l'utilisateur).
    Avec un back seulement, et se choisit à la création. En local, l'API connecte un utilisateur fictif, sans Authelia.
.PARAMETER Google
    Bouton « Se connecter avec Google » de la page de connexion : avec un front et -Auth oidc. Sans effet avec Authelia, qui ne propose pas cette connexion.
.PARAMETER Local
    S'arrête avant GitHub et repos.yaml (essais). Le projet reste lançable par launch.ps1 <Name>.
.PARAMETER Add
    Ajoute une brique, react ou dotnet, au projet existant <Name> (avec dotnet, -Postgres ajoute aussi sa base).
    Seuls -Theme et -Google (avec react), et -Postgres (avec dotnet) l'accompagnent. Un front ajouté reprend l'auth du back.

.EXAMPLE
    ./scripts/new-project.ps1 -Name carnet -Description "Carnet de recettes partagé" -Theme app
    ./scripts/new-project.ps1 -Name essai -Local
    ./scripts/new-project.ps1 -Name factures-api -Frontend none -Backend dotnet -Description "API des factures"
    ./scripts/new-project.ps1 -Name stock -Frontend none -Backend dotnet -Postgres -Description "Stock de l'atelier"
    ./scripts/new-project.ps1 -Name atelier -Backend dotnet -Postgres -Description "Suivi de l'atelier"
    ./scripts/new-project.ps1 -Name factures -Backend dotnet -Postgres -Auth oidc -Google -Description "Factures"
    ./scripts/new-project.ps1 -Name carnet -WhatIf
    ./scripts/new-project.ps1 -Name carnet -Add dotnet -Postgres
    ./scripts/new-project.ps1 -Name factures-api -Add react -Theme tech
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
    [switch] $Google,
    [switch] $Local,
    [ValidateSet('react', 'dotnet')] [string] $Add
)

$ErrorActionPreference = 'Stop'
# ValidateSet ignore la casse, les templates et repos.yaml non.
$Auth = $Auth.ToLowerInvariant()
Import-Module (Join-Path $PSScriptRoot 'lib' 'Services.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'lib' 'Roadmap.psm1') -Force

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
$dotnetSource = "gh:$owner/template-dotnet"

function Stop-NewProject([string] $Message) {
    Write-Host $Message -ForegroundColor Red
    exit 1
}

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

# --- -Add : une brique de plus dans un projet existant -------------------------------
if ($Add) {
    $extra = @('Description', 'Frontend', 'Backend', 'Auth', 'Local') | Where-Object { $PSBoundParameters.ContainsKey($_) }
    if ($extra) { Stop-NewProject "-Add ne prend que -Name, -Theme et -Google (avec react), et -Postgres (avec dotnet) : retirer -$($extra -join ', -')." }
    if ($Add -eq 'dotnet' -and $PSBoundParameters.ContainsKey('Theme')) { Stop-NewProject '-Theme va avec -Add react : le thème est celui du front.' }

    try {
        $state = Resolve-ProjectState -Name $Name -Config $config -Root $root
        $target = Resolve-AddTarget -State $state -Add $Add -Postgres:$Postgres -Google:$Google
    }
    catch { Stop-NewProject $_.Exception.Message }
    $path = $state.Path
    $addTheme = if ($Add -eq 'react') { $Theme } else { $state.Theme }
    $archi = $target.Archi

    $tools = @('git', 'copier') + @(if ($archi.Frontend -eq 'react') { 'pnpm' }) +
        @(if ($Add -eq 'dotnet') { 'dotnet' }) + @(if ($Postgres) { 'docker' })
    $missing = @($tools | Where-Object { -not (Get-Command $_ -ErrorAction SilentlyContinue) })
    if ($missing) { Stop-NewProject "Outils absents : $($missing -join ', '). Lancer scripts/setup-workstation.ps1." }

    $dirty = git -C $path status --porcelain
    if ($LASTEXITCODE -ne 0) { Stop-NewProject "$path n'est pas un dépôt Git." }
    if ($dirty) { Stop-NewProject "$path a des changements non commités : les commiter ou les mettre de côté, puis relancer." }

    $refusal = Get-UpdateRefusal -Plan @(Get-UpdatePlan -State $state)
    if ($refusal) { Stop-NewProject $refusal }
    $drift = Get-HarnessDrift -Path $path
    if ($drift) { Stop-NewProject "Fichiers du harness modifiés à la main ou absents : $($drift -join ', '). Les remettre à leur version (le doctor du projet les signale aussi), commiter, puis relancer." }

    # Les briques présentes doivent être au dernier tag : leur copier update ne fait alors que changer leurs réponses,
    # sans mêler une mise à jour du template à l'ajout. La nouvelle brique arrive à son dernier tag.
    $sources = @{ harness = $harnessSource; react = $reactSource; dotnet = $dotnetSource }
    $behind = foreach ($brick in $state.Bricks.Keys) {
        try { $latest = Get-LatestTag -Source $sources[$brick] }
        catch { Stop-NewProject $_.Exception.Message }
        $from = $state.Bricks[$brick]._commit
        if ($latest -and $from -ne $latest) { "$brick $from → $latest" }
    }
    if ($behind) { Stop-NewProject "Briques en retard : $($behind -join ', '). Lancer d'abord ./scripts/update-project.ps1 -Name $Name, commiter, puis relancer -Add." }

    $portErrors = @(Test-PortRegistry -Config $config -Root $root | Where-Object Level -eq 'FAIL')
    if ($portErrors) { Stop-NewProject "Registre des ports en erreur : $($portErrors.Message -join ' ')" }
    $others = @(Get-PortUsage -Config $config -Root $root | Where-Object { $_.Repo -ne $Name -and $_.Repo -ne (Split-Path $path -Leaf) })
    foreach ($brick in $target.Ports.Keys) {
        if ($state.Ports.Contains($brick)) { continue }
        $taken = $others | Where-Object Port -eq $target.Ports[$brick] | Select-Object -First 1
        if ($taken) { Stop-NewProject "Le port $($target.Ports[$brick]) ($brick) est déjà pris par $($taken.Repo) ($($taken.Brick))." }
    }

    # Le nouveau texte de repos.yaml se calcule ici, pour qu'une entrée illisible arrête avant toute écriture.
    $reposFile = Join-Path $root 'repos.yaml'
    if ($state.Source -eq 'repos.yaml') {
        try { $reposText = Update-RepoEntryText -Text (Get-Content $reposFile -Raw) -Name $Name -Theme $addTheme -Archi $archi -Ports $target.Ports }
        catch { Stop-NewProject $_.Exception.Message }
    }

    $plan = @(Get-AddPlan -State $state -Target $target -Add $Add -Theme $addTheme)
    Write-Host "Projet $($state.Name) ($path) : « $($state.Archi.Name) » → « $($archi.Name) »." -ForegroundColor Cyan
    Write-Host "Ports : $(($target.Ports.Keys | ForEach-Object { "$_ $($target.Ports[$_])" }) -join ', ')." -ForegroundColor Cyan

    $titles = @{ harness = 'harness'; react = 'template-react (frontend/)'; dotnet = 'template-dotnet (backend/)' }
    $copySources = @{ react = $reactSource; dotnet = $dotnetSource }
    $addSteps = @(
        foreach ($step in $plan) {
            $title = if ($step.Action -eq 'copy') { "$($titles[$step.Brick]), ajouté au dernier tag" } else { "$($titles[$step.Brick]), réponses de l'archi « $($archi.Name) »" }
            [pscustomobject]@{ Title = $title; Kind = $step.Action; Step = $step }
        }
        if ($archi.Frontend -eq 'react') {
            [pscustomobject]@{ Title = 'pnpm install (frontend/)'; Kind = 'install' }
            if ($archi.Backend -eq 'dotnet') { [pscustomobject]@{ Title = 'client de l''API régénéré depuis backend/openapi.json'; Kind = 'client' } }
        }
        if ($state.Source -eq 'repos.yaml') { [pscustomobject]@{ Title = 'entrée dans repos.yaml'; Kind = 'entry' } }
    )
    try {
        foreach ($addStep in $addSteps) {
            $step = $addStep.Step
            Invoke-Step $addStep.Title {
                $dir = if ($step -and $step.Dir) { Join-Path $path $step.Dir } else { $path }
                $data = $step.Data | ForEach-Object { '--data'; $_ }
                switch ($addStep.Kind) {
                    'copy' { copier copy --quiet --trust --defaults @data $copySources[$step.Brick] $dir }
                    'update' { Invoke-CopierUpdate -Path $path -Dir $dir -Answers $step.Answers -Data $step.Data -Harness:($step.Brick -eq 'harness') }
                    'install' { pnpm --dir (Join-Path $path 'frontend') install }
                    'client' { pnpm --dir (Join-Path $path 'frontend') run api:generate }
                    'entry' { Set-Content -LiteralPath $reposFile -Value $reposText -NoNewline -Encoding utf8NoBOM }
                }
            }
        }
    }
    catch {
        Write-Host "`nArrêt à l'étape « $current » : $($_.Exception.Message)" -ForegroundColor Red
        if ($done.Count) { Write-Host "Déjà fait : $($done -join ' ; ')." -ForegroundColor Yellow }
        $left = @($addSteps.Title | Where-Object { $_ -notin $done })
        Write-Host "Reste à faire : $($left -join ' ; ')." -ForegroundColor Yellow
        $conflicts = (Get-ProjectChanges -Path $path).Conflicts
        if ($conflicts) {
            Write-Host "Conflits déjà inscrits ($($conflicts.Count)) : $($conflicts -join ', ')." -ForegroundColor Yellow
        }
        Write-Host "Rien n'est commité. Pour finir à la main : résoudre les conflits, puis faire les étapes restantes. Pour revenir en arrière : git -C $path restore --source=HEAD --staged --worktree . puis git -C $path clean -fd, conflits et nouvelle brique compris." -ForegroundColor Yellow
        exit 1
    }

    if ($WhatIfPreference) { exit 0 }

    $changes = Get-ProjectChanges -Path $path
    Write-Host "`nBrique $Add ajoutée à $($state.Name) : archi « $($archi.Name) »." -ForegroundColor Green
    Write-Host "$($changes.Changed.Count) fichier(s) modifié(s) ou ajouté(s), non commité(s)."
    if ($changes.Conflicts) {
        Write-Host "Conflits à résoudre ($($changes.Conflicts.Count)) :" -ForegroundColor Yellow
        $changes.Conflicts | ForEach-Object { Write-Host "  $_" -ForegroundColor Yellow }
    }
    if ($state.Source -eq 'repos.yaml') { Write-Host 'repos.yaml a changé : à commiter dans services.' }
    Write-Host 'Reste à faire : relire le diff, lancer les tests du projet, puis commiter sur une branche et ouvrir sa PR.'
    $urls = @(
        if ($target.Ports.Contains('front')) { "front sur http://localhost:$($target.Ports.front)" }
        if ($target.Ports.Contains('back')) { "API sur http://localhost:$($target.Ports.back), Scalar sur /scalar/" }
    ) -join ', '
    Write-Host "Lancer : ./scripts/launch.ps1 $Name ($urls)"
    exit 0
}

# --- 1. Contrôles : rien n'est écrit avant qu'ils passent -----------------------------
$refusal = Test-ProjectName -Name $Name -Config $config -Root $root -Postgres:$Postgres -Auth:($Auth -ne 'none')
if ($refusal) { Stop-NewProject $refusal }

try { $archi = Resolve-ProjectArchi -Frontend $Frontend -Backend $Backend -Postgres $Postgres.IsPresent -Auth $Auth -Google $Google.IsPresent }
catch { Stop-NewProject $_.Exception.Message }

# Un registre des ports en erreur pourrait cacher un port pris : on le corrige avant d'en attribuer un.
$portErrors = @(Test-PortRegistry -Config $config -Root $root | Where-Object Level -eq 'FAIL')
if ($portErrors) { Stop-NewProject "Registre des ports en erreur : $($portErrors.Message -join ' ')" }

$tools = @('git', 'copier', 'codegraph') + @(if ($archi.Frontend -eq 'react') { 'pnpm' }) +
    @(if ($archi.Backend -eq 'dotnet') { 'dotnet' }) + @(if ($archi.Postgres) { 'docker' }) + @(if (-not $Local) { 'gh' })
$missing = @($tools | Where-Object { -not (Get-Command $_ -ErrorAction SilentlyContinue) })
if ($missing) { Stop-NewProject "Outils absents : $($missing -join ', '). Lancer scripts/setup-workstation.ps1." }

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

# Une roadmap illisible se découvre ici, et non une fois le dépôt créé.
$drafts = Join-Path $root 'drafts' $Name
$draftRoadmap = Join-Path $drafts 'ROADMAP.md'
$draft = $null
$hasRoadmap = Test-Path -LiteralPath $draftRoadmap -PathType Leaf
if ($hasRoadmap) {
    $features = try { @(ConvertFrom-Roadmap -Lines @(Get-Content -LiteralPath $draftRoadmap)) } catch { Stop-NewProject "$draftRoadmap : $($_.Exception.Message)." }
    if (-not $features) { Stop-NewProject "$draftRoadmap n'a aucune feature : une version « ## v0.1 — Nom », puis des lignes « 1. **Titre** »." }
}

# --- 2 à 5. Création, étape par étape ----------------------------------------------
$steps = [ordered]@{
    Init     = 'git init (branche main)'
    Harness  = 'harness (Copier, dernier tag)'
    React    = 'template-react dans frontend/ (Copier, dernier tag)'
    Install  = 'pnpm install (frontend/)'
    Dotnet   = "template-dotnet dans backend/ (Copier, dernier tag$(if ($Postgres) { ', avec Postgres' }))"
    Drafts   = "brouillons de drafts/$Name"
    Commit   = 'premier commit, puis branche develop'
    Index    = 'codegraph init'
    Repo     = "dépôt GitHub privé $owner/$Name"
    Push     = 'push de main et develop, develop par défaut'
    Entry    = 'entrée dans repos.yaml'
    Setup    = 'labels et Project (github-setup.ps1)'
    Roadmap  = 'issues de la roadmap (publish-roadmap.ps1), numéros poussés sur develop'
}
if ($Local) { foreach ($k in 'Repo', 'Push', 'Entry', 'Setup') { $steps.Remove($k) } }
if (-not (Test-Path -LiteralPath $drafts -PathType Container)) { $steps.Remove('Drafts') }
if ($Local -or -not $hasRoadmap) { $steps.Remove('Roadmap') }
if ($archi.Frontend -ne 'react') { foreach ($k in 'React', 'Install') { $steps.Remove($k) } }
if ($archi.Backend -ne 'dotnet') { $steps.Remove('Dotnet') }
$modules = ConvertTo-Json -Compress -InputObject @($archi.Modules)
$block = Get-NextPortBlock -Config $config -Root $root
$ports = Get-ProjectPorts -Block $block -Archi $archi
$brickData = Get-BrickData -Name $Name -Theme $Theme -Archi $archi -Ports $ports
Write-Host "Ports : $(($ports.Keys | ForEach-Object { "$_ $($ports[$_])" }) -join ', ') (bloc $block)." -ForegroundColor Cyan

try {
    Invoke-Step $steps.Init { git init --quiet --initial-branch main $path }

    Invoke-Step $steps.Harness {
        copier copy --quiet --trust --defaults `
            --data "project_name=$Name" --data "description=$Description" `
            --data kind=app --data "modules=$modules" `
            $harnessSource $path
    }

    if ($steps.Contains('React')) {
        $reactData = $brickData.react | ForEach-Object { '--data'; $_ }
        Invoke-Step $steps.React {
            copier copy --quiet --trust --defaults @reactData $reactSource (Join-Path $path 'frontend')
        }

        Invoke-Step $steps.Install { pnpm --dir (Join-Path $path 'frontend') install }
    }

    if ($steps.Contains('Dotnet')) {
        $dotnetData = $brickData.dotnet | ForEach-Object { '--data'; $_ }
        Invoke-Step $steps.Dotnet {
            copier copy --quiet --trust --defaults @dotnetData $dotnetSource (Join-Path $path 'backend')
        }
    }

    if ($steps.Contains('Drafts')) {
        Invoke-Step $steps.Drafts {
            $script:draft = Copy-ProjectDraft -Drafts $drafts -Project $path
            if ($draft.Other) { Write-Host "Non repris de drafts/$Name : $($draft.Other -join ', ')." -ForegroundColor Yellow }
        }
    }

    Invoke-Step $steps.Commit {
        # Le message cite la version de chaque brique : harness v0.6.4, template-dotnet v0.1.0…
        $sources = [ordered]@{
            'harness'         = '.copier-answers.harness.yml'
            'template-react'  = 'frontend/.copier-answers.react.yml'
            'template-dotnet' = 'backend/.copier-answers.dotnet.yml'
        }
        $versions = foreach ($brick in $sources.Keys) {
            $answers = Join-Path $path $sources[$brick]
            if (Test-Path -LiteralPath $answers) {
                "$brick $((Get-Content $answers | Select-String '^_commit:\s*(\S+)').Matches.Groups[1].Value)"
            }
        }
        git -C $path add --all
        if ($LASTEXITCODE -ne 0) { return }
        git -C $path commit --quiet -m "chore: create project from $($versions -join ' and ')"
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

        # Seulement une fois poussés : Git ignore les brouillons, et ils n'ont pas d'autre copie sûre avant. Un fichier
        # retenu par un éditeur n'arrête pas la création : tout le reste est à faire.
        if ($steps.Push -in $done -and $draft) {
            try {
                foreach ($file in $draft.Copied) { Remove-Item -LiteralPath (Join-Path $drafts $file) -ErrorAction Stop }
                if (-not (Get-ChildItem -LiteralPath $drafts -Force)) { Remove-Item -LiteralPath $drafts -ErrorAction Stop }
            }
            catch { Write-Host "Brouillons à retirer à la main de $drafts (ils sont dans le dépôt) : $($_.Exception.Message)" -ForegroundColor Yellow }
        }

        Invoke-Step $steps.Entry {
            $file = Join-Path $root 'repos.yaml'
            $text = (Get-Content $file -Raw).TrimEnd("`r", "`n")
            $entry = Format-RepoEntry -Name $Name -Theme $Theme -Archi $archi -Ports $ports
            Set-Content -LiteralPath $file -Value "$text`n`n$entry`n" -NoNewline -Encoding utf8NoBOM
        }

        Invoke-Step $steps.Setup { & (Join-Path $PSScriptRoot 'github-setup.ps1') }

        if ($steps.Contains('Roadmap')) {
            Invoke-Step $steps.Roadmap {
                & (Join-Path $PSScriptRoot 'publish-roadmap.ps1') -Name $Name
                if ($LASTEXITCODE -ne 0) { return }
                git -C $path commit --quiet -m "docs(roadmap): add the issue number of each feature" -- ROADMAP.md
                if ($LASTEXITCODE -ne 0) { return }
                git -C $path push --quiet origin develop
            }
        }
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
        if ($steps.Contains('Roadmap')) { Write-Host "Les issues se reprennent par ./scripts/publish-roadmap.ps1 -Name $Name, une fois l'entrée de repos.yaml écrite ; puis commiter ROADMAP.md." -ForegroundColor Yellow }
    }
    exit 1
}

if ($WhatIfPreference) { exit 0 }

$themeNote = if ($archi.Frontend -ne 'none') { ", thème $Theme" } else { '' }
Write-Host "`nProjet $Name créé dans $path (archi « $($archi.Name) »$themeNote)." -ForegroundColor Green
if ($Local) {
    Write-Host 'Mode -Local : ni dépôt GitHub, ni entrée dans repos.yaml (son port reste pris tant que le dossier existe).'
}
else {
    Write-Host 'repos.yaml a changé : à commiter dans services.'
}
$urls = @(
    if ($ports.Contains('front')) { "front sur http://localhost:$($ports.front)" }
    if ($ports.Contains('back')) { "API sur http://localhost:$($ports.back), Scalar sur /scalar/" }
) -join ', '
Write-Host "Lancer : ./scripts/launch.ps1 $Name ($urls)$(if ($ports.Contains('front') -and $ports.Contains('back')) { ' ; le front relaie /api vers le back' })"
if ($archi.Auth -ne 'none') {
    Write-Host "Auth : en local, l'API connecte un utilisateur fictif (backend/src/*.Api/appsettings.Local.json), sans Authelia."
}
if ($ports.Contains('db')) {
    Write-Host "Base : Postgres local sur 127.0.0.1:$($ports.db), lancé et migré par le lanceur (Docker doit tourner) ; scripts/db.ps1 du projet pour la migrer, régénérer le code EF ou la remettre à zéro."
}
exit 0
