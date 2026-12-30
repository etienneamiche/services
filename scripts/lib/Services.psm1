#Requires -Version 7.4
# Fonctions partagées par les scripts racine de `services`.

Set-StrictMode -Version Latest

# Sortie en UTF-8 quel que soit le terminal appelant (accents de nos messages et de winget).
[Console]::OutputEncoding = [Text.Encoding]::UTF8

function Get-ServicesRoot {
    # scripts/lib/ → racine du dépôt services
    (Resolve-Path (Join-Path $PSScriptRoot '..' '..')).Path
}

function Read-ReposConfig {
    param([string] $Root = (Get-ServicesRoot))

    if (-not (Get-Module -ListAvailable -Name powershell-yaml)) {
        throw "Module 'powershell-yaml' absent. Lancer scripts/setup-workstation.ps1."
    }
    Import-Module powershell-yaml -ErrorAction Stop

    $file = Join-Path $Root 'repos.yaml'
    $config = Get-Content $file -Raw | ConvertFrom-Yaml
    foreach ($repo in $config.repos) {
        if (-not $repo.ContainsKey('path')) { $repo.path = $repo.name }
        $repo.fullPath = [IO.Path]::GetFullPath((Join-Path $Root $repo.path))
    }
    $config
}

function Update-SessionPath {
    # Recharge le PATH après une installation, sans rouvrir le terminal.
    $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $user = [Environment]::GetEnvironmentVariable('Path', 'User')
    $env:Path = "$machine;$user"
}

function Get-ToolVersion {
    # Renvoie la première version x.y[.z] trouvée dans la sortie de la commande, ou $null.
    param(
        [Parameter(Mandatory)] [string] $Command,
        [string[]] $VersionArgs = @('--version')
    )
    if (-not (Get-Command $Command -ErrorAction SilentlyContinue)) { return $null }
    $output = try { & $Command @VersionArgs 2>&1 | Out-String } catch { '' }
    if ($output -match '(\d+\.\d+(\.\d+)?)') { return [version] $Matches[1] }
    [version] '0.0'
}

function Get-UpgradeHint {
    # Conseil affiché quand un outil reste sous sa version minimale. $WingetExit est le code de sortie
    # du dernier winget lancé pour l'outil, $null si winget n'a pas été lancé.
    param([Nullable[int]] $WingetExit, [string] $CommandPath)
    # 0x8A15002B (APPINSTALLER_CLI_ERROR_UPDATE_NOT_APPLICABLE) : winget a déjà la dernière version.
    $upToDate = -1978335189
    if ($null -eq $WingetExit) { return 'relancer avec -Upgrade' }
    if ($WingetExit -ne 0 -and $WingetExit -ne $upToDate) {
        return "winget a échoué (code $WingetExit) : voir sa sortie ci-dessus, puis relancer avec -Upgrade"
    }
    "winget a la dernière version, mais la commande trouvée ($CommandPath) passe avant la sienne : la désinstaller, puis relancer avec -Upgrade"
}

# --- Projets : new-project.ps1 et launch.ps1 ------------------------------------------

# Archis acceptées par new-project.ps1 (cadrage §3). Celles qui ont un back existent aussi avec auth (Resolve-ProjectArchi).
# Les autres lignes du tableau arrivent plus tard (voir la roadmap).
$script:AcceptedArchis = @(
    [ordered]@{ Name = 'React seul'; Frontend = 'react'; Backend = 'none'; Postgres = $false; Modules = @('react') }
    [ordered]@{ Name = '.NET seul'; Frontend = 'none'; Backend = 'dotnet'; Postgres = $false; Modules = @('dotnet') }
    [ordered]@{ Name = '.NET + BDD'; Frontend = 'none'; Backend = 'dotnet'; Postgres = $true; Modules = @('dotnet') }
    [ordered]@{ Name = '.NET + React'; Frontend = 'react'; Backend = 'dotnet'; Postgres = $false; Modules = @('react', 'dotnet') }
    [ordered]@{ Name = '.NET + React + BDD'; Frontend = 'react'; Backend = 'dotnet'; Postgres = $true; Modules = @('react', 'dotnet') }
)

function Get-AcceptedArchi {
    # Noms des archis acceptées, pour le catalogue (build-catalog.ps1).
    $script:AcceptedArchis.Name
}

# Types de dépôt qui reçoivent scripts/launch.ps1 du harness (même condition que son dossier dans le template).
$script:LaunchKinds = @('app', 'game', 'sandbox', 'libs')

# Dossiers de la racine qu'un projet ne peut pas prendre.
$script:ReservedNames = @('drafts', 'scripts', 'docs', 'site')

function Test-ProjectName {
    # Renvoie la raison du refus d'un nom de projet, ou $null s'il est libre (repos.yaml et disque).
    # -Postgres : 58 caractères au plus, comme le valide template-dotnet (la base dérive son nom de celui de l'app).
    # -Auth : ni tiret final ni tirets doublés, comme le valide aussi template-dotnet (le nom préfixe les groupes Authelia).
    param(
        [Parameter(Mandatory)] [AllowEmptyString()] [string] $Name,
        [Parameter(Mandatory)] $Config,
        [string] $Root = (Get-ServicesRoot),
        [switch] $Postgres,
        [switch] $Auth
    )
    if ($Name -cnotmatch '^[a-z][a-z0-9-]*$') { return "« $Name » : minuscules, chiffres et tirets, en commençant par une lettre." }
    if ($Postgres -and $Name.Length -gt 58) { return "Avec une base, le nom du projet fait 58 caractères au plus ($($Name.Length) ici)." }
    if ($Auth -and $Name -match '-(-|$)') { return 'Avec auth, le nom du projet n''a ni tiret final ni tirets doublés : il préfixe ses groupes Authelia.' }
    if ($Name -in $script:ReservedNames) { return "« $Name » est un dossier réservé de la racine services." }
    if (@($Config.repos | Where-Object { $_.name -eq $Name })) { return "« $Name » est déjà dans repos.yaml." }
    $path = Join-Path $Root $Name
    if (Test-Path -LiteralPath $path) { return "$path existe déjà." }
    $null
}

function Resolve-ProjectArchi {
    # Renvoie l'archi acceptée (avec ses modules du harness), ou lève une erreur si elle n'existe pas encore.
    # Auth : pour toute archi qui a un back, car l'utilisateur vient de l'API. Google : avec un front et oidc, la page de
    # connexion étant celle du front.
    param(
        [string] $Frontend = 'react',
        [string] $Backend = 'none',
        [bool] $Postgres = $false,
        [string] $Auth = 'none',
        [bool] $Google = $false
    )
    if ($Auth -cnotin 'none', 'forward-auth', 'oidc') { throw "Auth inconnue « $Auth » (paramètre -Auth, ou bloc archi de repos.yaml) : none, forward-auth ou oidc, en minuscules." }
    if ($Frontend -eq 'none' -and $Backend -eq 'none') { throw 'Un projet a au moins un front ou un back : -Frontend react ou -Backend dotnet.' }
    $match = $script:AcceptedArchis | Where-Object {
        $_.Frontend -eq $Frontend -and $_.Backend -eq $Backend -and $_.Postgres -eq $Postgres
    } | Select-Object -First 1
    if (-not $match) {
        $names = ($script:AcceptedArchis | ForEach-Object { "« $($_.Name) »" }) -join ', '
        throw "Archi non disponible (frontend: $Frontend, backend: $Backend, postgres: $($Postgres.ToString().ToLower())) : seules $names existent pour l'instant, les autres arrivent plus tard (voir la roadmap)."
    }
    if ($Auth -ne 'none' -and $Backend -eq 'none') { throw "Pas d'auth sans back (auth: $Auth) : l'utilisateur et ses permissions viennent de l'API." }
    if ($Google -and ($Auth -ne 'oidc' -or $Frontend -eq 'none')) { throw "google va avec un front et auth: oidc (frontend: $Frontend, auth: $Auth)." }
    $name = $match.Name
    if ($Auth -ne 'none') { $name += " + auth ($Auth$(if ($Google) { ', google' }))" }
    [ordered]@{ Name = $name; Frontend = $match.Frontend; Backend = $match.Backend; Postgres = $Postgres; Auth = $Auth; Google = $Google; Modules = $match.Modules }
}

function Get-BrickData {
    # Réponses Copier de chaque brique de l'archi (`--data clé=valeur`), réponses de liaison comprises : un front
    # relié au back reçoit has_backend, api: openapi et le port du back ; le back reçoit has_frontend, et sa base.
    # auth, la même pour les deux, et google ne sont passés que s'ils ne valent pas leur défaut : une app créée avant
    # template-react v0.5.0 n'a pas google dans son fichier de réponses, et Get-UpdateRefusal la refuserait.
    # Depuis template-react et template-dotnet v0.4.0, Copier les enregistre ; elles restent passées à chaque mise à jour,
    # depuis l'archi et les ports de repos.yaml, pour que le projet suive son entrée.
    param(
        [Parameter(Mandatory)] [string] $Name,
        [string] $Theme = 'app',
        [Parameter(Mandatory)] $Archi,
        [Parameter(Mandatory)] [System.Collections.IDictionary] $Ports
    )
    $data = [ordered]@{}
    if ($Archi.Frontend -eq 'react') {
        $data.react = @("project_name=$Name", "theme=$Theme", "port=$($Ports.front)")
        if ($Archi.Backend -eq 'dotnet') { $data.react += @('has_backend=true', 'api=openapi', "back_port=$($Ports.back)") }
        if ($Archi.Auth -ne 'none') { $data.react += "auth=$($Archi.Auth)" }
        if ($Archi.Google) { $data.react += 'google=true' }
    }
    if ($Archi.Backend -eq 'dotnet') {
        $data.dotnet = @("project_name=$Name", "port=$($Ports.back)")
        if ($Archi.Frontend -eq 'react') { $data.dotnet += 'has_frontend=true' }
        if ($Archi.Postgres) { $data.dotnet += @('postgres=true', "db_port=$($Ports.db)") }
        if ($Archi.Auth -ne 'none') { $data.dotnet += "auth=$($Archi.Auth)" }
    }
    $data
}

# --- Briques d'un projet existant (update-project.ps1) ----------------------------------

# Fichier de réponses de chaque brique, relatif au dossier du projet. L'ordre est celui des mises à jour :
# le harness d'abord, car son copier update refuse un dépôt dont un dossier a changé.
$script:BrickAnswers = [ordered]@{
    harness = '.copier-answers.harness.yml'
    react   = 'frontend/.copier-answers.react.yml'
    dotnet  = 'backend/.copier-answers.dotnet.yml'
}

function Read-CopierAnswers {
    # Réponses de premier niveau d'un fichier de réponses de Copier (clé: valeur), en texte. Les listes sont ignorées.
    # Depuis un fichier (-Path), ou des lignes déjà lues (-Lines).
    param([Parameter(Mandatory, ParameterSetName = 'Path')] [string] $Path, [Parameter(Mandatory, ParameterSetName = 'Lines')] [AllowEmptyCollection()] [AllowEmptyString()] [string[]] $Lines)
    $answers = [ordered]@{}
    if ($Path) { $Lines = Get-Content -LiteralPath $Path }
    foreach ($line in $Lines) {
        if ($line -match '^([_A-Za-z][\w]*):\s*(.*?)\s*$' -and $Matches[2] -ne '') { $answers[$Matches[1]] = $Matches[2].Trim("'", '"') }
    }
    $answers
}

