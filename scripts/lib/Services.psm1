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

# Archis acceptées par new-project.ps1 (cadrage §3). Les autres lignes du tableau arrivent en phase 6.
$script:AcceptedArchis = @(
    [ordered]@{ Name = 'React seul'; Frontend = 'react'; Backend = 'none'; Postgres = $false; Auth = 'none'; Modules = @('react') }
)

# Types de dépôt qui reçoivent scripts/launch.ps1 du harness (même condition que son dossier dans le template).
$script:LaunchKinds = @('app', 'game', 'sandbox', 'libs')

# Dossiers de la racine qu'un projet ne peut pas prendre.
$script:ReservedNames = @('drafts', 'scripts', 'docs', 'site')

function Test-ProjectName {
    # Renvoie la raison du refus d'un nom de projet, ou $null s'il est libre (repos.yaml et disque).
    param(
        [Parameter(Mandatory)] [AllowEmptyString()] [string] $Name,
        [Parameter(Mandatory)] $Config,
        [string] $Root = (Get-ServicesRoot)
    )
    if ($Name -cnotmatch '^[a-z][a-z0-9-]*$') { return "« $Name » : minuscules, chiffres et tirets, en commençant par une lettre." }
    if ($Name -in $script:ReservedNames) { return "« $Name » est un dossier réservé de la racine services." }
    if (@($Config.repos | Where-Object { $_.name -eq $Name })) { return "« $Name » est déjà dans repos.yaml." }
    $path = Join-Path $Root $Name
    if (Test-Path -LiteralPath $path) { return "$path existe déjà." }
    $null
}

function Resolve-ProjectArchi {
    # Renvoie l'archi acceptée (avec ses modules du harness), ou lève une erreur si elle n'existe pas encore.
    param(
        [string] $Frontend = 'react',
        [string] $Backend = 'none',
        [bool] $Postgres = $false,
        [string] $Auth = 'none'
    )
    $match = $script:AcceptedArchis | Where-Object {
        $_.Frontend -eq $Frontend -and $_.Backend -eq $Backend -and $_.Postgres -eq $Postgres -and $_.Auth -eq $Auth
    } | Select-Object -First 1
    if (-not $match) {
        $names = ($script:AcceptedArchis | ForEach-Object { "« $($_.Name) »" }) -join ', '
        throw "Archi non disponible (frontend: $Frontend, backend: $Backend, postgres: $($Postgres.ToString().ToLower()), auth: $Auth) : seule $names existe en phase 5, les autres arrivent en phase 6."
    }
    $match
}

function Format-RepoEntry {
    # Entrée repos.yaml d'une app créée par new-project.ps1, ajoutée en texte pour garder les commentaires du fichier.
    param(
        [Parameter(Mandatory)] [string] $Name,
        [Parameter(Mandatory)] [string] $Theme,
        [Parameter(Mandatory)] $Archi
    )
    @(
        "  - name: $Name"
        '    kind: app'
        '    visibility: private'
        '    status: active'
        "    theme: $Theme"
        "    archi: { frontend: $($Archi.Frontend), backend: $($Archi.Backend), postgres: $($Archi.Postgres.ToString().ToLower()), auth: $($Archi.Auth) }"
    ) -join "`n"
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

Export-ModuleMember -Function Get-ServicesRoot, Read-ReposConfig, Update-SessionPath, Get-ToolVersion, Get-UpgradeHint,
    Test-ProjectName, Resolve-ProjectArchi, Format-RepoEntry, Resolve-LaunchScript
