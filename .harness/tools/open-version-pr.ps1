#Requires -Version 7.4

<#
.SYNOPSIS
    Ouvre dans homelab la PR qui déploie une version publiée de cette app.

.DESCRIPTION
    Lancé par git-ops à la fin de /release. Le script attend que le workflow images.yml ait publié les images du tag,
    puis change la seule ligne `version:` de clusters/home/apps/<app>/config.yaml, sur une branche de homelab, et ouvre
    la PR. Tout passe par l'API de GitHub : homelab n'a pas à être cloné.
    Il ne fusionne jamais : fusionner dans homelab, c'est déployer, et c'est à l'utilisateur de le faire.

.PARAMETER Version
    La version publiée, sans « v » : 1.4.0. Une préversion ne se déploie pas ainsi.

.PARAMETER Issue
    Numéro de l'issue de la release, dans le dépôt de l'app.

.PARAMETER WaitMinutes
    Attente maximale des images.

.EXAMPLE
    pwsh -NoProfile -File .harness/tools/open-version-pr.ps1 -Version 1.4.0 -Issue 42
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [ValidatePattern('^\d+\.\d+\.\d+\z')] [string] $Version,
    [ValidateRange(0, [int]::MaxValue)] [int] $Issue = 0,
    [ValidateRange(0, 60)] [int] $WaitMinutes = 8
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
function Fail([string] $Message) { Write-Host "open-version-pr : $Message" -ForegroundColor Red; exit 1 }
# Rend la sortie de gh ; $script:GhError porte le message si l'appel échoue, et chaque appelant dit ce que ça signifie.
function Invoke-Gh([string[]] $GhArgs) {
    $out = (gh @GhArgs 2>&1 | Out-String).Trim()
    $script:GhError = $LASTEXITCODE -eq 0 ? '' : ($out ? $out : "code $LASTEXITCODE")
    if (-not $script:GhError) { $out }
}

$full = Invoke-Gh @('repo', 'view', '--json', 'nameWithOwner', '--jq', '.nameWithOwner')
if ($full -notmatch '^(?<owner>[\w.-]+)/(?<app>[\w.-]+)$') { Fail "dépôt courant illisible : $script:GhError" }
$app = $Matches['app']
$homelab = "$($Matches['owner'])/homelab"
$path = "clusters/home/apps/$app/config.yaml"

# 1. L'app est-elle déployée ? Un 404 sur le fichier seul veut dire non ; un homelab illisible est une erreur.
$null = Invoke-Gh @('api', "repos/$homelab", '--jq', '.full_name')
if ($script:GhError) { Fail "$homelab illisible : $script:GhError" }
$raw = Invoke-Gh @('api', "repos/$homelab/contents/$path", '--jq', '{sha, content}')
if ($script:GhError) {
    if ($script:GhError -notmatch 'HTTP 404') { Fail "$path illisible : $script:GhError" }
    Write-Host "open-version-pr : $app n'est pas déployée dans homelab ($path absent), aucune PR à ouvrir."
    exit 0
}
$file = $raw | ConvertFrom-Json
$text = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String(($file.content -replace '\s')))
$lines = [regex]::Matches($text, '(?m)^version:[ \t]*(?<v>\d+\.\d+\.\d+)[ \t]*(?:#[^\r\n]*)?(?=\r?$)')
if ($lines.Count -ne 1) { Fail "$path n'a pas une seule ligne « version: X.Y.Z » : la changer à la main." }
$current = $lines[0].Groups['v'].Value
if ($current -eq $Version) { Write-Host "open-version-pr : homelab déploie déjà $app $Version, aucune PR à ouvrir."; exit 0 }
if ([version] $current -gt [version] $Version) { Fail "homelab déploie $app $current, plus récente que $Version : un retour en arrière se décide à la main." }

# 2. Une PR déjà ouverte pour cette version est la bonne : une relance ne la double pas.
$branch = "release/$app-$Version"
$open = Invoke-Gh @('pr', 'list', '--repo', $homelab, '--head', $branch, '--state', 'open', '--json', 'url', '--jq', '.[].url')
if ($script:GhError) { Fail "PR de $homelab illisibles : $script:GhError" }
if ($open) { Write-Host "open-version-pr : PR déjà ouverte : $open"; exit 0 }

# 3. Les images du tag : sans elles, le cluster ne démarrerait rien.
$deadline = (Get-Date).AddMinutes($WaitMinutes)
while ($true) {
    $run = Invoke-Gh @('run', 'list', '--workflow', 'images.yml', '--branch', "v$Version", '--limit', '1', '--json', 'status,conclusion,url')
    if ($script:GhError) { Fail "workflow images.yml illisible : $script:GhError" }
    $last = $run | ConvertFrom-Json | Select-Object -First 1
    if ($last.status -eq 'completed') {
        if ($last.conclusion -ne 'success') { Fail "la publication des images de v$Version a échoué ($($last.conclusion)) : $($last.url). La relancer, puis relancer ce script." }
        break
    }
    if ((Get-Date) -ge $deadline) { Fail "images de v$Version pas encore publiées ($($last ? $last.url : 'aucun passage de images.yml sur ce tag')). Relancer ce script plus tard." }
    Start-Sleep -Seconds 20
}

# 4. La branche, le commit et la PR.
$new = $text.Remove($lines[0].Groups['v'].Index, $current.Length).Insert($lines[0].Groups['v'].Index, $Version)
$ref = $Issue ? " ($full#$Issue)" : ''
$base = Invoke-Gh @('api', "repos/$homelab/git/ref/heads/main", '--jq', '.object.sha')
if ($script:GhError) { Fail "main de $homelab illisible : $script:GhError" }
$null = Invoke-Gh @('api', '--method', 'POST', "repos/$homelab/git/refs", '-f', "ref=refs/heads/$branch", '-f', "sha=$base")
# Une branche restée d'un essai interrompu peut porter autre chose : ne rien écrire dessus.
if ($script:GhError) { Fail "branche $branch impossible à créer dans $homelab (déjà là ? la supprimer après l'avoir regardée) : $script:GhError" }
$null = Invoke-Gh @(
    'api', '--method', 'PUT', "repos/$homelab/contents/$path", '-f', "message=feat(apps): update $app to $Version$ref", '-f', "branch=$branch",
    '-f', "sha=$($file.sha)", '-f', "content=$([Convert]::ToBase64String([Text.UTF8Encoding]::new($false).GetBytes($new)))"
)
if ($script:GhError) { Fail "commit impossible sur la branche $branch de $homelab : $script:GhError" }
$body = [IO.Path]::GetTempFileName()
try {
    [IO.File]::WriteAllText($body, @"
Déploie $app $Version, à la place de $current. Seule la version change.

- Release : https://github.com/$full/releases/tag/v$Version
- Changements : https://github.com/$full/compare/v$current...v$Version
- Les images de cette version sont publiées sur GHCR.

Fusionner cette PR déploie l'app. Si la version change la base, la migration tourne avant le nouveau back : relire ses scripts avant de fusionner.

🤖 Generated with [Claude Code](https://claude.com/claude-code)
"@)
    $url = Invoke-Gh @('pr', 'create', '--repo', $homelab, '--base', 'main', '--head', $branch, '--title', "$app $Version", '--body-file', $body)
}
finally { [IO.File]::Delete($body) }
if ($script:GhError) { Fail "PR impossible à ouvrir dans $homelab, depuis la branche $branch : $script:GhError" }
Write-Host "open-version-pr : $url"