function Get-ProjectBricks {
    # Briques présentes dans le dossier d'un projet, d'après leurs fichiers de réponses : nom → réponses (dont _commit).
    # Avec -Ref, tels qu'ils sont à cette référence Git, et non sur le disque.
    param([Parameter(Mandatory)] [string] $Path, [string] $Ref)
    $bricks = [ordered]@{}
    foreach ($brick in $script:BrickAnswers.Keys) {
        if ($Ref) {
            $lines = git -C $Path show "${Ref}:$($script:BrickAnswers[$brick] -replace '\\', '/')" 2>$null
            if ($LASTEXITCODE -eq 0) { $bricks[$brick] = Read-CopierAnswers -Lines @($lines) }
            continue
        }
        $file = Join-Path $Path $script:BrickAnswers[$brick]
        if (Test-Path -LiteralPath $file -PathType Leaf) { $bricks[$brick] = Read-CopierAnswers -Path $file }
    }
    $bricks
}

function Get-RecordedAuth {
    # L'auth enregistrée par chaque brique présente : nom → valeur (none si la brique ne l'a pas, créée avant la question).
    # google n'existe que pour le front.
    param([Parameter(Mandatory)] [System.Collections.IDictionary] $Bricks)
    $recorded = [ordered]@{}
    foreach ($brick in 'react', 'dotnet') {
        if (-not $Bricks.Contains($brick)) { continue }
        $recorded[$brick] = if ($Bricks[$brick].Contains('auth')) { $Bricks[$brick].auth } else { 'none' }
    }
    $google = $Bricks.Contains('react') -and $Bricks.react.Contains('google') -and $Bricks.react.google -eq 'true'
    [pscustomobject]@{ Auth = $recorded; Google = $google }
}

