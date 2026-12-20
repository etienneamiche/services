#Requires -Version 7.4
<#
.SYNOPSIS
    Installe et vérifie les outils du poste pour l'écosystème `services`.

.DESCRIPTION
    Idempotent : peut être relancé sans risque, il n'installe que ce qui manque.
    Voir STARTUP.md pour le déroulé complet.

.PARAMETER Role
    dev   : outils de développement, sans accès à l'infra.
    admin : dev + sops, age, kubectl, tofu, les outils du lint d'infra (tflint, kubeconform,
            yamllint, ansible-lint), Ansible (WSL) et la clé age du poste.

.PARAMETER Check
    N'installe rien : affiche seulement l'état du poste.

.PARAMETER Upgrade
    Met aussi à jour les outils présents mais sous la version minimale.

.EXAMPLE
    ./scripts/setup-workstation.ps1 -Check
    ./scripts/setup-workstation.ps1 -Role admin -WhatIf
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [ValidateSet('dev', 'admin')] [string] $Role = 'dev',
    [switch] $Check,
    [switch] $Upgrade,
    # Renvoie les résultats (objets) au lieu de les afficher : utilisé par harness-doctor.ps1.
    [switch] $PassThru
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib' 'Services.psm1') -Force

# Name : nom affiché · Cmd : exécutable · Min : version minimale · Roles : profils concernés
# Source : winget:<id> | uvtool:<paquet> | dotnettool:<paquet> | manual:<instruction>
# Requires : outil et version dont l'installation a besoin (facultatif)
$tools = @(
    @{ Name = 'git';       Cmd = 'git';       Min = '2.45';  Roles = 'dev', 'admin'; Source = 'winget:Git.Git' }
    @{ Name = 'gh';        Cmd = 'gh';        Min = '2.60';  Roles = 'dev', 'admin'; Source = 'winget:GitHub.cli' }
    @{ Name = 'uv';        Cmd = 'uv';        Min = '0.5';   Roles = 'dev', 'admin'; Source = 'winget:astral-sh.uv' }
    @{ Name = 'copier';    Cmd = 'copier';    Min = '9.4';   Roles = 'dev', 'admin'; Source = 'uvtool:copier' }
    @{ Name = 'node';      Cmd = 'node';      Min = '24.0';  Roles = 'dev', 'admin'; Source = 'winget:OpenJS.NodeJS.LTS' }
    # pnpm par winget : Node 25 et suivants ne livrent plus corepack. Chaque projet fixe sa version par `packageManager`.
    @{ Name = 'pnpm';      Cmd = 'pnpm';      Min = '10.0';  Roles = 'dev', 'admin'; Source = 'winget:pnpm.pnpm' }
    # SDK le plus récent présent (`dotnet --version` hors d'un dossier qui a un global.json).
    @{ Name = 'dotnet';    Cmd = 'dotnet';    Min = '11.0';  Roles = 'dev', 'admin'; Source = 'winget:Microsoft.DotNet.SDK.11' }
    # Serveur de langage du plugin csharp-lsp (cadrage §6). Exige le SDK 11 : placé après dotnet.
    @{ Name = 'csharp-ls'; Cmd = 'csharp-ls'; Min = '0.29';  Roles = 'dev', 'admin'; Source = 'dotnettool:csharp-ls'; Requires = @{ Cmd = 'dotnet'; Min = '11.0' } }
    @{ Name = 'docker';    Cmd = 'docker';    Min = '27.0';  Roles = 'dev', 'admin'; Source = 'winget:Docker.DockerDesktop' }
    @{ Name = 'gitleaks';  Cmd = 'gitleaks';  Min = '8.18';  Roles = 'dev', 'admin'; Source = 'winget:Gitleaks.Gitleaks'; Args = @('version') }
    @{ Name = 'git-cliff'; Cmd = 'git-cliff'; Min = '2.0';   Roles = 'dev', 'admin'; Source = 'winget:orhun.git-cliff' }
    @{ Name = 'codegraph'; Cmd = 'codegraph'; Min = '1.6';   Roles = 'dev', 'admin'; Source = 'manual:irm https://raw.githubusercontent.com/colbymchenry/codegraph/main/install.ps1 | iex' }
    @{ Name = 'claude';    Cmd = 'claude';    Min = '2.1';   Roles = 'dev', 'admin'; Source = 'manual:irm https://claude.ai/install.ps1 | iex' }
    @{ Name = 'sops';      Cmd = 'sops';      Min = '3.9';   Roles = 'admin';        Source = 'winget:SecretsOPerationS.SOPS' }
    @{ Name = 'age';       Cmd = 'age';       Min = '1.3';   Roles = 'admin';        Source = 'winget:FiloSottile.age' }
    @{ Name = 'kubectl';   Cmd = 'kubectl';   Min = '1.30';  Roles = 'admin';        Source = 'winget:Kubernetes.kubectl'; Args = @('version', '--client') }
    @{ Name = 'tofu';      Cmd = 'tofu';      Min = '1.8';   Roles = 'admin';        Source = 'winget:OpenTofu.Tofu' }
    # Lint d'infra en fin de tour (module infra du harness) ; ansible-lint vit dans WSL (section 4).
    # Env : variables posées le temps de lire la version. Sans celle-ci, `tflint --version` demande à
    # GitHub s'il existe une version plus récente, même hors ligne.
    @{ Name = 'tflint';    Cmd = 'tflint';    Min = '0.50';  Roles = 'admin';        Source = 'winget:TerraformLinters.tflint'; Env = @{ TFLINT_DISABLE_VERSION_CHECK = '1' } }
    @{ Name = 'kubeconform'; Cmd = 'kubeconform'; Min = '0.6'; Roles = 'admin';      Source = 'winget:YannHamon.kubeconform'; Args = @('-v') }
    @{ Name = 'yamllint';  Cmd = 'yamllint';  Min = '1.35';  Roles = 'admin';        Source = 'uvtool:yamllint' }
)

