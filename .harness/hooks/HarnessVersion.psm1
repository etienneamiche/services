#Requires -Version 7.4
# Version du harness d'un projet, lue par le doctor et par session-info : la même règle aux deux endroits.

function Get-HarnessSource {
    # `_commit` et `_src_path` du fichier de réponses de Copier ; chaîne vide pour ce qui manque.
    param([Parameter(Mandatory)] [string] $ProjectDir)
    $path = Join-Path $ProjectDir '.copier-answers.harness.yml'
    $text = (Test-Path $path) ? (Get-Content $path -Raw) : ''
    [pscustomobject]@{
        Version = ($text -match '(?m)^_commit:\s*[''"]?([^''"\s]+)') ? $Matches[1] : ''
        Source  = ($text -match '(?m)^_src_path:\s*[''"]?([^''"\s]+)') ? $Matches[1] : ''
    }
}

function Compare-HarnessVersion {
    # Situe la version installée par rapport au dernier tag vX.Y.Z : 'late', 'current', 'ahead' ou 'unknown'.
    # vX.Y.Z-N-g<sha> est N commits après vX.Y.Z : en avance si ce tag est le dernier, en retard s'il est plus ancien.
    param([string] $Installed, [string] $Latest)
    if ($Installed -notmatch '^v(\d+\.\d+\.\d+)(-\d+-g[0-9a-f]+)?$') { return 'unknown' }
    $base, $suffix = [version] $Matches[1], $Matches[2]
    if ($Latest -notmatch '^v(\d+\.\d+\.\d+)$') { return 'unknown' }
    $last = [version] $Matches[1]
    if ($base -lt $last) { return 'late' }
    if ($base -eq $last -and -not $suffix) { return 'current' }
    'ahead'
}

function Get-LatestVersionCache {
    # Un cache par source : une copie locale du harness, sur un banc d'essai, n'a pas les mêmes tags que GitHub.
    param([Parameter(Mandatory)] [string] $Source)
    Join-Path ([IO.Path]::GetTempPath()) 'claude-harness' "latest-version-$([uri]::EscapeDataString($Source)).json"
}

Export-ModuleMember -Function Get-HarnessSource, Compare-HarnessVersion, Get-LatestVersionCache