function Resolve-ProjectState {
    # Archi, thème et ports d'un projet existant, pour le mettre à jour : depuis repos.yaml (app active), sinon depuis
    # le disque (projet -Local : briques présentes, ports déclarés). Lève une erreur si le projet est inconnu, si son archi
    # n'est pas acceptée, ou si repos.yaml annonce une brique absente du disque (ou l'inverse). L'auth se choisit à la
    # création : repos.yaml et chaque brique doivent avoir la même, une mise à jour n'en change pas.
    param(
        [Parameter(Mandatory)] [string] $Name,
        [Parameter(Mandatory)] $Config,
        [string] $Root = (Get-ServicesRoot),
        # Une autre copie du projet que son dossier : le worktree d'une propagation.
        [string] $Path
    )
    if ($Name -cnotmatch '^[a-z][a-z0-9-]*$') { throw "« $Name » n'est pas un nom de projet." }
    $repo = @($Config.repos | Where-Object { $_.name -eq $Name }) | Select-Object -First 1
    $path = if ($Path) { $Path } elseif ($repo) { Get-RepoPath $repo $Root } else { Join-Path $Root $Name }
    if ($repo -and ($repo.kind -ne 'app' -or $repo.status -ne 'active')) {
        throw "« $Name » est « $($repo.kind) », « $($repo.status) » dans repos.yaml : seules les apps actives se mettent à jour ainsi."
    }
    if (-not (Test-Path -LiteralPath $path -PathType Container)) { throw "$path absent : ni cloné (pull-all.ps1), ni généré (new-project.ps1)." }
    $bricks = Get-ProjectBricks -Path $path
    if (-not $bricks.Contains('harness')) { throw "$path n'a pas de .copier-answers.harness.yml : ce n'est pas un projet créé par new-project.ps1." }
    $hasDb = [bool] (Get-DeclaredDbPort -Path $path)
    $recorded = Get-RecordedAuth -Bricks $bricks

    if ($repo) {
        if (-not $repo.ContainsKey('archi')) { throw "« $Name » n'a pas de bloc archi dans repos.yaml." }
        $shape = Get-PortShapeProblem -Repo $repo
        if ($shape) { throw $shape }
        $a = $repo.archi
        $archi = Resolve-ProjectArchi -Frontend $a.frontend -Backend $a.backend -Postgres ([bool] $a.postgres) `
            -Auth $a.auth -Google ($a.Contains('google') -and [bool] $a.google)
        $theme = if ($repo.ContainsKey('theme')) { [string] $repo.theme } else { 'app' }
        $ports = [ordered]@{}
        if ($repo.ContainsKey('ports')) {
            foreach ($k in $script:PortOffsets.Keys) { if ($repo.ports.Contains($k)) { $ports[$k] = [int] "$($repo.ports[$k])" } }
        }
        $source = 'repos.yaml'
        $gaps = @(
            if (($archi.Frontend -eq 'react') -ne $bricks.Contains('react')) { "front (frontend: $($archi.Frontend))" }
            if (($archi.Backend -eq 'dotnet') -ne $bricks.Contains('dotnet')) { "back (backend: $($archi.Backend))" }
            if ($archi.Postgres -ne $hasDb) { "base (postgres: $($archi.Postgres.ToString().ToLower()))" }
        )
        if ($gaps) { throw "repos.yaml et $path ne décrivent pas les mêmes briques : $($gaps -join ', ')." }
        $gaps = @(
            foreach ($brick in $recorded.Auth.Keys) { if ($recorded.Auth[$brick] -ne $archi.Auth) { "$brick (auth: $($recorded.Auth[$brick]))" } }
            if ($recorded.Google -ne $archi.Google) { "react (google: $($recorded.Google.ToString().ToLower()))" }
        )
        if ($gaps) {
            throw "repos.yaml (auth: $($archi.Auth), google: $($archi.Google.ToString().ToLower())) et $path n'ont pas la même auth : $($gaps -join ', '). Elle se choisit à la création : corriger repos.yaml, ou changer les briques à la main (README des templates)."
        }
    }
    else {
        # Avant Resolve-ProjectArchi : son refus (google sans oidc) ne dirait pas que les briques diffèrent.
        if ($recorded.Auth.Count -eq 2 -and $recorded.Auth.react -ne $recorded.Auth.dotnet) {
            throw "Le front et le back de $path n'ont pas la même auth ($($recorded.Auth.react), $($recorded.Auth.dotnet)). Elle se choisit à la création : changer une des briques à la main (README des templates)."
        }
        $archi = Resolve-ProjectArchi -Frontend $(if ($bricks.Contains('react')) { 'react' } else { 'none' }) `
            -Backend $(if ($bricks.Contains('dotnet')) { 'dotnet' } else { 'none' }) -Postgres $hasDb `
            -Auth $(if ($recorded.Auth.Count) { @($recorded.Auth.Values)[0] } else { 'none' }) -Google $recorded.Google
        $theme = if ($bricks.Contains('react') -and $bricks.react.Contains('theme')) { $bricks.react.theme } else { 'app' }
        $ports = [ordered]@{}
        foreach ($brick in $script:PortOffsets.Keys) {
            $port = Get-DeclaredPort $brick $path
            if ($port) { $ports[$brick] = $port }
        }
        $source = 'disque'
    }
    $missing = @((Get-ProjectPorts -Block 0 -Archi $archi).Keys | Where-Object { -not $ports.Contains($_) })
    if ($missing) { throw "« $Name » n'a pas de port pour : $($missing -join ', ') ($source)." }
    # Le nom que le harness a enregistré : une mise à jour ne renomme pas le projet, même si son dossier a changé de nom.
    $projectName = if ($bricks.harness.Contains('project_name')) { $bricks.harness.project_name } else { $Name }
    [pscustomobject]@{ Name = $projectName; Path = $path; Archi = $archi; Theme = $theme; Ports = $ports; Source = $source; Bricks = $bricks }
}

function Get-UpdatePlan {
    # Les copier update d'un projet, dans l'ordre : dossier, fichier de réponses et --data de chaque brique.
    # Les réponses sont toutes repassées, comme à la création.
    # Unrecorded : les réponses passées qui ne sont pas enregistrées dans le fichier de réponses (brique créée avant v0.4.0).
    param([Parameter(Mandatory)] $State)
    $data = Get-BrickData -Name $State.Name -Theme $State.Theme -Archi $State.Archi -Ports $State.Ports
    $data.Insert(0, 'harness', @("modules=$(ConvertTo-Json -Compress -InputObject @($State.Archi.Modules))"))
    foreach ($brick in $script:BrickAnswers.Keys) {
        if (-not $data.Contains($brick)) { continue }
        $relative = $script:BrickAnswers[$brick]
        [pscustomobject]@{
            Brick   = $brick
            Dir     = Split-Path $relative -Parent
            Answers = Split-Path $relative -Leaf
            From       = $State.Bricks[$brick]._commit
            Data       = @($data[$brick])
            # modules est une liste, que Read-CopierAnswers ignore : le harness n'a pas de réponse de liaison.
            Unrecorded = @(if ($brick -ne 'harness') {
                    $data[$brick] | ForEach-Object { ($_ -split '=', 2)[0] } | Where-Object { -not $State.Bricks[$brick].Contains($_) }
                })
        }
    }
}

function Get-UpdateRefusal {
    # Raison de refuser la mise à jour, ou $null. L'ancien rendu de la fusion de Copier ne lit que le fichier de réponses :
    # une réponse de liaison qui n'y est pas (brique créée avant template-react ou template-dotnet v0.4.0, où elle était
    # cachée) y prend sa valeur par défaut, même passée par --data, et la fusion met en conflit ou perd sans signal les
    # fichiers qui en dépendent. Une brique dont une réponse passée n'est pas enregistrée n'est donc pas mise à jour.
    param([Parameter(Mandatory)] [AllowEmptyCollection()] [object[]] $Plan)
    $hidden = @($Plan | Where-Object { $_.Unrecorded })
    if (-not $hidden) { return $null }
    $list = ($hidden | ForEach-Object { "$($_.Brick) ($($_.Unrecorded -join ', '))" }) -join ', '
    "Réponses de liaison non enregistrées : $list. Ces briques ont été créées avant template-react ou template-dotnet v0.4.0, et la fusion de Copier partirait de leurs valeurs par défaut. Le projet entier est refusé. Les insérer à la main dans le fichier de réponses de la brique (README du template, mise à jour d'un projet créé avant v0.4.0), commiter, puis relancer."
}

function Get-LatestTag {
    # Dernier tag vX.Y.Z d'une source Copier (gh:<owner>/<dépôt>, URL ou chemin d'un dépôt Git), lu par git ls-remote.
    # $null si la source n'a aucun tag de cette forme ; lève une erreur si elle est illisible.
    param([Parameter(Mandatory)] [string] $Source)
    $url = if ($Source -match '^gh:(.+)$') { "https://github.com/$($Matches[1]).git" } else { $Source }
    $refs = git ls-remote --tags --refs $url 2>$null
    if ($LASTEXITCODE -ne 0) { throw "Impossible de lire les tags de $url." }
    $tags = @($refs | ForEach-Object {
            if ($_ -match 'refs/tags/(v(\d+)\.(\d+)\.(\d+))$') {
                [pscustomobject]@{ Tag = $Matches[1]; Version = [version] "$($Matches[2]).$($Matches[3]).$($Matches[4])" }
            }
        })
    if (-not $tags) { return $null }
    ($tags | Sort-Object Version -Descending | Select-Object -First 1).Tag
}

function Compare-BrickVersion {
    # Situe une version installée par rapport à une version publiée vX.Y.Z. vX.Y.Z-N-g<sha> est N commits après vX.Y.Z.
    param([string] $Installed, [string] $Latest)
    if ($Installed -notmatch '^v(\d+\.\d+\.\d+)(-\d+-g[0-9a-f]+)?$') { return 'inconnu' }
    $from, $suffix = [version] $Matches[1], $Matches[2]
    if ($Latest -notmatch '^v(\d+\.\d+\.\d+)$') { return 'inconnu' }
    $to = [version] $Matches[1]
    if ($from.Major -lt $to.Major) { return 'retard majeur' }
    if ($from -lt $to) { return ($from.Major -eq $to.Major -and $from.Minor -eq $to.Minor) ? 'retard correctif' : 'retard mineur' }
    ($from -eq $to -and -not $suffix) ? 'à jour' : 'en avance'
}

function Get-BrickVersions {
    # Versions du harness et des templates dans chaque dépôt actif, comparées au dernier tag de leur source, ou à -Latest.
    # Un dépôt non cloné, ou sans harness (services, harness), n'a pas de ligne. Versions installées lues sur le disque, ou à
    # la référence Git que -Refs donne pour ce dépôt (nom → référence).
    param([Parameter(Mandatory)] $Config, [string] $Brick, [string] $Latest, [hashtable] $Refs = @{})
    $tags = @{}
    foreach ($repo in $Config.repos | Where-Object { $_.status -eq 'active' }) {
        $bricks = Get-ProjectBricks -Path $repo.fullPath -Ref $Refs[$repo.name]
        foreach ($name in $bricks.Keys | Where-Object { -not $Brick -or $_ -eq $Brick }) {
            # Un fichier de réponses tronqué donne une ligne « inconnu », sans arrêter le tableau.
            $source = $bricks[$name].Contains('_src_path') ? [string] $bricks[$name]._src_path : ''
            $installed = $bricks[$name].Contains('_commit') ? [string] $bricks[$name]._commit : ''
            # Une source injoignable aussi : ses briques sont « inconnu », les autres se lisent.
            if (-not $Latest -and $source -and -not $tags.ContainsKey($source)) {
                try { $tags[$source] = Get-LatestTag -Source $source } catch { $tags[$source] = $null; Write-Warning $_.Exception.Message }
            }
            $last = $Latest ? $Latest : $tags[$source]
            [pscustomobject]@{
                Depot = $repo.name; Brique = $name; Installee = $installed; Derniere = $last
                Etat = Compare-BrickVersion -Installed $installed -Latest $last
            }
        }
    }
}

# --- Etat de l'écosystème (audit.ps1) ------------------------------------------------------

function Test-CommitSubject {
    # Un titre de commit suit-il la convention : Conventional Commits, et le numéro d'issue ou de PR en fin de titre ?
    param([Parameter(Mandatory)] [AllowEmptyString()] [string] $Subject)
    $Subject -cmatch '^(feat|fix|refactor|perf|test|docs|build|chore|ci|style|revert)(\([^()]+\))?!?: \S.* ?\(#\d+\)$'
}

function Get-PackageUses {
    # Où un dépôt déclare un paquet npm ou NuGet, à une référence Git : Fichier et Version. Le nom doit être exact.
    # Les fichiers .jinja des templates comptent ; les fichiers de verrouillage, non : ils citent aussi l'indirect.
    param(
        [Parameter(Mandatory)] [string] $Path,
        [Parameter(Mandatory)] [string] $Ref,
        [Parameter(Mandatory)] [string] $Package
    )
    $files = @(git -C $Path -c core.quotePath=false ls-tree -r --name-only $Ref)
    if ($LASTEXITCODE -ne 0) { throw "$Path : $Ref illisible." }
    $name = [regex]::Escape($Package)
    foreach ($file in $files) {
        # NuGet ignore la casse des noms, npm non.
        $pattern = switch -Regex ($file) {
            '(^|/)package\.json(\.jinja)?$' { "`"$name`"\s*:\s*`"(?<v>[^`"]+)`""; break }
            '\.(cs|fs)proj(\.jinja)?$|(^|/)Directory\.(Packages|Build)\.(props|targets)(\.jinja)?$' { "(?i)<(?:PackageReference|PackageVersion|GlobalPackageReference)\s[^>]*(?:Include|Update)=`"$name`"[^>]*>"; break }
            '(^|/)dotnet-tools\.json(\.jinja)?$' { "(?i)`"$name`"\s*:\s*\{\s*`"version`"\s*:\s*`"(?<v>[^`"]+)`""; break }
        }
        if (-not $pattern) { continue }
        $text = (git -C $Path show "${Ref}:$file") -join "`n"
        foreach ($m in [regex]::Matches($text, $pattern)) {
            $version = $m.Groups['v'].Success ? $m.Groups['v'].Value : [regex]::Match($m.Value, '(?i)\sVersion(?:Override)?="([^"]+)"').Groups[1].Value
            [pscustomobject]@{ Fichier = $file; Version = $version ? $version : '(version centrale)' }
        }
    }
}

function Get-BlindDetail([string] $Brick) {
    # Quoi vérifier quand la version d'une brique est inconnue.
    "$Brick : version inconnue, installée ou publiée ; vérifier $($script:BrickAnswers[$Brick]) et l'accès à sa source"
}

function ConvertFrom-GhJson([string] $Json) {
    # gh rend parfois un texte vide au lieu de [] : ConvertFrom-Json en ferait un élément $null.
    if ($Json.Trim()) { $Json | ConvertFrom-Json }
}

function Get-RepoAudit {
    # L'état d'un dépôt sur -Ref, sa branche par défaut récupérée depuis GitHub : des lignes Depot, Controle, Etat
    # (OK, INFO, WARN ou FAIL) et Detail. Chaque contrôle rend au moins une ligne, même quand il n'a rien à lire.
    param(
        [Parameter(Mandatory)] [string] $Slug,
        [Parameter(Mandatory)] [string] $Path,
        [Parameter(Mandatory)] [string] $Branch,
        [string] $Kind,
        # Les lignes de Get-BrickVersions pour ce dépôt.
        [AllowEmptyCollection()] [object[]] $Versions = @()
    )
    $ref = "origin/$Branch"
    $row = { param($item, $state, $detail) [pscustomobject]@{ Depot = $Slug.Split('/')[-1]; Controle = $item; Etat = $state; Detail = $detail } }

    $null = git -C $Path rev-parse --verify --quiet refs/remotes/origin/develop
    $drift = @(
        if ($Branch -cne 'main') { "branche par défaut : $Branch, main attendue" }
        if ($LASTEXITCODE -eq 0) { 'develop existe encore' }
    )
    & $row 'branches' ($drift ? 'WARN' : 'OK') ($drift ? ($drift -join ' ; ') : 'main par défaut, pas de develop')

    $blind = @($Versions | Where-Object Etat -eq 'inconnu')
    $late = @($Versions | Where-Object Etat -notin 'à jour', 'inconnu')
    if ($blind) { & $row 'versions' 'FAIL' (($blind | ForEach-Object { Get-BlindDetail $_.Brique }) -join ' ; ') }
    if ($late) { & $row 'versions' 'WARN' (($late | ForEach-Object { "$($_.Brique) $($_.Installee) : $($_.Etat) ($($_.Derniere))" }) -join ', ') }
    if (-not $Versions) { & $row 'versions' 'OK' 'ni harness ni template' }
    elseif (-not $blind -and -not $late) { & $row 'versions' 'OK' (($Versions | ForEach-Object { "$($_.Brique) $($_.Installee)" }) -join ', ') }

    # Le dernier passage terminé de chaque workflow actif : un workflow supprimé ne compte plus.
    $json = gh workflow list --repo $Slug --json id,name | Out-String
    if ($LASTEXITCODE -ne 0) { & $row 'CI' 'FAIL' 'workflows illisibles' }
    else {
        $last = @(foreach ($workflow in ConvertFrom-GhJson $json) {
                $run = gh run list --repo $Slug --workflow $workflow.id --branch $Branch --status completed --limit 1 --json conclusion,url | Out-String
                if ($LASTEXITCODE -ne 0) { [pscustomobject]@{ Name = $workflow.name; Conclusion = 'illisible'; Url = '' }; continue }
                ConvertFrom-GhJson $run | ForEach-Object { [pscustomobject]@{ Name = $workflow.name; Conclusion = $_.conclusion; Url = $_.url } }
            })
        $red = @($last | Where-Object Conclusion -notin 'success', 'skipped', 'neutral')
        if ($red) { & $row 'CI' ($red.Conclusion -contains 'illisible' ? 'FAIL' : 'WARN') (($red | ForEach-Object { "$($_.Name) : $($_.Conclusion) $($_.Url)".Trim() }) -join ', ') }
        else { & $row 'CI' 'OK' ($last ? ($last.Name -join ', ') : "aucun passage sur $Branch") }
    }

    # libs publie chaque paquet à part (release.json), sous son propre tag <paquet>-vX.Y.Z.
    $release = (git -C $Path show "${ref}:release.json" 2>$null) -join "`n"
    if ($release) {
        $packages = try { ($release | ConvertFrom-Json -AsHashtable -ErrorAction Stop)['packages'] } catch { $null }
        if ($packages -isnot [System.Collections.IDictionary]) { & $row 'publication' 'FAIL' 'release.json illisible : objet « packages » attendu'; $packages = @{} }
        elseif (-not $packages.Count) { & $row 'publication' 'INFO' 'aucun paquet déclaré dans release.json' }
        foreach ($id in $packages.Keys | Sort-Object) {
            $folder = $packages[$id] -is [System.Collections.IDictionary] ? $packages[$id]['path'] : $null
            # Un chemin faux ne compterait aucun commit, et passerait pour « tout est publié ».
            if ($folder -isnot [string] -or -not $folder) { & $row 'publication' 'FAIL' "$id : « path » absent ou inexploitable dans release.json"; continue }
            $null = git -C $Path cat-file -e "${ref}:$folder" 2>$null
            if ($LASTEXITCODE -ne 0) { & $row 'publication' 'FAIL' "$id : « $folder » (release.json) introuvable sur $Branch"; continue }
            $tag = git -C $Path tag --merged $ref --list "$id-v*" --sort=-version:refname | Select-Object -First 1
            if (-not $tag) { & $row 'publication' 'INFO' "$id : jamais publié"; continue }
            $count = [int] (git -C $Path rev-list --count --no-merges "$tag..$ref" -- $folder)
            & $row 'publication' ($count ? 'INFO' : 'OK') ($count ? "$id : $count commit(s) depuis $tag" : "$id : tout est dans $tag")
        }
    }
    $tag = git -C $Path describe --tags --abbrev=0 $ref 2>$null
    $range = $tag ? "$tag..$ref" : $ref
    if (-not $release) {
        $count = [int] (git -C $Path rev-list --count --no-merges $range)
        if (-not $tag) { & $row 'publication' 'OK' 'aucun tag' }
        else { & $row 'publication' ($count ? 'INFO' : 'OK') ($count ? "$count commit(s) depuis $tag" : "tout est dans $tag") }
    }

    $json = gh pr list --repo $Slug --state open --limit 100 --json number,headRefName,closingIssuesReferences | Out-String
    if ($LASTEXITCODE -ne 0) { & $row 'PR' 'FAIL' 'PR illisibles' }
    else {
        $prs = @(ConvertFrom-GhJson $json)
        # Les PR de Renovate n'ont pas d'issue.
        $alone = @($prs | Where-Object { $_.headRefName -notlike 'renovate/*' -and -not $_.closingIssuesReferences })
        $list = "$($prs.Count) ouverte(s) : $(($prs | ForEach-Object { "#$($_.number)" }) -join ', ')"
        if ($alone) { & $row 'PR' 'WARN' "$list ; sans issue liée : $(($alone | ForEach-Object { "#$($_.number)" }) -join ', ')" }
        elseif ($prs) { & $row 'PR' 'INFO' $list }
        else { & $row 'PR' 'OK' 'aucune ouverte' }
    }

    # Les idées se commitent sans issue.
    if ($Kind -eq 'ideas') { return }
    $subjects = @(git -C $Path log --no-merges --max-count=30 --format=%s $range)
    $since = $tag ? "depuis $tag" : 'sans tag, les 30 derniers au plus'
    $bad = @($subjects | Where-Object { -not (Test-CommitSubject $_) })
    if ($bad) { & $row 'commits' 'WARN' "$($bad.Count) hors convention ($since) : $(($bad | Select-Object -First 3) -join ' | ')" }
    else { & $row 'commits' 'OK' "$($subjects.Count) vu(s) ($since)" }
}

function Open-PackageIssue {
    # Ouvre une issue `bug` dans un dépôt qui déclare un paquet, sauf si une issue ouverte a déjà ce titre. Rend Depot,
    # Etat ('ouverte', 'déjà ouverte', 'à ouvrir' avec -WhatIf, 'refusée' ou 'illisible') et Detail.
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)] [string] $Slug,
        [Parameter(Mandatory)] [string] $Package,
        [Parameter(Mandatory)] [string] $Title,
        [string] $Body = '',
        # Les lignes de Get-PackageUses pour ce dépôt.
        [Parameter(Mandatory)] [object[]] $Uses
    )
    $row = { param($state, $detail) [pscustomobject]@{ Depot = $Slug.Split('/')[-1]; Etat = $state; Detail = $detail } }
    $json = gh issue list --repo $Slug --state open --limit 500 --json title,url | Out-String
    if ($LASTEXITCODE -ne 0) { return & $row 'illisible' 'issues illisibles : rien ouvert' }
    $known = @(ConvertFrom-GhJson $json | Where-Object { $_.title.Trim() -eq $Title.Trim() })
    if ($known) { return & $row 'déjà ouverte' $known[0].url }
    if (-not $PSCmdlet.ShouldProcess($Slug, "issue « $Title »")) { return & $row 'à ouvrir' $Title }
    $files = ($Uses | ForEach-Object { "- ``$($_.Fichier)`` : $($_.Version)" }) -join "`n"
    $url = gh issue create --repo $Slug --title $Title --label bug --body "$Body`n`n## Où ``$Package`` est déclaré`n`n$files".Trim()
    if ($LASTEXITCODE -ne 0) { return & $row 'refusée' 'GitHub a refusé de créer l''issue' }
    & $row 'ouverte' "$url"
}