$psModules = @(
    @{ Name = 'powershell-yaml'; Min = '0.4' }
    @{ Name = 'Pester';          Min = '5.5' }
)

$results = [System.Collections.Generic.List[object]]::new()
function Add-Result([string] $Item, [string] $State, [string] $Detail) {
    $results.Add([pscustomobject]@{ Element = $Item; Etat = $State; Detail = $Detail })
}

# Version d'un outil, avec ses variables Env posées le temps de l'appel seulement.
function Get-Version($tool, [string[]] $VersionArgs) {
    $vars = if ($tool.ContainsKey('Env')) { $tool.Env } else { @{} }
    $saved = @{}
    foreach ($k in $vars.Keys) { $saved[$k] = [Environment]::GetEnvironmentVariable($k); [Environment]::SetEnvironmentVariable($k, $vars[$k]) }
    try { Get-ToolVersion -Command $tool.Cmd -VersionArgs $VersionArgs }
    finally { foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) } }
}

# Code de sortie du dernier winget lancé pour chaque outil : le bilan distingue un échec de winget
# d'une installation réussie mais masquée par une autre copie de l'outil.
$script:wingetExit = @{}

function Install-Tool($tool) {
    $kind, $target = $tool.Source -split ':', 2
    switch ($kind) {
        'winget' {
            # Mise à jour seulement si winget connaît l'outil sous cet identifiant : un Node posé par
            # OpenJS.NodeJS.22, par exemple, ne se met pas à jour par OpenJS.NodeJS.LTS, il s'installe par-dessus.
            if ($PSCmdlet.ShouldProcess($target, 'winget install ou upgrade')) {
                winget list --id $target --exact --disable-interactivity *> $null
                $verb = if ($LASTEXITCODE -eq 0) { 'upgrade' } else { 'install' }
                winget $verb --id $target --exact --silent --accept-package-agreements --accept-source-agreements --disable-interactivity | Out-Host
                $script:wingetExit[$tool.Name] = $LASTEXITCODE
                Update-SessionPath
            }
        }
        'uvtool' {
            if ($PSCmdlet.ShouldProcess($target, 'uv tool install')) {
                uv tool install --upgrade $target | Out-Host
                Update-SessionPath
            }
        }
        'dotnettool' {
            if ($PSCmdlet.ShouldProcess($target, 'dotnet tool install ou update --global')) {
                $verb = if (dotnet tool list --global | Select-String -Pattern "^$([regex]::Escape($target))\s" -Quiet) { 'update' } else { 'install' }
                dotnet tool $verb --global $target | Out-Host
                Update-SessionPath
            }
        }
        'manual' { }
    }
}

