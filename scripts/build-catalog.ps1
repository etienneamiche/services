#Requires -Version 7.4
<#
.SYNOPSIS
    Régénère le catalogue de l'architecte, docs/catalog : archis, briques, paquets, plateforme, apps et mémoire libre.

.DESCRIPTION
    Tout est lu dans les dépôts clonés, sans réseau : les copier.yml des templates et du harness, release.json et les tags
    de libs, le chart commun, les clusters et le budget mémoire de homelab, et repos.yaml. Lancer pull-all.ps1 d'abord
    pour partir de dépôts à jour : il relance ce script.

    Écrit docs/catalog/catalog.json et docs/catalog/CAPABILITIES.md, non versionnés : ils décrivent le homelab, privé,
    et services est public. docs/catalog/rules.md, écrit à la main, n'est pas touché.

    Une source illisible est signalée, ici et en tête de CAPABILITIES.md. Le reste est écrit, et le code de sortie est 1.

.PARAMETER Root
    Racine de services à lire et où écrire (par défaut, celle du script).

.EXAMPLE
    ./scripts/build-catalog.ps1
#>
[CmdletBinding()]
param([string] $Root)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib' 'Services.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'lib' 'Catalog.psm1') -Force
if (-not $Root) { $Root = Get-ServicesRoot }

$catalog = New-Catalog -Root $Root
$dir = Join-Path $Root 'docs' 'catalog'
New-Item -ItemType Directory -Force $dir | Out-Null
Set-Content -LiteralPath (Join-Path $dir 'catalog.json') -Value ($catalog.Data | ConvertTo-Json -Depth 12) -Encoding utf8NoBOM
Set-Content -LiteralPath (Join-Path $dir 'CAPABILITIES.md') -Value (Format-Catalog -Data $catalog.Data -Warnings $catalog.Warnings) -Encoding utf8NoBOM

Write-Host "Catalogue écrit dans $dir."
if ($catalog.Warnings.Count) {
    $catalog.Warnings | ForEach-Object { Write-Warning $_ }
    exit 1
}
exit 0