# --- Propagation dans un worktree (harness-sync.ps1, template-sync.ps1) --------------------------------------

function Invoke-RepoSync {
    # Prépare une mise à jour dans un worktree à part et l'ouvre en PR : le dossier de travail du dépôt n'est pas touché.
    # $Update reçoit le chemin du worktree, y fait les changements et rend le résumé de la PR (une chaîne), ou
    # rien s'il s'arrête sur un conflit ; il lève une erreur pour refuser. Rend Depot, Etat ('PR ouverte', 'déjà proposé',
    # 'rien à faire', 'arrêté') et Detail. Un arrêt après la mise à jour garde le worktree, pour finir à la main ; un arrêt
    # avant ne laisse rien.
    param(
        [Parameter(Mandatory)] [string] $Slug,
        [Parameter(Mandatory)] [string] $RepoPath,
        [Parameter(Mandatory)] [string] $Worktree,
        [Parameter(Mandatory)] [string] $Branch,
        [Parameter(Mandatory)] [string] $Title,
        [Parameter(Mandatory)] [string] $Subject,
        [Parameter(Mandatory)] [scriptblock] $Update
    )
    $row = { param($State, $Detail) [pscustomobject]@{ Depot = ($Slug -split '/')[1]; Etat = $State; Detail = $Detail } }
    $run = {
        # Une commande native : sa sortie, ou une erreur qui la cite.
        param([string] $What, [scriptblock] $Command)
        $global:LASTEXITCODE = 0
        $out = (& $Command 2>&1 | Out-String).Trim()
        if ($LASTEXITCODE -ne 0) { throw "$What : $out" }
        $out
    }
    # Pas d'installation de plugins : le worktree est jetable, et le registre de Claude Code garderait son chemin.
    $skip = $env:HARNESS_SKIP_PLUGINS
    $created = $keep = $false
    try {
        $env:HARNESS_SKIP_PLUGINS = '1'
        if (Test-Path -LiteralPath $Worktree) { return & $row 'arrêté' "un worktree précédent est resté : $Worktree (le finir, ou git -C $RepoPath worktree remove --force $Worktree)" }
        $base = & $run 'branche par défaut' { gh repo view $Slug --json defaultBranchRef --jq .defaultBranchRef.name }
        $null = & $run 'git fetch' { git -C $RepoPath fetch --quiet --prune origin }
        if (& $run 'branches' { git -C $RepoPath branch --remotes --list "origin/$Branch" }) { return & $row 'déjà proposé' "la branche $Branch existe sur GitHub" }
        if (& $run 'branches' { git -C $RepoPath branch --list $Branch }) { return & $row 'arrêté' "la branche locale $Branch, jamais poussée, existe déjà : la finir, ou git -C $RepoPath branch -D $Branch" }
        # Un worktree supprimé à la main reste inscrit, et empêcherait d'en créer un autre au même endroit.
        $null = & $run 'worktree prune' { git -C $RepoPath worktree prune }
        $null = & $run 'worktree' { git -C $RepoPath worktree add --quiet --no-track -b $Branch $Worktree "origin/$base" }
        $created = $true
        # -Update ne rend rien quand il s'arrête sur un conflit, que l'on signale plus bas.
        $summary = & $Update $Worktree | Select-Object -Last 1
        $keep = $true
        $changes = Get-ProjectChanges -Path $Worktree
        if ($changes.Conflicts) { return & $row 'arrêté' "conflits à résoudre dans $Worktree : $($changes.Conflicts -join ', ')" }
        if (-not $changes.Changed) { $keep = $false; return & $row 'rien à faire' "$base est déjà à cette version" }
        $doctor = pwsh -NoProfile -NonInteractive -File (Join-Path $Worktree '.harness' 'tools' 'doctor.ps1') -Offline 2>&1 | Out-String
        if ($LASTEXITCODE -ne 0) {
            $failed = @($doctor -split '\r?\n' | Where-Object { $_ -match '\bFAIL\b' } | ForEach-Object { ($_ -replace '\e\[[\d;]*m').Trim() })
            return & $row 'arrêté' "doctor en échec dans $Worktree : $($failed -join ' ; ')"
        }
        $footer = '🤖 Ouvert par `services/scripts`, sans fusion automatique.'
        # Commit avant l'issue : un refus du pre-commit ne laisse pas d'issue sans PR. Le numéro s'ajoute ensuite.
        $null = & $run 'git add' { git -C $Worktree add --all }
        $null = & $run 'commit' { git -C $Worktree commit --quiet -m $Subject }
        $issue = & $run 'issue' { gh issue create --repo $Slug --title $Title --label harness-update --body "$summary`n`n- [ ] La PR est relue et fusionnée.`n`n$footer" }
        $number = ($issue -split '/')[-1]
        $null = & $run "numéro d'issue dans le commit (issue $issue déjà créée)" { git -C $Worktree commit --quiet --amend -m "$Subject (#$number)" }
        $null = & $run "push (issue $issue déjà créée)" { git -C $Worktree push --quiet --set-upstream origin $Branch }
        $body = "Closes #$number`n`n$summary`n`n- $($changes.Changed.Count) fichier(s) changé(s), aucun conflit restant.`n- Doctor du dépôt, hors réseau : aucun échec.`n`n$footer"
        $pr = & $run "PR (issue $issue et branche $Branch déjà créées)" { gh pr create --repo $Slug --base $base --head $Branch --title $Title --body $body }
        $keep = $false
        # La carte de l'issue sur le Project, et les contrôles du dépôt quand son checks.yml, d'un harness d'avant la
        # v0.9.0, ne part pas seul sur une PR. Un refus se voit, sans annuler la PR ouverte.
        $note = ''
        try { $null = & $run 'issue absente du Project' { gh issue edit $issue --add-project services } }
        catch { $note += " ($($_.Exception.Message))" }
        $checks = Join-Path $Worktree '.github' 'workflows' 'checks.yml'
        if ((Test-Path -LiteralPath $checks) -and -not (Select-String -LiteralPath $checks -Pattern '^\s*pull_request:' -Quiet)) {
            try { $null = & $run 'contrôles non lancés (checks.yml)' { gh workflow run checks.yml --repo $Slug --ref $Branch } }
            catch { $note += " ($($_.Exception.Message))" }
        }
        & $row 'PR ouverte' "$pr$note"
    }
    catch {
        # Une erreur après une écriture : le travail déjà fait se finit à la main.
        if ($created -and (git -C $Worktree status --porcelain)) { $keep = $true }
        & $row 'arrêté' "$($_.Exception.Message)$(if ($created -and $keep) { " (worktree gardé : $Worktree)" })"
    }
    finally {
        $env:HARNESS_SKIP_PLUGINS = $skip
        if ($created -and -not $keep) {
            $left = (git -C $RepoPath worktree remove --force $Worktree 2>&1 | Out-String).Trim()
            if (Test-Path -LiteralPath $Worktree) { Write-Warning "worktree non supprimé, à effacer à la main : $Worktree ($left)" }
            # La branche locale : poussée, elle vit sur GitHub ; sinon elle est vide.
            git -C $RepoPath branch --quiet -D $Branch 2>&1 | Out-Null
        }
    }
}

