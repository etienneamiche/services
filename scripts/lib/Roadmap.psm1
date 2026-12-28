#Requires -Version 7.4
# Roadmap d'un projet (cadrage §9) : ses versions et ses features, lues dans ROADMAP.md, publiées en milestones et en issues.

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function ConvertTo-PlainText([string] $Text) {
    # Sans la mise en forme du Markdown ; l'étoile d'un chemin (`/api/*`) reste.
    ($Text -replace '(?<![\w/*])\*(?=\S)([^*]*[^*\s/])\*(?![\w*])', '$1' -replace '`', '').Trim()
}

function ConvertFrom-Roadmap {
    # Features d'une roadmap, dans l'ordre. Une version est un titre « ## v0.1 — Nom », suivi de son objectif ; une feature,
    # une ligne numérotée « 3. **Titre** » et les lignes en retrait qui la suivent. « (#12) » après le titre : déjà publiée.
    # Le reste (horizon, notes) est ignoré ; une ligne numérotée sans gras, dans une version, est une erreur.
    param([Parameter(Mandatory)] [AllowEmptyString()] [AllowEmptyCollection()] [string[]] $Lines)
    $version = $goal = $name = $item = $null
    $items = [System.Collections.Generic.List[object]]::new()
    for ($i = 0; $i -lt $Lines.Count; $i++) {
        $line = $Lines[$i]
        if ($line -match '^#{1,2}\s') {
            $item = $version = $goal = $null
            if ($line -match '^##\s+`?(v\d+(?:\.\d+)*)`?\s*(?:[—–:-]\s*(.+?))?\s*$') { $version = $Matches[1]; $name = "$($Matches[2])" }
            continue
        }
        if (-not $version) { continue }
        if ($line -match '^\d+\.\s+\*\*(?<title>.+?)\*\*(?:\s*\(#(?<issue>\d+)\))?(?<rest>.*)$') {
            $item = [pscustomobject]@{
                Version = $version; VersionName = $name; Goal = $goal; Line = $i
                Title = ConvertTo-PlainText $Matches.title; Issue = $Matches['issue'] ? [int] $Matches['issue'] : $null
                Details = [System.Collections.Generic.List[string]]::new()
            }
            $rest = $Matches.rest -replace '^\s*[—–:-]?\s*', ''
            if ($rest) { $item.Details.Add($rest) }
            $items.Add($item)
        }
        # Ignorée, elle manquerait aux issues sans que personne ne le voie.
        elseif ($line -match '^\d+[.)]\s') { throw "ligne $($i + 1) de la roadmap : une feature s'écrit « 1. **Titre** », et non « $line »" }
        elseif ($item -and $line -match '^\s+\S') { $item.Details.Add($line) }
        elseif (-not $line.Trim()) { continue }
        else {
            # Du texte au bord : l'objectif de la version avant sa première feature, sinon la fin de la feature.
            if (-not $item -and $line -notmatch '^-{3,}') { $goal = "$goal $($line.Trim(' ', '*'))".Trim() }
            $item = $null
        }
    }
    $items
}

function Format-RoadmapIssue {
    # Corps de l'issue d'une feature, sur le modèle feature. Les critères définitifs viennent de /spec.
    param([Parameter(Mandatory)] $Item)
    $indent = ($Item.Details | Where-Object { $_ -match '^\s+\S' } | ForEach-Object { $_.Length - $_.TrimStart().Length } | Measure-Object -Minimum).Minimum
    @(
        '## Besoin', ''
        if ($Item.Details) { $Item.Details | ForEach-Object { $_ -match '^\s+\S' ? $_.Substring($indent) : $_ } } else { $Item.Title }
        '', '## Critères d''acceptation', '', '- [ ] À préciser par `/spec`.', ''
        '## Notes', ''
        "Feature de la version $($Item.Version)$(if ($Item.VersionName) { " ($(ConvertTo-PlainText $Item.VersionName))" }) de ``ROADMAP.md``.$(if ($Item.Goal) { " $($Item.Goal)" })"
    ) -join "`n"
}

