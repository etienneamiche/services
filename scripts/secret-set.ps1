#Requires -Version 7.4
<#
.SYNOPSIS
    Demande la valeur d'un secret de dev en saisie masquée, et l'écrit chiffrée.

.DESCRIPTION
    Pour un secret venu de l'extérieur (jeton GitHub, client Google) : la valeur est saisie deux
    fois, masquée, puis passée à sops par l'entrée standard et écrite chiffrée dans
    homelab/secrets/dev/<App>.sops.yaml. Ni affichage, ni fichier en clair, ni ligne de commande.
    Réservé à l'utilisateur : un agent ne fait que lui dire quoi lancer.
    Le résultat est une modification de homelab, à commiter par une PR.
    Pour une valeur aléatoire : secret-new.ps1 -Generate.

.PARAMETER App
    Nom de l'app (son project_name), qui nomme le fichier de secrets.

.PARAMETER Key
    Nom de la variable d'environnement (ex. Auth__Google__ClientSecret).

.PARAMETER Force
    Remplace une clé qui existe déjà.

.EXAMPLE
    ./scripts/secret-set.ps1 -App carnet -Key Auth__Google__ClientSecret
#>
param(
    [Parameter(Mandatory)] [string] $App,
    [Parameter(Mandatory)] [string] $Key,
    [switch] $Force
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib' 'Services.psm1') -Force

function Test-SameSecret([securestring] $A, [securestring] $B) {
    [Net.NetworkCredential]::new('', $A).Password -ceq [Net.NetworkCredential]::new('', $B).Password
}

if ([Console]::IsInputRedirected) {
    Write-Host "secret-set.ps1 demande la valeur au clavier : à lancer dans un terminal, par l'utilisateur." -ForegroundColor Red
    exit 1
}
try {
    Assert-DevSecretTarget -App $App -Key $Key -Force:$Force | Out-Null
    $value = Read-Host -AsSecureString "Valeur de $Key (saisie masquée)"
    if ($value.Length -eq 0) { throw "valeur vide : rien n'est écrit." }
    $again = Read-Host -AsSecureString "Encore une fois"
    if (-not (Test-SameSecret $value $again)) { throw "les deux saisies diffèrent : rien n'est écrit." }
    $result = Set-DevSecret -App $App -Key $Key -Value $value -Force:$Force
}
catch {
    Write-Host $_.Exception.Message -ForegroundColor Red
    exit 1
}
$verb = if ($result.Created) { 'créé' } elseif ($result.Replaced) { 'remplacé' } else { 'ajouté' }
Write-Host "$Key : chiffrée dans homelab/$($result.Relative) ($verb)." -ForegroundColor Green
Write-Host "À commiter dans homelab par une PR."
