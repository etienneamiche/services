#Requires -Version 7.4

<#
.SYNOPSIS
    Doctor du harness pour ce dépôt : tout est-il en place et fonctionnel ?

.PARAMETER Fix
    Applique les réparations sans risque (hook Git, .gitignore, plugins, index codegraph).

.PARAMETER Deep
    Lance aussi les autotests Pester des hooks (.harness/tests).

.PARAMETER Offline
    Ne vérifie pas la dernière version publiée du harness (pas d'accès réseau).

.PARAMETER Quiet
    N'affiche que le bilan. Le code de sortie vaut 1 s'il y a au moins un FAIL.
#>
[CmdletBinding()]
param([switch] $Fix, [switch] $Deep, [switch] $Offline, [switch] $Quiet)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$root = (Resolve-Path (Join-Path $PSScriptRoot '..' '..')).Path
$config = Get-Content (Join-Path $root '.harness' 'harness.json') -Raw | ConvertFrom-Json -AsHashtable
$results = [System.Collections.Generic.List[object]]::new()
function Add-Result([string] $Item, [string] $State, [string] $Detail = '') {
    $results.Add([pscustomobject]@{ Controle = $Item; Etat = $State; Detail = $Detail })
}

# --- Version ----------------------------------------------------------------------
$versionModule = Join-Path $root '.harness' 'hooks' 'HarnessVersion.psm1'
$hasVersion = Test-Path -LiteralPath $versionModule
if ($hasVersion) { Import-Module $versionModule -Force }
$harness = $hasVersion ? (Get-HarnessSource $root) : @{ Version = ''; Source = '' }
$version, $source = $harness.Version, $harness.Source
if (-not $hasVersion) { Add-Result 'version' 'FAIL' '.harness/hooks/HarnessVersion.psm1 absent' }
elseif (-not $version) { Add-Result 'version' 'FAIL' '.copier-answers.harness.yml illisible' }
elseif ($Offline -or -not $source) { Add-Result 'version' 'OK' "$version (dernière version non vérifiée)" }
else {
    $url = $source -replace '^gh:', 'https://github.com/'
    $tags = @(git ls-remote --tags --refs $url 2>$null | ForEach-Object { ($_ -split 'refs/tags/')[1] } |
        Where-Object { $_ -match '^v\d+\.\d+\.\d+$' } | Sort-Object { [version]($_.TrimStart('v')) })
    $latest = $tags | Select-Object -Last 1
    if ($latest) {
        $cache = Get-LatestVersionCache $source
        New-Item -ItemType Directory -Force (Split-Path $cache) | Out-Null
        @{ version = $latest } | ConvertTo-Json | Set-Content $cache
    }
    if (-not $latest) { Add-Result 'version' 'WARN' "$version (dépôt source injoignable : $url)" }
    else {
        switch (Compare-HarnessVersion $version $latest) {
            'late' { Add-Result 'version' 'WARN' "$version, dernière version : $latest (scripts/harness-sync.ps1)" }
            'current' { Add-Result 'version' 'OK' "$version (à jour)" }
            'ahead' { Add-Result 'version' 'OK' "$version (en avance sur $latest)" }
            default { Add-Result 'version' 'OK' "$version (version inconnue, dernière version : $latest)" }
        }
    }
}

# --- Intégrité des fichiers du harness -------------------------------------------
$manifestPath = Join-Path $root '.harness' 'manifest.json'
if (-not (Test-Path (Join-Path $PSScriptRoot 'write-manifest.ps1'))) { Add-Result 'fichiers du harness' 'FAIL' '.harness/tools/write-manifest.ps1 absent (le restaurer par Git)' }
elseif (-not (Test-Path $manifestPath)) { Add-Result 'fichiers du harness' 'FAIL' 'manifest.json absent (.harness/tools/post-install.ps1)' }
else {
    $expected = Get-Content $manifestPath -Raw | ConvertFrom-Json -AsHashtable
    $actual = & (Join-Path $PSScriptRoot 'write-manifest.ps1') -Print
    $modified = @($expected.Keys | Where-Object { $actual.Contains($_) -and $actual[$_] -ne $expected[$_] })
    $missing = @($expected.Keys | Where-Object { -not $actual.Contains($_) })
    $extra = @($actual.Keys | Where-Object { -not $expected.ContainsKey($_) })
    if ($modified -or $missing) {
        $parts = @()
        if ($modified) { $parts += "modifiés : $($modified -join ', ')" }
        if ($missing) { $parts += "absents : $($missing -join ', ')" }
        Add-Result 'fichiers du harness' 'FAIL' "$($parts -join ' ; ') (restaurer : copier recopy)"
    }
    elseif ($extra) { Add-Result 'fichiers du harness' 'WARN' "fichiers ajoutés hors harness : $($extra -join ', ')" }
    else { Add-Result 'fichiers du harness' 'OK' "$($expected.Count) fichiers intacts" }
}

# --- Hooks Claude Code ------------------------------------------------------------
$settings = Get-Content (Join-Path $root '.claude' 'settings.json') -Raw | ConvertFrom-Json -AsHashtable
$events = 'SessionStart', 'UserPromptSubmit', 'PreToolUse', 'PostToolUse', 'Stop'
$wired = @($events | Where-Object {
    $settings.hooks.ContainsKey($_) -and (($settings.hooks[$_] | ConvertTo-Json -Depth 10) -match 'dispatch\.ps1')
})
if ($wired.Count -eq $events.Count) { Add-Result 'hooks Claude Code' 'OK' "$($events.Count) événements branchés" }
else { Add-Result 'hooks Claude Code' 'FAIL' "non branchés : $(($events | Where-Object { $wired -notcontains $_ }) -join ', ')" }

# Les réglages du poste s'ajoutent à settings.json : ils peuvent couper les hooks, ou une partie des règles.
$overrides = foreach ($file in (Join-Path $root '.claude' 'settings.local.json'), (Join-Path $HOME '.claude' 'settings.json')) {
    if (-not (Test-Path $file)) { continue }
    $local = Get-Content $file -Raw | ConvertFrom-Json -AsHashtable -ErrorAction SilentlyContinue
    if (-not $local) { continue }
    $names = @(if ($local.disableAllHooks) { 'disableAllHooks' }) + @('HARNESS_HOOK_PROFILE', 'HARNESS_DISABLED_HOOKS' | Where-Object { $local.env -and $local.env.ContainsKey($_) })
    if ($names) { "$($names -join ', ') dans $file" }
}
if ($overrides) { Add-Result 'garde-fous' 'WARN' "$($overrides -join ' ; ')" }
else { Add-Result 'garde-fous' 'OK' 'aucun réglage local ne les coupe' }

if ($config.kind -ne 'root') {
    if ($settings.ContainsKey('claudeMdExcludes')) { Add-Result 'claudeMdExcludes' 'OK' 'instructions de la racine exclues' }
    else { Add-Result 'claudeMdExcludes' 'FAIL' 'absent : les instructions de services/ fuiraient dans ce projet' }
}

# --- Imports d'AGENTS.md : un chemin faux se perd sans signal -----------------------
# Tous les étages : AGENTS.md, puis chaque fichier Markdown importé. Un import se lit depuis le dossier du fichier qui le
# porte : une ligne « @fichier.md », ou tout chemin sous .harness/.
$todo = [System.Collections.Generic.Queue[string]]::new([string[]] @('AGENTS.md'))
$imports = [System.Collections.Generic.HashSet[string]]::new()
$lost = [System.Collections.Generic.List[string]]::new()
while ($todo.Count -and (Test-Path -LiteralPath (Join-Path $root 'AGENTS.md'))) {
    $from = $todo.Dequeue()
    # Get-Content rend $null pour un fichier vide.
    $text = [string] (Get-Content -LiteralPath (Join-Path $root $from) -Raw)
    foreach ($m in [regex]::Matches($text, '(?m)^@(\.harness/\S+|(?![~/])\S+\.md(?=\s*$))')) {
        $file = [IO.Path]::GetFullPath((Join-Path $root (Split-Path $from) $m.Groups[1].Value))
        $rel = [IO.Path]::GetRelativePath($root, $file) -replace '\\', '/'
        if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { $lost.Add("$rel (dans $from)") }
        elseif ($imports.Add($rel) -and $rel -like '*.md') { $todo.Enqueue($rel) }
    }
}
if (-not (Test-Path -LiteralPath (Join-Path $root 'AGENTS.md'))) { Add-Result 'imports' 'FAIL' 'AGENTS.md absent : aucune convention chargée (le restaurer par Git)' }
elseif ($lost) { Add-Result 'imports' 'FAIL' "import d'un fichier absent : $($lost -join ', ')" }
elseif ('.harness/conventions/core.md' -notin $imports) { Add-Result 'imports' 'FAIL' "AGENTS.md n'importe pas les conventions : ajouter la ligne @.harness/conventions/core.md" }
else { Add-Result 'imports' 'OK' "$($imports.Count) fichiers importés depuis AGENTS.md" }

# --- Spécificités du projet : section d'AGENTS.md vide, ou jamais remplie ---------
$agentsFile = Join-Path $root 'AGENTS.md'
$agentsText = (Test-Path -LiteralPath $agentsFile) ? [string] (Get-Content -LiteralPath $agentsFile -Raw) : ''
if ($agentsText -match '(?ms)^## Spécificités de ce projet[ \t]*\r?$(.*?)(?=^## |\z)') {
    if (-not $Matches[1].Trim() -or $Matches[1].Contains('*À compléter : ce qui distingue ce projet')) {
        Add-Result 'spécificités' 'WARN' "section « Spécificités de ce projet » d'AGENTS.md à remplir : domaine, contraintes, pièges connus"
    }
    else { Add-Result 'spécificités' 'OK' "section remplie dans AGENTS.md" }
}

# --- Subagents : modèle déclaré conforme à la liste blanche ----------------------
$agentIssues = foreach ($file in Get-ChildItem (Join-Path $root '.claude' 'agents') -Filter *.md -ErrorAction SilentlyContinue) {
    $text = Get-Content $file.FullName -Raw
    $name = if ($text -match '(?m)^name:\s*(\S+)') { $Matches[1] } else { $file.BaseName }
    $model = if ($text -match '(?m)^model:\s*(\S+)') { $Matches[1] } else { '(aucun)' }
    if (-not $config.allowedAgents.ContainsKey($name)) { "$name non autorisé" }
    elseif ($config.allowedAgents[$name] -ne $model) { "$name en $model au lieu de $($config.allowedAgents[$name])" }
}
if ($agentIssues) { Add-Result 'subagents' 'FAIL' ($agentIssues -join ' ; ') }
else { Add-Result 'subagents' 'OK' 'modèles conformes' }

# --- Hook Git pre-commit ----------------------------------------------------------
if (Test-Path (Join-Path $root '.git')) {
    $hooksPath = git -C $root config core.hooksPath
    if ($hooksPath -ne '.harness/githooks' -and $Fix) { git -C $root config core.hooksPath .harness/githooks; $hooksPath = '.harness/githooks' }
    if ($hooksPath -eq '.harness/githooks') { Add-Result 'hook pre-commit' 'OK' 'core.hooksPath' }
    else { Add-Result 'hook pre-commit' 'FAIL' 'core.hooksPath non réglé (-Fix)' }
}
else { Add-Result 'hook pre-commit' 'WARN' "pas de dépôt Git" }

if (-not (Get-Command gitleaks -ErrorAction SilentlyContinue)) { Add-Result 'gitleaks' 'FAIL' 'absent : tout commit sera refusé' }

# Outils du lint d'infra : un outil absent fait échouer stop-checks à chaque fin de tour qui
# touche ses fichiers.
$infraLint = Join-Path $root '.harness' 'modules' 'infra' 'lint.ps1'
if (Test-Path $infraLint) {
    $absent = @(& $infraLint -Missing)
    if ($absent) { Add-Result 'lint infra' 'WARN' "absents : $(($absent | ForEach-Object { "$($_.Name) ($($_.Hint))" }) -join ' ; ')" }
    else { Add-Result 'lint infra' 'OK' 'tofu, tflint, kubeconform, yamllint, ansible-lint (WSL)' }
}

# --- .gitignore -------------------------------------------------------------------
$gitignore = Join-Path $root '.gitignore'
$hasBlock = (Test-Path $gitignore) -and ((Get-Content $gitignore -Raw) -match '# >>> harness')
# -SkipManifest : réécrire le manifeste ici masquerait un fichier du harness modifié.
if (-not $hasBlock -and $Fix) { & (Join-Path $PSScriptRoot 'post-install.ps1') -SkipPlugins -SkipManifest | Out-Null; $hasBlock = $true }
if ($hasBlock) { Add-Result '.gitignore' 'OK' 'bloc harness présent' } else { Add-Result '.gitignore' 'FAIL' 'bloc harness absent (-Fix)' }

# --- Plugins ----------------------------------------------------------------------
function Get-MissingPlugin {
    $registry = Join-Path $HOME '.claude' 'plugins' 'installed_plugins.json'
    $installed = if (Test-Path $registry) { (Get-Content $registry -Raw | ConvertFrom-Json -AsHashtable).plugins } else { @{} }
    @($settings.enabledPlugins.Keys) | Where-Object {
        $plugin = $_
        -not ($installed.ContainsKey($plugin) -and @($installed[$plugin] | Where-Object {
            $_.scope -eq 'user' -or ($_.projectPath -and [IO.Path]::GetFullPath($_.projectPath) -eq $root)
        }))
    }
}
$missingPlugins = @(Get-MissingPlugin)
$pluginHint = if (Get-Command claude -ErrorAction SilentlyContinue) { '-Fix' } else { 'CLI claude absent du poste' }
# HARNESS_SKIP_PLUGINS vaut aussi pour -Fix.
if ($missingPlugins -and $Fix -and -not $env:HARNESS_SKIP_PLUGINS -and (Get-Command claude -ErrorAction SilentlyContinue)) {
    Push-Location $root
    # `claude plugin` réécrit settings.json dans un autre ordre, avec le même contenu : le fichier du harness est remis.
    $settingsPath = Join-Path $root '.claude' 'settings.json'
    $settingsBytes = [IO.File]::ReadAllBytes($settingsPath)
    try {
        # Un poste neuf ne connaît pas les marketplaces déclarées dans settings.json : sans elles, l'installation échoue.
        $errors = @(
            foreach ($m in $settings.extraKnownMarketplaces.Values) {
                $global:LASTEXITCODE = 0
                $out = (claude plugin marketplace add $m.source.repo --scope project 2>&1 | Out-String).Trim()
                if ($LASTEXITCODE) { $out ? $out : "marketplace $($m.source.repo) refusée" }
            }
            foreach ($p in $missingPlugins) {
                (claude plugin install $p --scope project --json 2>$null | Select-Object -Last 1 | ConvertFrom-Json -ErrorAction SilentlyContinue) | Where-Object outcome -eq 'failed' | ForEach-Object message
            }
        )
    }
    finally { [IO.File]::WriteAllBytes($settingsPath, $settingsBytes); Pop-Location }
    # Le registre fait foi, pas la réponse de claude.
    $missingPlugins = @(Get-MissingPlugin)
    # Une panne réseau fait échouer chaque marketplace avec le même message : une seule fois suffit.
    $errors = @($errors | Where-Object { $_ } | Select-Object -Unique)
    $pluginHint = $errors ? ($errors -join ' ; ') : "toujours absents après l'installation"
}
if ($env:HARNESS_SKIP_PLUGINS) { Add-Result 'plugins' 'WARN' 'non vérifiés (HARNESS_SKIP_PLUGINS)' }
elseif ($missingPlugins) { Add-Result 'plugins' 'FAIL' "non installés : $($missingPlugins -join ', ') ($pluginHint)" }
else { Add-Result 'plugins' 'OK' (@($settings.enabledPlugins.Keys) -join ', ') }

# --- codegraph --------------------------------------------------------------------
$hasIndex = Test-Path (Join-Path $root '.codegraph')
if (-not $hasIndex -and $Fix -and (Get-Command codegraph -ErrorAction SilentlyContinue)) { codegraph init $root | Out-Null; $hasIndex = Test-Path (Join-Path $root '.codegraph') }
if ($hasIndex) { Add-Result 'codegraph' 'OK' 'index présent' } else { Add-Result 'codegraph' 'WARN' 'index absent (-Fix ou codegraph init)' }

# --- Autotests --------------------------------------------------------------------
if ($Deep) {
    $pester = Invoke-Pester -Path (Join-Path $root '.harness' 'tests') -PassThru -Output None
    # Un fichier ou un bloc de tests en erreur (syntaxe, BeforeAll) fait disparaître des tests
    # sans qu'aucun ne soit compté en échec : il faut le traiter comme un échec.
    # (Pester marque aussi le fichier en échec quand un test échoue : on cite d'abord les tests.)
    $brokenContainers = @($pester.Containers | Where-Object { $_.Result -eq 'Failed' -and $_.ErrorRecord })
    if ($pester.FailedCount -gt 0) {
        Add-Result 'autotests' 'FAIL' "$($pester.FailedCount) en échec : $(($pester.Failed | Select-Object -First 3 | ForEach-Object ExpandedName) -join ' ; ')"
    }
    elseif ($brokenContainers -or $pester.FailedBlocksCount -gt 0) {
        $why = @($brokenContainers | ForEach-Object { "$(Split-Path $_.Item -Leaf) : $($_.ErrorRecord | Select-Object -First 1)" }) + @($pester.FailedBlocks | ForEach-Object { "bloc $($_.ExpandedPath)" })
        Add-Result 'autotests' 'FAIL' "tests non exécutés : $($why -join ' ; ')"
    }
    else { Add-Result 'autotests' 'OK' "$($pester.PassedCount) tests verts" }
}

# --- Bilan ------------------------------------------------------------------------
$failed = @($results | Where-Object Etat -eq 'FAIL').Count
if (-not $Quiet) { $results | Format-Table -AutoSize -Wrap | Out-Host }
Write-Host ("{0} : {1} échec(s), {2} avertissement(s)." -f (Split-Path $root -Leaf), $failed, @($results | Where-Object Etat -eq 'WARN').Count)
exit ([int]($failed -gt 0))