function Set-RoadmapIssue {
    # Écrit « (#n) » après le titre de la feature, sans toucher au reste de la ligne.
    param([Parameter(Mandatory)] [string] $Path, [Parameter(Mandatory)] $Item, [Parameter(Mandatory)] [int] $Issue)
    $text = Get-Content -LiteralPath $Path -Raw
    $newline = $text.Contains("`r`n") ? "`r`n" : "`n"
    $lines = $text -split '\r?\n'
    $lines[$Item.Line] = $lines[$Item.Line] -replace '^(\d+\.\s+\*\*.+?\*\*)', "`$1 (#$Issue)"
    Set-Content -LiteralPath $Path -Value ($lines -join $newline) -NoNewline -Encoding utf8NoBOM
}

function Invoke-Gh([string[]] $Arguments) {
    # La sortie d'erreur de gh va dans le message : une création ratée doit dire pourquoi.
    $out = gh @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) { throw "gh $($Arguments[0..1] -join ' ') : $(($out | Out-String).Trim())" }
    $out | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] }
}

function Read-Roadmap {
    # Les features de ROADMAP.md, ou de ces versions seulement. Rien à publier est une erreur, qui dit pourquoi.
    param([Parameter(Mandatory)] [string] $Path, [string[]] $Version)
    try { $all = @(ConvertFrom-Roadmap -Lines @(Get-Content -LiteralPath $Path)) } catch { throw "$Path : $($_.Exception.Message)" }
    if (-not $all) { throw "$Path n'a aucune feature : une version « ## v0.1 — Nom », puis des lignes « 1. **Titre** »" }
    $known = @($all.Version | Select-Object -Unique)
    $missing = @($Version | Where-Object { $_ -and $_ -notin $known })
    if ($missing) { throw "$Path n'a aucune feature pour $($missing -join ', ') (versions trouvées : $($known -join ', '))" }
    $all | Where-Object { -not $Version -or $_.Version -in $Version }
}

function Publish-Roadmap {
    # Crée les milestones et les issues qui manquent, et écrit chaque numéro dès qu'il est connu : relancée après un échec, la
    # fonction reprend où elle s'est arrêtée. Une issue créée sans que son numéro ait pu être écrit se retrouve par son titre
    # et son milestone. Renvoie une ligne par feature.
    param(
        [Parameter(Mandatory)] [string] $Path,
        [Parameter(Mandatory)] [string] $Repo,
        # Les features à publier, lues par Read-Roadmap. Par défaut, toutes.
        [object[]] $Item = (Read-Roadmap -Path $Path),
        # Appelée avec le numéro de chaque issue créée : la carte du Project.
        [scriptblock] $OnCreated = {}
    )
    $milestones = @(Invoke-Gh 'api', '--paginate', "repos/$Repo/milestones?state=all&per_page=100", '--jq', '.[].title')
    $todo = @($Item | Where-Object { -not $_.Issue })
    $existing = @(if ($todo) { Invoke-Gh 'issue', 'list', '-R', $Repo, '--state', 'all', '--limit', '1000', '--json', 'number,title,milestone' | Out-String | ConvertFrom-Json })
    foreach ($feature in $Item) {
        if ($feature.Issue) { [pscustomobject]@{ Version = $feature.Version; Issue = $feature.Issue; Titre = $feature.Title; Etat = 'déjà publiée' }; continue }
        if ($feature.Version -notin $milestones) {
            Invoke-Gh 'api', "repos/$Repo/milestones", '-f', "title=$($feature.Version)", '-f', "description=$(ConvertTo-PlainText $feature.VersionName)", '--silent' | Out-Null
            $milestones += $feature.Version
        }
        $found = $existing | Where-Object { $_.title -ceq $feature.Title -and $_.milestone -and $_.milestone.title -eq $feature.Version } | Select-Object -First 1
        $state = 'retrouvée'
        $number = if ($found) { [int] $found.number } else {
            $state = 'créée'
            $body = New-TemporaryFile
            try {
                Set-Content -LiteralPath $body -Value (Format-RoadmapIssue $feature) -Encoding utf8NoBOM
                $url = Invoke-Gh 'issue', 'create', '-R', $Repo, '--title', $feature.Title, '--body-file', $body.FullName, '--label', 'feature', '--milestone', $feature.Version | Select-Object -Last 1
            }
            finally { Remove-Item -LiteralPath $body }
            if ($url -notmatch '/issues/(\d+)$') { throw "numéro de l'issue « $($feature.Title) » illisible : $url" }
            [int] $Matches[1]
        }
        Set-RoadmapIssue -Path $Path -Item $feature -Issue $number
        & $OnCreated $number
        [pscustomobject]@{ Version = $feature.Version; Issue = $number; Titre = $feature.Title; Etat = $state }
    }
}

