#Requires -Version 7.4

<#
.SYNOPSIS
    Montre ce que le projet a changé dans les fichiers venus du harness et des templates.

.DESCRIPTION
    Pour chaque fichier de réponses de Copier (.copier-answers.<brique>.yml) : rend la source à la version installée, avec les
    réponses du projet, dans un dossier temporaire, puis compare avec le dossier de travail. Ce qui reste est ce que le
    projet a changé, et rien d'autre : ni le retard de version, ni les options choisies.
    Lecture seule : n'écrit rien dans le projet. Les fichiers ajoutés par le projet ne sont pas vus.
    Les fichiers que la source ne met jamais à jour (_skip_if_exists) appartiennent au projet : nommés, sans leur diff.
    Utilisé par le skill /upstream.

.PARAMETER Brick
    N'examine que cette brique : harness, react, dotnet… (.copier-answers.<brique>.yml). Par défaut, toutes.

.PARAMETER Source
    Compare avec cette copie de travail de la source, changements non commités compris, au lieu de la version installée.
    Sert à vérifier un changement porté dans la source : un fichier bien porté ne diffère plus. Demande -Brick.

.PARAMETER Names
    Ne donne que les noms des fichiers, sans les diffs.

.EXAMPLE
    pwsh -NoProfile -File .harness/tools/upstream-diff.ps1
.EXAMPLE
    pwsh -NoProfile -File .harness/tools/upstream-diff.ps1 -Brick react -Source C:\tmp\template-react
#>
[CmdletBinding()]
param(
    [ValidatePattern('^[a-z][a-z0-9-]*$')] [string] $Brick,
    [string] $Source,
    [switch] $Names
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
function Fail([string] $Message) { Write-Host "upstream-diff : $Message" -ForegroundColor Red; exit 1 }

if ($Source -and -not $Brick) { Fail '-Source demande -Brick.' }
if ($Source -and -not (Test-Path -LiteralPath (Join-Path $Source 'copier.yml'))) { Fail "'$Source' n'est pas une source Copier (copier.yml absent)." }
foreach ($tool in 'git', 'copier') { if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) { Fail "$tool est absent du PATH." } }

$root = (Resolve-Path (Join-Path $PSScriptRoot '..' '..')).Path
$library = Join-Path $root '.harness' 'hooks' 'HarnessHooks.psm1'
if (-not (Test-Path -LiteralPath $library)) { Fail "$library est absent : le restaurer par Git." }
Import-Module $library -Force
try { $structural = @(Get-StructuralPatterns $root) } catch { Fail $_.Exception.Message }

function Get-SkipPatterns([string] $Yaml) {
    # Les motifs de _skip_if_exists, en expressions régulières sur le chemin relatif. Lève une erreur si la clé est là et
    # que rien n'en est tiré : les fichiers du projet passeraient pour des changements à remonter.
    if ($Yaml -notmatch '(?m)^_skip_if_exists:') { return }
    $flow = [regex]::Match($Yaml, '(?ms)^_skip_if_exists:\s*\[(.*?)\]')
    if ($flow.Success) {
        # Une liste vide : la source met tout à jour.
        if (-not $flow.Groups[1].Value.Trim()) { return }
        # Une virgule entre guillemets appartient au motif.
        $items = [regex]::Matches($flow.Groups[1].Value, '"[^"]*"|''[^'']*''|[^,\s][^,]*') | ForEach-Object { "  - $($_.Value.Trim())" }
        $Yaml = "_skip_if_exists:`n$($items -join "`n")`n"
    }
    $found = $false
    $block = [regex]::Match($Yaml, '(?m)^_skip_if_exists:\s*\r?\n((?:[ \t]*(?:#.*|-\s.*)?\r?\n?)+)').Groups[1].Value
    foreach ($m in [regex]::Matches($block, '(?m)^[ \t]*-\s+["'']?([^"''#\r\n]+?)["'']?\s*(?:#.*)?$')) {
        $glob = $m.Groups[1].Value.Trim()
        $found = $true
        $body = [regex]::Escape($glob.TrimStart('/')) -replace '\\\*\\\*/', '(?:.*/)?' -replace '\\\*\\\*', '.*' -replace '\\\*', '[^/]*' -replace '\\\?', '[^/]'
        # Sans « / », un motif vaut à toute profondeur, comme dans un .gitignore.
        ($glob.Contains('/') ? '^' : '(?:^|/)') + $body + '(?:/|$)'
    }
    if (-not $found) { throw '_skip_if_exists illisible dans copier.yml' }
}

$answers = @(git -C $root ls-files --cached --others --exclude-standard -- '.copier-answers*.yml' '*/.copier-answers*.yml' | Where-Object { Test-Path -LiteralPath (Join-Path $root $_) })
$pattern = $Brick ? "(^|/)\.copier-answers\.$Brick\.yml$" : '(^|/)\.copier-answers\.[a-z0-9-]+\.yml$'
$answers = @($answers | Where-Object { $_ -match $pattern })
if (-not $answers) { Fail "aucun fichier de réponses de Copier$($Brick ? " pour la brique $Brick" : '')." }

