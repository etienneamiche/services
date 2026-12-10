#Requires -Version 7.4
<#
.SYNOPSIS
    Tague un paquet de libs (<paquet>-v<version>) pour que sa CI le publie.

.DESCRIPTION
    Le paquet est lu dans libs/release.json, sa version dans son manifeste (package.json ou <Version>
    du .csproj, pour un paquet NuGet comme pour une image GHCR) : la version se monte d'abord par une PR dans libs, jamais ici.
    Exige une copie de libs propre, sur main et alignée sur origin/main après un fetch : le tag ne vise
    que du code fusionné. Refuse un tag déjà présent, en local ou sur GitHub.
    Pose le tag annoté sur origin/main et le pousse. Le workflow publish.yml de libs vérifie alors le
    paquet et le publie ; sur npm, la version attend l'approbation du mainteneur sur npmjs.com ; une
    image poussée la première fois sur GHCR est privée, à rendre publique sur GitHub.

.EXAMPLE
    ./scripts/release-lib.ps1 -Package ui -WhatIf    # montre le tag, sans rien poser
    ./scripts/release-lib.ps1 -Package hosting
    ./scripts/release-lib.ps1 -Package migrator
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)] [string] $Package
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib' 'Services.psm1') -Force

$config = Read-ReposConfig
$libs = @($config.repos | Where-Object { $_.name -eq 'libs' }) | Select-Object -First 1
if (-not $libs) { throw "libs absent de repos.yaml." }
$path = $libs.fullPath
if (-not (Test-Path (Join-Path $path '.git'))) { throw "$path n'est pas un dépôt Git : lancer pull-all.ps1." }

function Invoke-Git {
    # git dans libs ; un échec arrête le script avec la commande en cause.
    $out = git -C $path @args 2>&1
    if ($LASTEXITCODE -ne 0) { throw "git $($args -join ' ') : $out" }
    $out
}

# 1. L'état de la copie, à jour : seul du code fusionné sur main se publie.
Invoke-Git fetch --quiet --tags origin | Out-Null
if (Invoke-Git status --porcelain) { throw "libs a des modifications locales : les commiter ou les mettre de côté d'abord." }
$branch = Invoke-Git branch --show-current
if (-not $branch) { throw "libs est en tête détachée : revenir sur main (le tag ne vise que du code fusionné)." }
if ($branch -ne 'main') { throw "libs est sur « $branch » : revenir sur main (le tag ne vise que du code fusionné)." }
$head, $remote = (Invoke-Git rev-parse HEAD), (Invoke-Git rev-parse origin/main)
if ($head -ne $remote) { throw "main de libs n'est pas aligné sur origin/main : lancer pull-all.ps1, ou pousser par une PR." }

# 2. Le paquet et sa version, lus sur ce commit.
$pkg = Get-LibPackage -LibsPath $path -Id $Package -Owner $config.owner
$tag = $pkg.Tag
$remoteTag = Invoke-Git ls-remote --tags origin "refs/tags/$tag"
if ($remoteTag) { throw "le tag $tag existe déjà sur GitHub : cette version est publiée ; monter la version de « $Package » par une PR dans libs." }
if (git -C $path tag --list $tag) {
    throw "le tag $tag existe en local mais pas sur GitHub (envoi interrompu ?) : le supprimer de libs, puis relancer."
}

Write-Host "Paquet $($pkg.Id) $($pkg.Version) ($($pkg.Registry), $($pkg.Path)) sur $($remote.Substring(0, 7)) : tag $tag"
if ($pkg.Image) { Write-Host "Image : $($pkg.Image):$($pkg.Version)" }

# 3. Le tag, puis la CI.
if ($PSCmdlet.ShouldProcess("libs @ $($remote.Substring(0, 7))", "tag annoté $tag, poussé sur origin")) {
    Invoke-Git tag --annotate $tag --message "$($pkg.Id) $($pkg.Version)" $remote | Out-Null
    try { Invoke-Git push --quiet origin "refs/tags/$tag" | Out-Null }
    catch {
        # Un tag resté en local bloquerait la relance : on le retire, la version n'est pas publiée.
        git -C $path tag --delete $tag 2>&1 | Out-Null
        throw "envoi du tag $tag en échec, tag local retiré : relancer une fois la cause réglée. $($_.Exception.Message)"
    }
    Write-Host "Tag $tag poussé. Publication : https://github.com/$($config.owner)/libs/actions/workflows/publish.yml"
    if ($pkg.Registry -eq 'npm') { Write-Host 'npm : approuver la version sur npmjs.com une fois le workflow terminé.' }
    if ($pkg.Registry -eq 'ghcr') {
        Write-Host "GHCR : à la première publication, l'image est privée ; la rendre publique dans les réglages du paquet, sur GitHub."
    }
}