function Select-SyncTarget {
    # Trie les lignes de Get-BrickVersions pour une propagation : Targets, à mettre à jour (en retard, ou nommées par -Name),
    # et Blind, dont la version installée ou publiée est inconnue. Une ligne de Blind ne se met pas à jour, mais n'empêche
    # pas les autres : elle a déjà la forme d'un résultat d'Invoke-RepoSync.
    param([Parameter(Mandatory)] [AllowEmptyCollection()] [object[]] $Versions, [string[]] $Name)
    $mine = @($Versions | Where-Object { -not $Name -or $_.Depot -in $Name })
    [pscustomobject]@{
        Targets = @($mine | Where-Object { $_.Etat -like 'retard*' -or ($Name -and $_.Etat -ne 'inconnu') })
        Blind   = @($mine | Where-Object Etat -eq 'inconnu' | ForEach-Object {
                [pscustomobject]@{ Depot = $_.Depot; Etat = 'mis de côté'; Detail = Get-BlindDetail $_.Brique }
            })
    }
}

function Test-SyncFailed {
    # Une propagation a-t-elle échoué ? Un aperçu n'a rien tenté : une version inconnue ne le met pas en échec.
    param([AllowNull()] [AllowEmptyCollection()] [object[]] $Results, [switch] $Preview)
    [bool] ($Results | Where-Object { $_.Etat -eq 'arrêté' -or ($_.Etat -eq 'mis de côté' -and -not $Preview) })
}

function Get-TemplateSync {
    # Ce que template-sync.ps1 propose à une app : branche, titres et briques, depuis ses lignes de Get-BrickVersions.
    param([Parameter(Mandatory)] [object[]] $Bricks)
    [pscustomobject]@{
        Branch  = "chore/templates-$(($Bricks | ForEach-Object { "$($_.Brique)-$($_.Derniere)" }) -join '-')"
        Title   = "Templates : $(($Bricks | ForEach-Object { "$($_.Brique) $($_.Derniere)" }) -join ', ')"
        Subject = "chore(templates): update $(($Bricks | ForEach-Object { "$($_.Brique) to $($_.Derniere)" }) -join ' and ')"
        Moves   = ($Bricks | ForEach-Object { "$($_.Brique) $($_.Installee) → $($_.Derniere)" }) -join ', '
    }
}

function Invoke-TemplateUpdate {
    # Met à jour les briques -Bricks d'une app dans -Path, un worktree, et rend le résumé de la PR. Versions, réponses et
    # refus se lisent dans -Path : le dossier de travail peut être en retard sur GitHub. S'arrête au premier conflit, que
    # l'appelant (Invoke-RepoSync) signale.
    param(
        [Parameter(Mandatory)] [string] $Path,
        [Parameter(Mandatory)] [string] $Name,
        [Parameter(Mandatory)] $Config,
        [Parameter(Mandatory)] [object[]] $Bricks
    )
    $state = Resolve-ProjectState -Name $Name -Config $Config -Path $Path
    $plan = @(Get-UpdatePlan -State $state | Where-Object { $_.Brick -ne 'harness' })
    $lost = @($Bricks.Brique | Where-Object { $_ -notin $plan.Brick })
    if ($lost) { throw "brique absente de la branche par défaut : $($lost -join ', ')" }
    $refusal = Get-UpdateRefusal -Plan $plan
    if ($refusal) { throw $refusal }

    $lines = foreach ($step in $plan) {
        $brick = $Bricks | Where-Object Brique -eq $step.Brick
        if (-not $brick) { continue }
        Invoke-CopierUpdate -Path $Path -Dir (Join-Path $Path $step.Dir) -Answers $step.Answers -Data $step.Data -Ref $brick.Derniere | Out-Host
        if ((Get-ProjectChanges -Path $Path).Conflicts) { return }
        $source = $state.Bricks[$step.Brick]._src_path -replace '^gh:', 'https://github.com/'
        "- $($step.Brick) : $($step.From) → $($brick.Derniere) ([notes de version]($source/releases/tag/$($brick.Derniere)))"
        if ($step.Brick -eq 'react') {
            # Suivre le package.json mis à jour.
            $out = pnpm --dir (Join-Path $Path $step.Dir) install --no-frozen-lockfile 2>&1 | Out-String
            if ($LASTEXITCODE -ne 0) { throw "pnpm install : $($out.Trim())" }
        }
    }
    "Mise à jour des templates de l'app, par ``copier update`` :`n`n$($lines -join "`n")"
}

# --- Ajout d'une brique à un projet existant (new-project.ps1 -Add) ----------------------

function Resolve-AddTarget {
    # Archi et ports d'un projet après l'ajout d'une brique, dans le bloc de ports qu'il a déjà. Lève une erreur qui dit
    # pourquoi l'ajout est refusé : brique déjà là, base seule ajoutée à un back existant, archi non disponible. Le front
    # ajouté reprend l'auth du back ; un back ajouté n'en a pas, car le front présent n'y est pas préparé.
    param(
        [Parameter(Mandatory)] $State,
        [Parameter(Mandatory)] [ValidateSet('react', 'dotnet')] [string] $Add,
        [switch] $Postgres,
        [switch] $Google
    )
    $a = $State.Archi
    if ($Google -and $Add -ne 'react') { throw '-Google va avec -Add react : le bouton est celui du front.' }
    if ($Add -eq 'react') {
        if ($a.Frontend -ne 'none') { throw "« $($State.Name) » a déjà un front (archi « $($a.Name) »)." }
        if ($Postgres) { throw '-Postgres va avec -Add dotnet : la base appartient au back.' }
        $archi = Resolve-ProjectArchi -Frontend 'react' -Backend $a.Backend -Postgres $a.Postgres -Auth $a.Auth -Google $Google.IsPresent
    }
    else {
        if ($a.Backend -ne 'none') {
            if ($Postgres -and -not $a.Postgres) {
                throw "« $($State.Name) » a déjà un back : ajouter sa seule base n'est pas possible. Program.cs et appsettings*.json, que l'app modifie, ne sont jamais réécrits par une mise à jour de template-dotnet : la base n'y serait pas branchée. La brancher à la main, en suivant un projet « .NET + BDD » neuf."
            }
            throw "« $($State.Name) » a déjà un back (archi « $($a.Name) »)."
        }
        if ($Postgres -and $State.Name.Length -gt 58) { throw "Avec une base, le nom du projet fait 58 caractères au plus ($($State.Name.Length) ici)." }
        $archi = Resolve-ProjectArchi -Frontend $a.Frontend -Backend 'dotnet' -Postgres $Postgres.IsPresent
    }
    $first = @($State.Ports.Keys)[0]
    $block = $State.Ports[$first] - $script:PortOffsets[$first]
    [pscustomobject]@{ Archi = $archi; Ports = (Get-ProjectPorts -Block $block -Archi $archi) }
}

function Get-AddPlan {
    # Les étapes Copier d'un ajout, dans l'ordre : copier update du harness (nouveaux modules), puis de la brique présente
    # (nouvelles réponses de liaison), puis copier copy de la nouvelle brique. Le harness passe en premier : son copier
    # update refuse un dépôt dont un dossier a changé, alors que celui d'une brique ne regarde que son propre dossier.
    param(
        [Parameter(Mandatory)] $State,
        [Parameter(Mandatory)] $Target,
        [Parameter(Mandatory)] [ValidateSet('react', 'dotnet')] [string] $Add,
        [string] $Theme = $State.Theme
    )
    $data = Get-BrickData -Name $State.Name -Theme $Theme -Archi $Target.Archi -Ports $Target.Ports
    $data.Insert(0, 'harness', @("modules=$(ConvertTo-Json -Compress -InputObject @($Target.Archi.Modules))"))
    foreach ($brick in $script:BrickAnswers.Keys) {
        if (-not $data.Contains($brick)) { continue }
        $relative = $script:BrickAnswers[$brick]
        [pscustomobject]@{
            Brick   = $brick
            Action  = if ($brick -eq $Add) { 'copy' } else { 'update' }
            Dir     = Split-Path $relative -Parent
            Answers = Split-Path $relative -Leaf
            Data    = @($data[$brick])
        }
    }
}

function Update-RepoEntryText {
    # Texte de repos.yaml où l'entrée de l'app reçoit son archi, ses ports et, avec un front, son thème, au format de
    # Format-RepoEntry, à la place de ses anciennes clés et avec leurs commentaires de fin de ligne. Le reste du fichier
    # ne change pas. Lève une erreur si l'entrée manque ou n'est pas sur une ligne par clé.
    param(
        [Parameter(Mandatory)] [string] $Text,
        [Parameter(Mandatory)] [string] $Name,
        [string] $Theme,
        [Parameter(Mandatory)] $Archi,
        [Parameter(Mandatory)] [System.Collections.IDictionary] $Ports
    )
    $eol = if ($Text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $lines = [System.Collections.Generic.List[string]]::new([string[]] ($Text -split '\r?\n'))
    $pattern = "^  - name: $([regex]::Escape($Name))\s*(#.*)?$"
    $start = $lines.FindIndex([Predicate[string]] { param($l) $l -match $pattern })
    if ($start -lt 0) { throw "« $Name » absent de repos.yaml." }
    $end = $start + 1
    while ($end -lt $lines.Count -and $lines[$end] -match '^ {4,}\S') { $end++ }
    $body = @($lines.GetRange($start + 1, $end - $start - 1))
    if (@($body | Where-Object { $_ -match '^ {5,}\S' })) { throw "L'entrée « $Name » de repos.yaml n'a pas une ligne par clé : la modifier à la main." }
    $comments = @{}
    foreach ($line in $body) {
        if ($line -match '^    (theme|archi|ports):.*?(\s+#.*)$') { $comments[$Matches[1]] = $Matches[2] }
    }
    $new = @((Format-RepoEntry -Name $Name -Theme $Theme -Archi $Archi -Ports $Ports) -split "`n" |
            Where-Object { $_ -match '^    (theme|archi|ports):' } |
            ForEach-Object { $key = ($_ -split ':')[0].Trim(); "$_$($comments[$key])" })
    # Les nouvelles clés prennent la place de la première des anciennes, sinon la fin de l'entrée.
    $result = [System.Collections.Generic.List[string]]::new()
    $placed = $false
    foreach ($line in $body) {
        if ($line -match '^    (theme|archi|ports):') {
            if (-not $placed) { $result.AddRange([string[]] $new); $placed = $true }
            continue
        }
        $result.Add($line)
    }
    if (-not $placed) { $result.AddRange([string[]] $new) }
    $lines.RemoveRange($start + 1, $end - $start - 1)
    $lines.InsertRange($start + 1, [string[]] $result)
    $lines -join $eol
}

function Get-ProjectChanges {
    # Fichiers changés d'un projet (suivis ou non, un par fichier) et fichiers en conflit, que Copier inscrit comme non
    # fusionnés dans l'index. -z : un chemin par entrée, tel quel (ni guillemets ni octal).
    param([Parameter(Mandatory)] [string] $Path)
    $changed = @((git -C $Path status --porcelain=v1 -z --untracked-files=all) -split "`0" | Where-Object { $_ } | ForEach-Object { $_.Substring(3) })
    $conflicts = @((git -C $Path diff --name-only -z --diff-filter=U) -split "`0" | Where-Object { $_ })
    [pscustomobject]@{ Changed = $changed; Conflicts = $conflicts }
}