# --- 1. Outils ------------------------------------------------------------------
foreach ($tool in $tools | Where-Object { $_.Roles -contains $Role }) {
    $versionArgs = if ($tool.ContainsKey('Args')) { $tool.Args } else { @('--version') }
    $current = Get-Version $tool $versionArgs
    $min = [version] $tool.Min
    $isManual = $tool.Source.StartsWith('manual:')

    $needsAction = (-not $current) -or ($Upgrade -and $current -lt $min)

    # Prérequis absent ou trop ancien (SDK .NET 11 pour csharp-ls) : l'installation échouerait, ou
    # s'arrêterait si la commande manque. On le dit, sans rien lancer.
    if ($tool.ContainsKey('Requires') -and ((-not $current) -or $current -lt $min)) {
        $required = Get-ToolVersion -Command $tool.Requires.Cmd
        if (-not $required -or $required -lt [version] $tool.Requires.Min) {
            $found = if ($required) { "$required" } else { 'absent' }
            Add-Result $tool.Name 'FAIL' "exige $($tool.Requires.Cmd) $($tool.Requires.Min) ou plus ($found) : relancer avec -Upgrade"
            continue
        }
    }

    if ($needsAction -and -not $Check -and -not $isManual) {
        Install-Tool $tool
        $current = Get-Version $tool $versionArgs
    }

    if (-not $current) {
        $hint = if ($isManual) { $tool.Source.Substring(7) } else { $tool.Source }
        Add-Result $tool.Name 'FAIL' "absent → $hint"
    }
    elseif ($current -lt $min) {
        # Une mise à jour qui n'a rien changé : la commande trouvée vient d'ailleurs (pnpm par son
        # installeur autonome, par exemple) et passe avant celle de winget dans le PATH.
        $hint = Get-UpgradeHint -WingetExit $script:wingetExit[$tool.Name] -CommandPath (Get-Command $tool.Cmd).Source
        Add-Result $tool.Name 'WARN' "$current < $min ($hint)"
    }
    else {
        Add-Result $tool.Name 'OK' "$current"
    }
}

# Les outils installés par `uv tool` doivent être dans le PATH.
if (Get-Command uv -ErrorAction SilentlyContinue) {
    $uvBin = (uv tool dir --bin).Trim()
    if (($env:Path -split ';') -notcontains $uvBin) {
        if (-not $Check -and $PSCmdlet.ShouldProcess($uvBin, 'uv tool update-shell')) {
            uv tool update-shell | Out-Host
            Update-SessionPath
        }
        else {
            Add-Result 'PATH uv' 'WARN' "$uvBin absent du PATH (uv tool update-shell)"
        }
    }
}

