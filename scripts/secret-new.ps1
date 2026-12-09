#Requires -Version 7.4
<#
.SYNOPSIS
    Génère un secret de dev et l'écrit chiffré, sans jamais l'afficher.

.DESCRIPTION
    Pour un secret interne (mot de passe de base locale, clé entre services) : la valeur est tirée
    au hasard par ce script, passée à sops par l'entrée standard, et écrite chiffrée dans
    homelab/secrets/dev/<App>.sops.yaml. Elle n'apparaît ni à l'écran, ni dans un fichier en clair,
    ni sur une ligne de commande : un agent peut lancer ce script.
    L'app la reçoit au lancement (scripts/launch.ps1 de l'app, par sops exec-env).
    Le résultat est une modification de homelab, à commiter par une PR.
    Pour une valeur venue de l'extérieur (jeton, identifiant OAuth) : secret-set.ps1.

.PARAMETER App
    Nom de l'app (son project_name), qui nomme le fichier de secrets.

.PARAMETER Key
    Nom de la variable d'environnement (ex. ConnectionStrings__Default, Auth__ApiKey).

.PARAMETER Generate
    Obligatoire : dit explicitement que la valeur est générée.

.PARAMETER Bytes
    Taille de la valeur aléatoire en octets (32 par défaut, soit 43 caractères base64url).

.PARAMETER Force
    Remplace une clé qui existe déjà.

.EXAMPLE
    ./scripts/secret-new.ps1 -App carnet -Key Db__Password -Generate
#>
param(
    [Parameter(Mandatory)] [string] $App,
    [Parameter(Mandatory)] [string] $Key,
    [Parameter(Mandatory)] [switch] $Generate,
    [ValidateRange(16, 128)] [int] $Bytes = 32,
    [switch] $Force
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib' 'Services.psm1') -Force

try {
    $result = Set-DevSecret -App $App -Key $Key -Value (New-DevSecretValue -Bytes $Bytes) -Force:$Force
}
catch {
    Write-Host $_.Exception.Message -ForegroundColor Red
    exit 1
}
$verb = if ($result.Created) { 'créé' } elseif ($result.Replaced) { 'remplacé' } else { 'ajouté' }
Write-Host "$Key : valeur générée ($Bytes octets), chiffrée dans homelab/$($result.Relative) ($verb). Elle n'est affichée nulle part." -ForegroundColor Green
Write-Host "À commiter dans homelab par une PR."