function Get-HarnessDrift {
    # Fichiers du harness qui ne correspondent plus au manifeste commité (modifiés ou absents), comme le contrôle
    # d'intégrité du doctor, avec l'outil d'écriture du manifeste du projet. Un fichier ajouté n'en est pas.
    # Rend $null sans manifeste.
    param([Parameter(Mandatory)] [string] $Path)
    $manifest = Join-Path $Path '.harness' 'manifest.json'
    if (-not (Test-Path $manifest)) { return $null }
    $expected = Get-Content $manifest -Raw | ConvertFrom-Json -AsHashtable
    $actual = & (Join-Path $Path '.harness' 'tools' 'write-manifest.ps1') -Print
    @($expected.Keys | Where-Object { -not $actual.Contains($_) -or $actual[$_] -ne $expected[$_] } | Sort-Object)
}

function Resolve-ManifestConflict {
    # Le manifeste du harness est l'empreinte de ses fichiers, écrite à la fin de chaque rendu. Copier fusionne celui
    # du projet avec ceux de deux rendus neufs, où `claude plugin install` vient de réécrire .claude/settings.json ;
    # dans le projet, le plugin est déjà installé et le fichier reste tel quel. Les empreintes diffèrent, et un
    # changement voisin du nouveau rendu donne un conflit sans objet. Il se résout en le régénérant depuis les fichiers
    # du projet, ce qui n'est sûr que si ces fichiers étaient intacts avant la mise à jour (Get-HarnessDrift, contrôlé
    # par les scripts) et si aucun autre fichier couvert par le manifeste n'est en conflit : sinon ses marqueurs de
    # conflit seraient signés. Un conflit hors du manifeste (scripts/, .github/…) n'empêche rien. Le manifeste reste
    # non indexé, comme les autres changements de Copier.
    # Rend $true si le conflit a été résolu.
    param([Parameter(Mandatory)] [string] $Path)
    $manifest = '.harness/manifest.json'
    $conflicts = (Get-ProjectChanges -Path $Path).Conflicts
    if ($conflicts -notcontains $manifest) { return $false }
    # Fichiers couverts par le manifeste : d'abord les dossiers qu'il lit (dont .harness/, où est l'outil d'écriture :
    # un outil en conflit n'est donc jamais exécuté), puis les clés que rend l'outil du projet, qui suit sa version du
    # harness.
    $others = @($conflicts | Where-Object { $_ -ne $manifest })
    if ($others -match '^(CLAUDE\.md|\.claude/settings\.json|\.harness/|\.claude/(agents|skills)/)') { return $false }
    if ($others) {
        $keys = @((& (Join-Path $Path '.harness' 'tools' 'write-manifest.ps1') -Print).Keys)
        if ($others | Where-Object { $_ -in $keys }) { return $false }
    }
    $global:LASTEXITCODE = 0
    & pwsh -NoProfile -NonInteractive -File (Join-Path $Path '.harness' 'tools' 'write-manifest.ps1')
    if ($LASTEXITCODE -ne 0) { throw "Régénération du manifeste du harness : code de sortie $LASTEXITCODE" }
    git -C $Path add -- $manifest
    if ($LASTEXITCODE -eq 0) { git -C $Path restore --staged -- $manifest }
    if ($LASTEXITCODE -ne 0) { throw "Résolution du conflit de $manifest : code de sortie $LASTEXITCODE" }
    $true
}

function Assert-NoConflict {
    # copier update échoue sur un dépôt dont l'index a des chemins non fusionnés (git write-tree), avec une trace
    # Python : refuser avant, en nommant les fichiers.
    param([Parameter(Mandatory)] [string] $Path)
    $conflicts = (Get-ProjectChanges -Path $Path).Conflicts
    if ($conflicts) {
        throw "conflits à résoudre avant ce copier update ($($conflicts.Count)) : $($conflicts -join ', ')"
    }
}

function Invoke-CopierUpdate {
    # copier update d'une brique d'un projet (dossier $Dir, harness à la racine), après Assert-NoConflict. Un échec
    # de Copier lève une erreur avant toute autre commande, qui remettrait le code de sortie à 0. Pour le harness, le
    # conflit sans objet du manifeste est ensuite résolu (Resolve-ManifestConflict).
    param(
        [Parameter(Mandatory)] [string] $Path,
        [Parameter(Mandatory)] [string] $Dir,
        [Parameter(Mandatory)] [string] $Answers,
        [string[]] $Data = @(),
        [string] $Ref,
        [switch] $Harness
    )
    Assert-NoConflict -Path $Path
    $dataArgs = @($Data | ForEach-Object { '--data'; $_ }) + @(if ($Ref) { '--vcs-ref'; $Ref })
    # Le cache Git de Copier se casse par défaut quand le script tourne depuis une app Windows empaquetée (Claude
    # Desktop) : son dossier connu (%LOCALAPPDATA%\copier) y est redirigé, et le miroir renommé disparaît. Le dossier
    # temporaire n'est pas redirigé.
    $cache = $env:COPIER_CACHE_DIR
    if (-not $cache) { $env:COPIER_CACHE_DIR = Join-Path ([IO.Path]::GetTempPath()) 'services-copier-cache' }
    Push-Location $Dir
    try {
        $global:LASTEXITCODE = 0
        copier update --quiet --trust --defaults --conflict inline --answers-file $Answers @dataArgs
        $code = $LASTEXITCODE
    }
    finally { Pop-Location; $env:COPIER_CACHE_DIR = $cache }
    if ($code -ne 0) { throw "copier update : code de sortie $code" }
    if ($Harness -and (Resolve-ManifestConflict -Path $Path)) {
        Write-Host 'Manifeste du harness régénéré (conflit sans objet).' -ForegroundColor Yellow
    }
}

function Format-RepoEntry {
    # Entrée repos.yaml d'une app créée par new-project.ps1, ajoutée en texte pour garder les commentaires du fichier.
    # Le thème n'est écrit que pour une app qui a un front (cadrage §11).
    param(
        [Parameter(Mandatory)] [string] $Name,
        [string] $Theme,
        [Parameter(Mandatory)] $Archi,
        [System.Collections.IDictionary] $Ports
    )
    $lines = @(
        "  - name: $Name"
        '    kind: app'
        '    visibility: private'
        '    status: active'
        if ($Archi.Frontend -ne 'none') { "    theme: $Theme" }
        "    archi: { frontend: $($Archi.Frontend), backend: $($Archi.Backend), postgres: $($Archi.Postgres.ToString().ToLower()), auth: $($Archi.Auth)$(if ($Archi.Google) { ', google: true' }) }"
    )
    if ($Ports -and $Ports.Count) {
        $lines += "    ports: { $(($Ports.Keys | ForEach-Object { "${_}: $($Ports[$_])" }) -join ', ') }"
    }
    $lines -join "`n"
}

# --- Ports locaux (cadrage §3) ----------------------------------------------------------

# Chaque app reçoit un bloc de 10 ports à partir de 5200, un port par brique à un décalage fixe ;
# le reste du bloc est en réserve. Le bloc est écrit dans repos.yaml (clé ports) par new-project.ps1.
$script:PortBase = 5200
$script:PortBlockSize = 10
$script:PortOffsets = [ordered]@{ front = 0; back = 1; db = 2 }

function Get-DeclaredFrontPort {
    # Port du serveur de développement que le dossier d'une app déclare, ou $null s'il n'a pas de front connu :
    # la réponse port de template-react, sinon le server.port du playground de libs (5173 si Vite le laisse par défaut).
    param([Parameter(Mandatory)] [string] $Path)
    $answers = Join-Path $Path 'frontend' '.copier-answers.react.yml'
    if (Test-Path -LiteralPath $answers -PathType Leaf) {
        $m = Select-String -LiteralPath $answers -Pattern '^port:\s*(\d+)\s*$' | Select-Object -First 1
        if ($m) { return [int] $m.Matches[0].Groups[1].Value }
    }
    $vite = Join-Path $Path 'node' 'playground' 'vite.config.ts'
    if (Test-Path -LiteralPath $vite -PathType Leaf) {
        $text = Get-Content -LiteralPath $vite -Raw
        if ($text -match 'server:\s*\{[^}]*\bport:\s*(\d+)') { return [int] $Matches[1] }
        return 5173
    }
    $null
}

function Get-DeclaredBackPort {
    # Port de l'API que le dossier d'une app déclare (réponse port de template-dotnet), ou $null s'il n'a pas de back connu.
    param([Parameter(Mandatory)] [string] $Path)
    $answers = Join-Path $Path 'backend' '.copier-answers.dotnet.yml'
    if (-not (Test-Path -LiteralPath $answers -PathType Leaf)) { return $null }
    $m = Select-String -LiteralPath $answers -Pattern '^port:\s*(\d+)\s*$' | Select-Object -First 1
    if ($m) { [int] $m.Matches[0].Groups[1].Value }
}

function Get-DeclaredDbPort {
    # Port de la base locale que le dossier d'une app publie (backend/compose.yaml de template-dotnet, vers le 5432
    # du conteneur), ou $null s'il n'a pas de base connue. Le fichier de réponses n'a db_port que depuis template-dotnet
    # v0.4.0 : compose.yaml reste la source, pour tous les projets.
    # Seule l'écriture courte du template est lue (- "127.0.0.1:NNNN:5432", guillemets simples ou doubles, IP facultative) :
    # la syntaxe longue de Compose ou un suffixe /tcp ne sont pas reconnus.
    param([Parameter(Mandatory)] [string] $Path)
    $compose = Join-Path $Path 'backend' 'compose.yaml'
    if (-not (Test-Path -LiteralPath $compose -PathType Leaf)) { return $null }
    $m = Select-String -LiteralPath $compose -Pattern '^\s*-\s*["'']?(?:127\.0\.0\.1:)?(\d+):5432["'']?\s*$' | Select-Object -First 1
    if ($m) { [int] $m.Matches[0].Groups[1].Value }
}

function Get-DeclaredPort([string] $Brick, [string] $Path) {
    switch ($Brick) {
        'front' { Get-DeclaredFrontPort -Path $Path }
        'back' { Get-DeclaredBackPort -Path $Path }
        'db' { Get-DeclaredDbPort -Path $Path }
    }
}

function Get-PortShapeProblem {
    # Raison pour laquelle la clé ports d'une entrée de repos.yaml est illisible, ou $null si elle est absente ou bien formée :
    # une table de briques vers des ports entiers entre 1024 et 65535.
    param([Parameter(Mandatory)] $Repo)
    if (-not $Repo.ContainsKey('ports')) { return $null }
    $ports = $Repo.ports
    if ($ports -isnot [System.Collections.IDictionary] -or -not $ports.Count) {
        return "$($Repo.name) : ports doit être une table de briques, par exemple { front: 5210 }."
    }
    foreach ($brick in $ports.Keys) {
        $raw = $ports[$brick]
        $value = "$raw"
        if (($raw -is [System.Collections.IEnumerable] -and $raw -isnot [string]) -or $value -notmatch '^\d{1,5}$' -or [int] $value -lt 1024 -or [int] $value -gt 65535) {
            return "$($Repo.name) : le port « $value » de $brick n'est pas un entier entre 1024 et 65535."
        }
    }
    $null
}