# Les outils globaux de dotnet (csharp-ls) doivent être dans le PATH. L'installeur du SDK l'y ajoute
# d'ordinaire ; on ne fait que le signaler.
if (Get-Command dotnet -ErrorAction SilentlyContinue) {
    $dotnetTools = Join-Path $HOME '.dotnet' 'tools'
    if (($env:Path -split ';' | ForEach-Object { $_.TrimEnd('\') }) -notcontains $dotnetTools) {
        Add-Result 'PATH dotnet' 'WARN' "$dotnetTools absent du PATH (l'ajouter au PATH utilisateur)"
    }
}

# --- 2. Modules PowerShell --------------------------------------------------------
foreach ($module in $psModules) {
    $installed = Get-Module -ListAvailable -Name $module.Name |
        Sort-Object Version -Descending | Select-Object -First 1
    if ((-not $installed -or $installed.Version -lt [version] $module.Min) -and -not $Check) {
        if ($PSCmdlet.ShouldProcess($module.Name, 'Install-PSResource')) {
            Install-PSResource -Name $module.Name -Scope CurrentUser -TrustRepository -Reinstall:($null -ne $installed)
            $installed = Get-Module -ListAvailable -Name $module.Name |
                Sort-Object Version -Descending | Select-Object -First 1
        }
    }
    if (-not $installed) { Add-Result "module $($module.Name)" 'FAIL' 'absent' }
    elseif ($installed.Version -lt [version] $module.Min) { Add-Result "module $($module.Name)" 'WARN' "$($installed.Version) < $($module.Min)" }
    else { Add-Result "module $($module.Name)" 'OK' "$($installed.Version)" }
}

# --- 3. Git -----------------------------------------------------------------------
$root = Get-ServicesRoot
$gitName = git -C $root config user.name
$gitEmail = git -C $root config user.email
if (-not $gitName -or -not $gitEmail) {
    Add-Result 'git identité' 'WARN' "user.name='$gitName' user.email='$gitEmail' (voir STARTUP.md §Identité Git)"
}
else {
    Add-Result 'git identité' 'OK' "$gitName <$gitEmail>"
}
if ((git config --global core.longpaths) -ne 'true' -and -not $Check) {
    if ($PSCmdlet.ShouldProcess('core.longpaths', 'git config --global')) {
        git config --global core.longpaths true
    }
}
if ((git config --global core.longpaths) -eq 'true') { Add-Result 'git longpaths' 'OK' 'true' }
else { Add-Result 'git longpaths' 'WARN' 'git config --global core.longpaths true (chemins > 260 caractères)' }

if (Get-Command gh -ErrorAction SilentlyContinue) {
    gh auth status *> $null
    if ($LASTEXITCODE -eq 0) { Add-Result 'gh auth' 'OK' (gh api user --jq .login) }
    else { Add-Result 'gh auth' 'FAIL' 'gh auth login -p ssh -s project (à faire soi-même)' }

    # Git passe par SSH : aucun identifiant HTTPS à stocker.
    if ((gh config get git_protocol) -ne 'ssh' -and -not $Check -and $PSCmdlet.ShouldProcess('gh git_protocol', 'ssh')) {
        gh config set git_protocol ssh
    }
    if ((gh config get git_protocol) -eq 'ssh') { Add-Result 'gh protocole' 'OK' 'ssh' }
    else { Add-Result 'gh protocole' 'WARN' 'gh config set git_protocol ssh' }
}

$sshTest = ssh -T -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new git@github.com 2>&1 | Out-String
if ($sshTest -match 'successfully authenticated') { Add-Result 'ssh github' 'OK' 'clé reconnue' }
else { Add-Result 'ssh github' 'FAIL' 'aucune clé SSH reconnue par GitHub (voir STARTUP.md §6)' }

if ((git config --global credential.helper) -eq 'store') {
    Add-Result 'git credentials' 'WARN' 'credential.helper=store garde un jeton en clair dans ~/.git-credentials (voir STARTUP.md §6)'
}

# --- 4. Admin : clé age et Ansible ------------------------------------------------
if ($Role -eq 'admin') {
    # Emplacement lu par défaut par sops sous Windows.
    $ageKey = Join-Path $env:APPDATA 'sops' 'age' 'keys.txt'
    if (-not (Test-Path $ageKey) -and -not $Check -and (Get-Command age-keygen -ErrorAction SilentlyContinue)) {
        if ($PSCmdlet.ShouldProcess($ageKey, 'age-keygen')) {
            New-Item -ItemType Directory -Force (Split-Path $ageKey) | Out-Null
            # Clé classique : age 1.4 crée par défaut une clé post-quantique, qu'age refuse de mêler
            # aux clés classiques des autres postes. L'option existe depuis age 1.3.
            age-keygen -pq=false -o $ageKey 2>$null
        }
    }
    if ((Test-Path $ageKey) -and -not (Get-Command age-keygen -ErrorAction SilentlyContinue)) {
        Add-Result 'clé age' 'WARN' 'présente, mais age-keygen manque : clé publique illisible (installer age)'
    }
    elseif (Test-Path $ageKey) {
        $publicKey = age-keygen -y $ageKey
        if ($publicKey -match '^age1[0-9a-z]{58}$') { Add-Result 'clé age' 'OK' "publique : $publicKey (→ add-workstation-key.ps1)" }
        else { Add-Result 'clé age' 'FAIL' 'pas une clé classique, incompatible avec celles des autres postes (voir STARTUP.md §8)' }
    }
    else {
        Add-Result 'clé age' 'FAIL' "absente : $ageKey"
    }

    # Ansible ne tourne pas sous Windows : il vit dans WSL Ubuntu, installé par uv (sans sudo),
    # avec ansible-lint pour le lint en fin de tour.
    # --exec : sinon wsl.exe interprète lui-même les `$` de la commande.
    $env:WSL_UTF8 = '1'
    foreach ($wslTool in @{ Name = 'ansible'; Cmd = 'ansible-playbook'; Package = 'ansible-core' }, @{ Name = 'ansible-lint'; Cmd = 'ansible-lint'; Package = 'ansible-lint' }) {
        $found = wsl -d Ubuntu --exec bash -lc "command -v $($wslTool.Cmd)" 2>$null
        if (-not $found -and -not $Check -and $PSCmdlet.ShouldProcess('WSL Ubuntu', "uv tool install $($wslTool.Package)")) {
            wsl -d Ubuntu --exec bash -lc "command -v uv >/dev/null || curl -LsSf https://astral.sh/uv/install.sh | sh; `"`$HOME/.local/bin/uv`" tool install $($wslTool.Package)" | Out-Host
            $found = wsl -d Ubuntu --exec bash -lc "command -v $($wslTool.Cmd)" 2>$null
        }
        if ($LASTEXITCODE -eq 0 -and $found) { Add-Result "$($wslTool.Name) (WSL)" 'OK' $found }
        else { Add-Result "$($wslTool.Name) (WSL)" 'FAIL' 'absent dans WSL Ubuntu (voir STARTUP.md §Ansible)' }
    }
}

# --- Bilan ------------------------------------------------------------------------
if ($PassThru) { return $results }
$results | Format-Table -AutoSize | Out-Host
$failed = @($results | Where-Object Etat -eq 'FAIL').Count
$warned = @($results | Where-Object Etat -eq 'WARN').Count
Write-Host ("Profil {0} : {1} échec(s), {2} avertissement(s)." -f $Role, $failed, $warned)
if ($failed -gt 0) { exit 1 }