$temp = Join-Path ([IO.Path]::GetTempPath()) "upstream-$([guid]::NewGuid().ToString('N'))"
$previous = $env:COPIER_CACHE_DIR, $env:PYTHONUTF8
$failed = $false
try {
    New-Item -ItemType Directory $temp | Out-Null
    # Hors d'AppData : le cache par défaut de Copier se casse sous Claude Desktop, qui virtualise ce dossier.
    if (-not $env:COPIER_CACHE_DIR) { $env:COPIER_CACHE_DIR = Join-Path $temp 'cache' }
    $env:PYTHONUTF8 = '1'

    foreach ($file in $answers) {
        $name = [regex]::Match($file, '\.copier-answers\.([a-z0-9-]+)\.yml$').Groups[1].Value
        $text = Get-Content -LiteralPath (Join-Path $root $file) -Raw
        $commit = [regex]::Match($text, '(?m)^_commit:\s*[''"]?([^\s''"]+)').Groups[1].Value
        $from = [regex]::Match($text, '(?m)^_src_path:\s*[''"]?([^\r\n''"]+)').Groups[1].Value.Trim()
        # Une version de développement (v1.2.3-4-gabc1234) n'est pas une référence Git : son commit l'est.
        $ref = $commit -match '-g([0-9a-f]{7,40})$' ? $Matches[1] : $commit
        "`n## $name — $($Source ? "comparé à $Source" : "$from $commit")"
        if (-not $from -or -not $ref) { "ÉCHEC : _src_path ou _commit absent de $file."; $failed = $true; continue }

        # Git accepte des adresses qui lancent une commande : seules les formes qu'une source Copier prend ici passent.
        # Avec -Source, cette valeur ne sert pas.
        if (-not $Source -and $from -notmatch '^(gh:|https://github\.com/)[\w.-]+/[\w.-]+$' -and -not (Test-Path -LiteralPath $from -PathType Container)) {
            "ÉCHEC : source non reconnue dans $file (attendu : gh:<propriétaire>/<dépôt>, ou un dossier). Pour une autre source, la cloner et passer -Brick $name -Source <clone>."; $failed = $true; continue
        }

        $render = Join-Path $temp $name
        $target = $Source ? (Resolve-Path -LiteralPath $Source).Path : $from
        $log = copier copy --quiet --skip-tasks --defaults --vcs-ref ($Source ? 'HEAD' : $ref) --data-file (Join-Path $root $file) $target $render 2>&1 | Out-String
        if ($LASTEXITCODE -ne 0) { "ÉCHEC du rendu : $($log.Trim())"; $failed = $true; continue }

        # copier.yml dit quels fichiers la source ne met jamais à jour.
        if ($Source) { $yaml = Get-Content -LiteralPath (Join-Path $Source 'copier.yml') -Raw }
        else {
            $meta = Join-Path $temp "$name-source"
            git clone --quiet --no-checkout --filter=blob:none ($from -replace '^gh:', 'https://github.com/') $meta 2>&1 | Out-Null
            $yaml = (git -C $meta show "${ref}:copier.yml" 2>$null) -join "`n"
        }
        if (-not $yaml) { "ÉCHEC : copier.yml de la source illisible."; $failed = $true; continue }
        try { $skip = @(Get-SkipPatterns $yaml) } catch { "ÉCHEC : $($_.Exception.Message)."; $failed = $true; continue }

        # Le rendu devient un dépôt Git, où l'on recopie les fichiers du projet : git diff fait le reste.
        $git = @('-C', $render, '-c', 'core.autocrlf=input', '-c', 'core.safecrlf=false', '-c', 'core.fileMode=false', '-c', 'core.excludesFile=', '-c', 'core.quotePath=false')
        git -C $render init --quiet
        git @git add --all --force 2>&1 | Out-Null
        $base = Split-Path (Join-Path $root $file)
        $prefix = (Split-Path $file) -replace '\\', '/'
        foreach ($rel in @(git @git ls-files)) {
            $mine = Join-Path $base $rel
            if ($rel -match '(^|/)\.copier-answers\.[a-z0-9-]+\.yml$') { continue }
            if (Test-Path -LiteralPath $mine -PathType Leaf) { Copy-Item -LiteralPath $mine -Destination (Join-Path $render $rel) -Force }
            else { Remove-Item -LiteralPath (Join-Path $render $rel) -Force }
        }
        $changed = @(git @git diff --name-only)
        $owned = @($changed | Where-Object { $path = $_; $skip | Where-Object { $path -match $_ } })
        $followed = @($changed | Where-Object { $_ -notin $owned })
        if (-not $followed) { 'Aucun fichier suivi modifié.' }
        foreach ($path in $followed) {
            $full = $prefix ? "$prefix/$path" : $path
            $state = (Test-Path -LiteralPath (Join-Path $render $path)) ? 'modifié' : 'supprimé'
            "- ``$full`` ($state$(if ($structural | Where-Object { $full -match $_ }) { ', bloc structurel' }))"
        }
        if ($owned) { "Au projet, jamais mis à jour par la source : $(@($owned | ForEach-Object { $prefix ? "$prefix/$_" : $_ }) -join ', ')" }
        if ($followed -and -not $Names) { ''; '```diff'; git --literal-pathspecs @git diff --no-color --no-ext-diff -- $followed; '```' }
    }
}
finally {
    $env:COPIER_CACHE_DIR, $env:PYTHONUTF8 = $previous
    # Git pose ses objets en lecture seule.
    if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue }
}
exit ([int] $failed)