function Get-RepoPath($Repo, [string] $Root) {
    $path = if ($Repo.ContainsKey('fullPath')) { $Repo.fullPath } else { Join-Path $Root $Repo.name }
    [IO.Path]::GetFullPath($path).TrimEnd('\', '/')
}

function Get-PortUsage {
    # Ports pris : ceux de repos.yaml (entrées bien formées), puis ceux des projets -Local, présents sur le disque
    # dans un dossier qu'aucune entrée de repos.yaml n'occupe.
    param(
        [Parameter(Mandatory)] $Config,
        [string] $Root = (Get-ServicesRoot)
    )
    foreach ($repo in $Config.repos) {
        if (-not $repo.ContainsKey('ports') -or (Get-PortShapeProblem -Repo $repo)) { continue }
        foreach ($brick in $repo.ports.Keys) {
            [pscustomobject]@{ Repo = $repo.name; Brick = [string] $brick; Port = [int] "$($repo.ports[$brick])"; Source = 'repos.yaml' }
        }
    }
    $known = @($Config.repos | ForEach-Object { Get-RepoPath $_ $Root })
    foreach ($dir in Get-ChildItem -LiteralPath $Root -Directory -ErrorAction SilentlyContinue) {
        if ($dir.FullName.TrimEnd('\', '/') -in $known) { continue }
        foreach ($brick in $script:PortOffsets.Keys) {
            $port = Get-DeclaredPort $brick $dir.FullName
            if ($port) { [pscustomobject]@{ Repo = $dir.Name; Brick = $brick; Port = $port; Source = 'disque' } }
        }
    }
}

function Get-NextPortBlock {
    # Premier port du premier bloc libre à partir de 5200.
    param(
        [Parameter(Mandatory)] $Config,
        [string] $Root = (Get-ServicesRoot)
    )
    $used = @(Get-PortUsage -Config $Config -Root $Root | Where-Object Port -ge $script:PortBase |
            ForEach-Object { [math]::Floor(($_.Port - $script:PortBase) / $script:PortBlockSize) })
    $k = 0
    while ($used -contains $k) { $k++ }
    $script:PortBase + $k * $script:PortBlockSize
}

function Get-ProjectPorts {
    # Ports des briques présentes dans l'archi, à leur décalage dans le bloc.
    param(
        [Parameter(Mandatory)] [int] $Block,
        [Parameter(Mandatory)] $Archi
    )
    $ports = [ordered]@{}
    if ($Archi.Frontend -ne 'none') { $ports.front = $Block + $script:PortOffsets.front }
    if ($Archi.Backend -ne 'none') { $ports.back = $Block + $script:PortOffsets.back }
    if ($Archi.Postgres) { $ports.db = $Block + $script:PortOffsets.db }
    $ports
}

function New-PortProblem([string] $Level, [string] $Message) { [pscustomobject]@{ Level = $Level; Message = $Message } }

function Test-PortRegistry {
    # Problèmes du registre des ports : clé ports illisible, brique inconnue, ports hors de leur bloc, port pris deux fois,
    # front, back ou base qui ne démarre pas sur le port de repos.yaml. Renvoie des objets { Level ; Message }, rien si tout va bien :
    # FAIL pour une erreur du registre, WARN pour une brique pas encore passée sur son port.
    param(
        [Parameter(Mandatory)] $Config,
        [string] $Root = (Get-ServicesRoot)
    )
    foreach ($repo in $Config.repos) {
        $shape = Get-PortShapeProblem -Repo $repo
        if ($shape) { New-PortProblem FAIL $shape }
    }
    $usage = @(Get-PortUsage -Config $Config -Root $Root)
    foreach ($group in $usage | Where-Object Source -eq 'repos.yaml' | Group-Object Repo) {
        $unknown = @($group.Group | Where-Object { $_.Brick -notin $script:PortOffsets.Keys })
        foreach ($u in $unknown) { New-PortProblem FAIL "$($group.Name) : brique « $($u.Brick) » inconnue (briques : $($script:PortOffsets.Keys -join ', '))." }
        if ($unknown) { continue }
        $bases = @($group.Group | ForEach-Object { $_.Port - $script:PortOffsets[$_.Brick] } | Select-Object -Unique)
        if ($bases.Count -ne 1 -or $bases[0] -lt $script:PortBase -or ($bases[0] - $script:PortBase) % $script:PortBlockSize) {
            New-PortProblem FAIL "$($group.Name) : ports $(($group.Group | ForEach-Object { "$($_.Brick) $($_.Port)" }) -join ', ') hors d'un bloc de $($script:PortBlockSize) à partir de $($script:PortBase) (front +0, back +1, db +2)."
        }
    }
    foreach ($group in $usage | Group-Object Port | Where-Object Count -gt 1) {
        New-PortProblem FAIL "port $($group.Name) pris plusieurs fois : $(($group.Group | ForEach-Object { "$($_.Repo) ($($_.Brick), $($_.Source))" }) -join ', ')."
    }
    foreach ($repo in $Config.repos) {
        if (-not $repo.ContainsKey('ports') -or (Get-PortShapeProblem -Repo $repo)) { continue }
        $path = Get-RepoPath $repo $Root
        if (-not (Test-Path -LiteralPath $path -PathType Container)) { continue }
        foreach ($brick in $script:PortOffsets.Keys) {
            if (-not $repo.ports.Contains($brick)) { continue }
            $declared = Get-DeclaredPort $brick $path
            if ($declared -and $declared -ne [int] $repo.ports[$brick]) {
                $label = if ($brick -eq 'db') { 'la base' } else { "le $brick" }
                New-PortProblem WARN "$($repo.name) : $label démarre sur $declared, repos.yaml lui donne $($repo.ports[$brick])."
            }
        }
    }
}

function Resolve-LaunchScript {
    # Chemin du scripts/launch.ps1 d'une app : son dossier vient de repos.yaml, sinon services/<app> (projet -Local).
    param(
        [Parameter(Mandatory)] [string] $App,
        [Parameter(Mandatory)] $Config,
        [string] $Root = (Get-ServicesRoot)
    )
    if ($App -cnotmatch '^[a-z][a-z0-9-]*$') { throw "« $App » n'est pas un nom de projet." }
    $repo = @($Config.repos | Where-Object { $_.name -eq $App }) | Select-Object -First 1
    if ($repo) {
        if ($repo.status -ne 'active') { throw "« $App » est « $($repo.status) » dans repos.yaml : rien à lancer." }
        if ($repo.kind -notin $script:LaunchKinds) {
            throw "« $App » est de type « $($repo.kind) » : seuls les types $($script:LaunchKinds -join ', ') ont un lanceur."
        }
        $path = $repo.fullPath
    }
    else {
        $path = Join-Path $Root $App
    }
    if (-not (Test-Path -LiteralPath $path -PathType Container)) {
        throw "$path absent : ni cloné (pull-all.ps1), ni généré (new-project.ps1)."
    }
    $launch = Join-Path $path 'scripts' 'launch.ps1'
    if (-not (Test-Path -LiteralPath $launch -PathType Leaf)) {
        throw "« $App » n'a pas de scripts/launch.ps1 : rien à lancer, ou harness antérieur à v0.6.0."
    }
    $launch
}

function Get-CsprojVersion([string] $Dir, [string] $Path) {
    # Version d'un paquet .NET (NuGet ou image) : l'unique .csproj du dossier, et, comme le sed de la CI,
    # la première ligne qui porte <Version>…</Version>, sans attribut.
    $projects = @(Get-ChildItem -LiteralPath $Dir -Filter '*.csproj' -File)
    if ($projects.Count -ne 1) { throw "un seul .csproj attendu dans « $Path » ($($projects.Count) trouvé(s))." }
    Get-Content -LiteralPath $projects[0].FullName |
        ForEach-Object { if ($_ -cmatch '<Version>(.*)</Version>') { $Matches[1] } } | Select-Object -First 1
}

function Get-LibPackage {
    # Paquet de libs déclaré dans release.json, avec la version de son manifeste et son tag <id>-v<version>.
    # Mêmes règles que le job resolve du workflow publish-libs.yml du harness.
    param(
        [Parameter(Mandatory)] [string] $LibsPath,
        [Parameter(Mandatory)] [string] $Id,
        # Propriétaire GitHub de libs : une image se publie en ghcr.io/<propriétaire>/<image>.
        [string] $Owner
    )
    $releaseFile = Join-Path $LibsPath 'release.json'
    if (-not (Test-Path -LiteralPath $releaseFile -PathType Leaf)) { throw "release.json absent de $LibsPath : harness antérieur à v0.6.2 ?" }
    $packages = (Get-Content -LiteralPath $releaseFile -Raw | ConvertFrom-Json -AsHashtable)['packages']
    if ($packages -isnot [System.Collections.IDictionary]) { throw "release.json : objet « packages » attendu." }
    $ids = @($packages.Keys | Sort-Object)
    if ($Id -cnotin $ids) { throw "paquet « $Id » absent de release.json (connus : $($ids -join ', '))." }
    if ($Id -cnotmatch '^[a-z0-9][a-z0-9-]*$') { throw "paquet « $Id » : minuscules, chiffres et tirets seulement (le tag est <paquet>-v<version>)." }
    $entry = $packages[$Id]
    if ($entry -isnot [System.Collections.IDictionary]) { throw "release.json : « $Id » doit déclarer registry et path." }
    $registry, $path = "$($entry['registry'])", "$($entry['path'])"
    # Comme le workflow, qui ne connaît que « / » : une barre oblique inverse ou un segment .. sont refusés.
    if ($path.Contains('\') -or "/$path/".Contains('/../')) { throw "chemin « $path » du paquet « $Id » : pas de segment .. ni de \ ." }
    $dir = Join-Path $LibsPath $path
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { throw "dossier « $path » du paquet « $Id » introuvable." }

    $image = $null
    switch -CaseSensitive ($registry) {
        'npm' {
            if (-not $path.StartsWith('node/')) { throw "un paquet npm vit sous node/ (« $path »)." }
            if (-not (Test-Path -LiteralPath (Join-Path $LibsPath 'node' '.node-version') -PathType Leaf)) {
                throw "node/.node-version absent : la CI en lit la version de Node."
            }
            $manifest = Join-Path $dir 'package.json'
            $version = (Get-Content -LiteralPath $manifest -Raw | ConvertFrom-Json -AsHashtable)['version']
        }
        'nuget' {
            if (-not $path.StartsWith('dotnet/')) { throw "un paquet NuGet vit sous dotnet/ (« $path »)." }
            $version = Get-CsprojVersion $dir $path
        }
        'ghcr' {
            if (-not $path.StartsWith('dotnet/')) { throw "une image vit sous dotnet/ (« $path »)." }
            # Même ordre que la CI : le .csproj unique, puis le Dockerfile, puis le nom de l'image.
            $version = Get-CsprojVersion $dir $path
            # Nom exact : le runner Linux distingue la casse, Test-Path sous Windows ne le fait pas.
            if (-not @(Get-ChildItem -LiteralPath $dir -File | Where-Object Name -ceq 'Dockerfile')) { throw "Dockerfile absent de « $path »." }
            $name = $entry['image']
            if ($name -isnot [string] -or $name -cnotmatch '^[a-z0-9]+([._-][a-z0-9]+)*$') {
                throw "« image » du paquet « $Id » : minuscules, chiffres, . _ et - (ex. marblestudio-migrator)."
            }
            if (-not $Owner) { throw "propriétaire GitHub de libs requis pour nommer l'image (-Owner)." }
            $image = "ghcr.io/$($Owner.ToLowerInvariant())/$name"
        }
        default { throw "registre « $registry » inconnu pour « $Id » (npm, nuget ou ghcr)." }
    }
    if ("$version" -cnotmatch '^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$') {
        throw "version « $version » du paquet « $Id » : forme attendue x.y.z ou x.y.z-suffixe."
    }
    [pscustomobject]@{ Id = $Id; Registry = $registry; Path = $path; Version = "$version"; Tag = "$Id-v$version"; Image = $image }
}

function New-DevSecretValue {
    # Valeur aléatoire de $Bytes octets (générateur cryptographique), en base64url sans remplissage.
    param([ValidateRange(16, 128)] [int] $Bytes = 32)
    $buffer = [byte[]]::new($Bytes)
    [Security.Cryptography.RandomNumberGenerator]::Fill($buffer)
    $value = [Convert]::ToBase64String($buffer).TrimEnd('=').Replace('+', '-').Replace('/', '_')
    [Array]::Clear($buffer)
    ConvertTo-SecureString -String $value -AsPlainText -Force
}

function Get-DevSecretKeys {
    # Noms des clés d'un fichier SOPS de secrets de dev : sops chiffre les valeurs, pas les noms.
    param([Parameter(Mandatory)] [string] $File)
    if (-not (Test-Path -LiteralPath $File -PathType Leaf)) { return @() }
    @(Get-DevSecretEntries -Lines (Get-Content -LiteralPath $File)).Key
}

function Get-DevSecretEntries {
    # Clés de premier niveau d'un fichier SOPS YAML (hors section sops), entre guillemets ou non,
    # et si leur valeur est chiffrée (ENC[…]).
    param([AllowEmptyCollection()] [string[]] $Lines = @())
    foreach ($line in $Lines) {
        if ($line -match '^(?:"([^"]+)"|''([^'']+)''|([^\s#:"''][^:]*?))\s*:(.*)$') {
            $key = @($Matches[1], $Matches[2], $Matches[3]) | Where-Object { $_ } | Select-Object -First 1
            if ($key -ceq 'sops') { continue }
            [pscustomobject]@{ Key = $key; Encrypted = $Matches[4] -match '^\s*ENC\[' }
        }
    }
}

function Read-DevSecretValue {
    # Saisie masquée d'une valeur, deux fois. $Reader (prompt → SecureString) remplace Read-Host dans les tests.
    param(
        [Parameter(Mandatory)] [string] $Key,
        [scriptblock] $Reader = { param($Prompt) Read-Host -AsSecureString $Prompt }
    )
    $value = & $Reader "Valeur de $Key (saisie masquée)"
    if ($null -eq $value -or $value.Length -eq 0) { throw "valeur vide : rien n'est écrit." }
    $again = & $Reader 'Encore une fois'
    if ([Net.NetworkCredential]::new('', $value).Password -cne [Net.NetworkCredential]::new('', $again).Password) {
        throw "les deux saisies diffèrent : rien n'est écrit."
    }
    $value
}

function Assert-DevSecretTarget {
    # Vérifie qu'un secret de dev peut s'écrire (nom d'app, nom de clé, homelab, sops, clé existante),
    # avant même de demander sa valeur. Rend le fichier visé.
    param(
        [Parameter(Mandatory)] [string] $App,
        [Parameter(Mandatory)] [string] $Key,
        [switch] $Force,
        [string] $Homelab = (Join-Path (Get-ServicesRoot) 'homelab')
    )
    if ($App -cnotmatch '^[a-z][a-z0-9-]*\z') { throw "« $App » n'est pas un nom d'app : minuscules, chiffres et tirets, en commençant par une lettre." }
    if ($Key -cnotmatch '^[A-Za-z_][A-Za-z0-9_]*\z') {
        throw "« $Key » n'est pas un nom de variable d'environnement : lettres, chiffres et _, sans chiffre en tête (ex. ConnectionStrings__Default)."
    }
    if ($Key -ieq 'sops') { throw "« sops » est réservé aux métadonnées du fichier chiffré." }
    # sops laisse en clair les clés au suffixe _unencrypted ; YAML met entre guillemets ses mots réservés.
    if ($Key -imatch '_unencrypted\z') { throw "« $Key » : sops laisserait en clair une clé au suffixe _unencrypted." }
    if ($Key -imatch '^(y|yes|n|no|true|false|on|off|null)\z') { throw "« $Key » est un mot réservé de YAML : choisir un autre nom." }
    if (-not (Test-Path -LiteralPath (Join-Path $Homelab '.sops.yaml') -PathType Leaf)) {
        throw "$Homelab n'a pas de .sops.yaml : homelab non cloné (pull-all.ps1), ou pas encore de clé de poste (add-workstation-key.ps1)."
    }
    if (-not (Get-Command sops -ErrorAction SilentlyContinue)) { throw "sops est introuvable : il s'installe avec le profil admin de setup-workstation.ps1." }

    $relative = "secrets/dev/$App.sops.yaml"
    $file = Join-Path $Homelab 'secrets' 'dev' "$App.sops.yaml"
    $exists = Test-Path -LiteralPath $file -PathType Leaf
    $keys = @(Get-DevSecretKeys -File $file)
    # Variables d'environnement Windows et configuration .NET ignorent la casse : deux clés qui ne
    # diffèrent que par elle se masqueraient au lancement.
    $clash = @($keys | Where-Object { $_ -ieq $Key -and $_ -cne $Key })
    if ($clash) { throw "$relative contient déjà $($clash[0]), qui ne diffère de $Key que par la casse : garder un seul nom." }
    $replaced = $Key -cin $keys
    if ($replaced -and -not $Force) { throw "$Key existe déjà dans $relative : -Force pour le remplacer." }
    [pscustomobject]@{ File = $file; Relative = $relative; Exists = $exists; Replaced = $replaced }
}

function Set-DevSecret {
    # Écrit un secret de dev dans homelab/secrets/dev/<App>.sops.yaml. La valeur ne passe que par
    # l'entrée standard de sops : ni fichier en clair, ni ligne de commande, ni affichage.
    # Un nouveau fichier est chiffré selon homelab/.sops.yaml (clés publiques seules) ; ajouter une
    # clé à un fichier existant demande la clé age du poste, comme toute édition sops.
    param(
        [Parameter(Mandatory)] [string] $App,
        [Parameter(Mandatory)] [string] $Key,
        [Parameter(Mandatory)] [securestring] $Value,
        [switch] $Force,
        [string] $Homelab = (Join-Path (Get-ServicesRoot) 'homelab')
    )
    $target = Assert-DevSecretTarget -App $App -Key $Key -Force:$Force -Homelab $Homelab
    $relative, $file, $exists, $replaced = $target.Relative, $target.File, $target.Exists, $target.Replaced

    $plain = [Net.NetworkCredential]::new('', $Value).Password
    if ([string]::IsNullOrEmpty($plain)) { throw "valeur vide pour $Key." }
    $OutputEncoding = [Text.UTF8Encoding]::new($false)
    Push-Location -LiteralPath $Homelab
    try {
        if ($exists) {
            $before = [IO.File]::ReadAllBytes($file)
            ConvertTo-Json -InputObject $plain -Compress | sops set --value-stdin $relative "[$(ConvertTo-Json -InputObject $Key -Compress)]"
            if ($LASTEXITCODE -ne 0) { throw "sops set a échoué (code $LASTEXITCODE) : $relative est inchangé." }
            $plaintext = @(Get-DevSecretEntries -Lines (Get-Content -LiteralPath $file) | Where-Object { -not $_.Encrypted })
            if ($plaintext) {
                [IO.File]::WriteAllBytes($file, $before)
                throw "sops a laissé en clair $($plaintext.Key -join ', ') (règle de .sops.yaml ?) : $relative est remis comme avant."
            }
        }
        else {
            # Le fichier chiffré n'est écrit qu'une fois sops réussi : jamais de fichier partiel.
            $document = ConvertTo-Json -InputObject ([ordered]@{ $Key = $plain }) -Compress
            $encrypted = $document | sops encrypt --filename-override $relative --input-type json --output-type yaml
            if ($LASTEXITCODE -ne 0) { throw "sops encrypt a échoué (code $LASTEXITCODE) : $relative n'est pas créé." }
            $text = (@($encrypted) -join "`n") + "`n"
            if ($text -cnotmatch '(?m)^sops:') { throw "sops encrypt n'a pas rendu de fichier chiffré : $relative n'est pas créé." }
            $plaintext = @(Get-DevSecretEntries -Lines @($encrypted) | Where-Object { -not $_.Encrypted })
            if ($plaintext -or -not @(Get-DevSecretEntries -Lines @($encrypted))) {
                throw "sops encrypt a laissé une valeur en clair (règle de .sops.yaml ?) : $relative n'est pas créé."
            }
            New-Item -ItemType Directory -Force (Split-Path $file) | Out-Null
            [IO.File]::WriteAllText($file, $text, [Text.UTF8Encoding]::new($false))
        }
    }
    finally {
        Pop-Location
        $plain = $null
    }
    [pscustomobject]@{ File = $file; Relative = $relative; Key = $Key; Created = -not $exists; Replaced = $replaced }
}

Export-ModuleMember -Function Get-ServicesRoot, Read-ReposConfig, Update-SessionPath, Get-ToolVersion, Get-UpgradeHint,
    Test-ProjectName, Get-AcceptedArchi, Resolve-ProjectArchi, Get-BrickData, Read-CopierAnswers, Get-ProjectBricks, Resolve-ProjectState, Get-UpdatePlan, Get-UpdateRefusal, Get-LatestTag, Compare-BrickVersion, Get-BrickVersions, Test-CommitSubject, Get-PackageUses, Get-RepoAudit, Open-PackageIssue, Select-SyncTarget, Test-SyncFailed, Get-TemplateSync, Invoke-TemplateUpdate, Invoke-RepoSync, Resolve-AddTarget, Get-AddPlan, Update-RepoEntryText, Get-ProjectChanges, Get-HarnessDrift, Resolve-ManifestConflict, Assert-NoConflict, Invoke-CopierUpdate, Format-RepoEntry, Resolve-LaunchScript, Get-LibPackage,
    New-DevSecretValue, Get-DevSecretKeys, Get-DevSecretEntries, Read-DevSecretValue, Assert-DevSecretTarget, Set-DevSecret,
    Get-DeclaredFrontPort, Get-DeclaredBackPort, Get-DeclaredDbPort, Get-PortUsage, Get-NextPortBlock, Get-ProjectPorts, Test-PortRegistry