function Copy-ProjectDraft {
    # Copie les brouillons d'un projet à leur place dans son dépôt. Les originaux ne sont pas versionnés : c'est à l'appelant
    # de les retirer, une fois les copies poussées. Renvoie les brouillons copiés, et les autres fichiers du dossier.
    param([Parameter(Mandatory)] [string] $Drafts, [Parameter(Mandatory)] [string] $Project)
    $places = [ordered]@{ 'SPEC.md' = 'docs/SPEC.md'; 'INFRA.md' = 'docs/INFRA.md'; 'ARCHITECTURE.md' = 'ARCHITECTURE.md'; 'ROADMAP.md' = 'ROADMAP.md' }
    # Le brouillon AGENTS.md n'est qu'une section : il prend la place de la ligne à compléter livrée par le harness.
    # Traité en premier : une ligne introuvable arrête tout avant la moindre copie.
    $specifics = Join-Path $Drafts 'AGENTS.md'
    $hasSpecifics = Test-Path -LiteralPath $specifics -PathType Leaf
    if ($hasSpecifics) {
        $agents = Join-Path $Project 'AGENTS.md'
        $placeholder = '*À compléter : ce qui distingue ce projet des conventions communes (domaine, contraintes, pièges connus).*'
        $text = (Test-Path -LiteralPath $agents -PathType Leaf) ? (Get-Content -LiteralPath $agents -Raw) : ''
        if (-not "$text".Contains($placeholder)) { throw "$agents est absent, ou n'a plus la ligne « $placeholder » que le brouillon AGENTS.md remplace. Aucun brouillon n'a été copié" }
        $newline = $text.Contains("`r`n") ? "`r`n" : "`n"
        $section = "$(Get-Content -LiteralPath $specifics -Raw)".Trim("`r", "`n") -replace '\r?\n', $newline
        # String.Replace, et non -replace : un « $ » du brouillon reste tel quel.
        Set-Content -LiteralPath $agents -Value $text.Replace($placeholder, $section) -NoNewline -Encoding utf8NoBOM
    }
    $copied = foreach ($name in $places.Keys) {
        $from = Join-Path $Drafts $name
        if (-not (Test-Path -LiteralPath $from -PathType Leaf)) { continue }
        $to = Join-Path $Project $places[$name]
        New-Item -ItemType Directory -Force (Split-Path $to) | Out-Null
        # -Force : le harness pose un ARCHITECTURE.md à compléter, que le brouillon remplace.
        Copy-Item -LiteralPath $from -Destination $to -Force
        $name
    }
    $copied = @($copied) + @(if ($hasSpecifics) { 'AGENTS.md' })
    [pscustomobject]@{ Copied = $copied; Other = @(Get-ChildItem -LiteralPath $Drafts -Force | Where-Object { $_.Name -notin $copied } | ForEach-Object Name) }
}

Export-ModuleMember -Function ConvertFrom-Roadmap, Format-RoadmapIssue, Set-RoadmapIssue, Read-Roadmap, Publish-Roadmap, Copy-ProjectDraft
