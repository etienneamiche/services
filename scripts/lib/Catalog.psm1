#Requires -Version 7.4
# Catalogue de l'architecte (build-catalog.ps1, cadrage §5) : ce que l'écosystème sait faire, lu dans les dépôts clonés.
# Chaque lecture qui échoue passe par Read-Source : elle s'ajoute aux avertissements, et sa valeur manque au catalogue.

Set-StrictMode -Version Latest
# Une erreur non bloquante (fichier absent) deviendrait une valeur vide, sans avertissement.
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'Services.psm1')

function Get-Value($Object, [string] $Path) {
    # Valeur d'un chemin « a.b.c » dans des dictionnaires imbriqués, $null si une étape manque.
    foreach ($key in $Path -split '\.') {
        if ($Object -isnot [System.Collections.IDictionary] -or -not $Object.Contains($key)) { return $null }
        $Object = $Object[$key]
    }
    $Object
}

function Read-YamlFile([string] $Path, [switch] $All) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "$Path absent" }
    Get-Content -LiteralPath $Path -Raw | ConvertFrom-Yaml -AllDocuments:$All
}

function Get-LastTag([string] $Repo, [string] $Prefix) {
    # Dernière version publiée <préfixe>x.y.z du clone, d'après ses tags ; $null sans tag.
    $tags = @(git -C $Repo tag --list "$Prefix*" 2>$null)
    if ($LASTEXITCODE -ne 0) { throw "tags illisibles dans $Repo" }
    $tags | Where-Object { $_ -cmatch "^$([regex]::Escape($Prefix))\d+\.\d+\.\d+$" } |
        Sort-Object { [version] $_.Substring($Prefix.Length) } | Select-Object -Last 1
}

function Get-TemplateEntry {
    # Version et options d'un template Copier. Une question cachée (when: false) est déduite : elle n'est pas une option.
    param([Parameter(Mandatory)] [string] $Path)
    $questions = Read-YamlFile (Join-Path $Path 'copier.yml')
    $options = foreach ($name in $questions.Keys | Where-Object { $_ -notmatch '^_' } | Sort-Object) {
        $question = $questions[$name]
        if ($question -isnot [System.Collections.IDictionary] -or (Get-Value $question 'when') -is [bool]) { continue }
        $choices = Get-Value $question 'choices'
        [ordered]@{
            name = $name; type = Get-Value $question 'type'; help = Get-Value $question 'help'
            choices = @(if ($choices -is [System.Collections.IDictionary]) { $choices.Values } elseif ($choices) { $choices })
        }
    }
    [ordered]@{ name = Split-Path $Path -Leaf; version = Get-LastTag $Path 'v'; options = @($options) }
}

function Get-LibEntries {
    # Paquets déclarés dans release.json. Une version vient des tags : un manifeste peut être en avance sur la publication.
    param([Parameter(Mandatory)] [string] $Path)
    $packages = (Get-Content -LiteralPath (Join-Path $Path 'release.json') -Raw | ConvertFrom-Json -AsHashtable).packages
    foreach ($id in $packages.Keys | Sort-Object) {
        $tag = Get-LastTag $Path "$id-v"
        [ordered]@{ id = $id; registry = $packages[$id].registry; path = $packages[$id].path; version = $tag ? $tag.Substring("$id-v".Length) : $null }
    }
}

function ConvertTo-Mebibyte([string] $Quantity, [string] $What = 'mémoire') {
    # Quantité de mémoire de Kubernetes, arrondie au Mio supérieur.
    $units = @{ '' = 1; k = 1e3; M = 1e6; G = 1e9; T = 1e12; Ki = 1KB; Mi = 1MB; Gi = 1GB; Ti = 1TB }
    if ($Quantity -cnotmatch '^(\d+(?:\.\d+)?)([kMGT]|[KMGT]i)?$') { throw "$What illisible : « $Quantity »" }
    [int] [math]::Ceiling([double]::Parse($Matches[1], [cultureinfo]::InvariantCulture) * $units["$($Matches[2])"] / 1MB)
}

function Get-ChartBrick($Values) {
    # Les briques du chart commun : ce que ses valeurs activent, avec des ressources.
    @($Values.Keys | Where-Object { $null -ne (Get-Value $Values "$_.enabled") -and (Get-Value $Values "$_.resources") } | Sort-Object)
}

function Get-ChartOverhead {
    # Mémoire que le chart ajoute lui-même à chaque brique, en Mio, écrite en clair dans son gabarit : la sauvegarde de
    # Postgres, et la migration, qui tourne à côté du reste pendant un déploiement.
    param([Parameter(Mandatory)] [string] $ChartPath, [Parameter(Mandatory)] [string[]] $Brick)
    $overhead = @{}
    foreach ($name in $Brick) {
        $file = Join-Path $ChartPath 'templates' "$name.yaml"
        if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "la brique « $name » n'a pas de gabarit templates/$name.yaml" }
        $overhead[$name] = @{ requests = 0; limits = 0 }
        $lines = @(Get-Content -LiteralPath $file)
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -notmatch '^(\s*)(?:- )?resources:(.*)$') { continue }
            $indent = $Matches[1].Length
            # Le bloc : les lignes plus en retrait qui suivent. Une ligne vide ne l'arrête pas.
            $block = @($Matches[2]; for ($j = $i + 1; $j -lt $lines.Count -and ($lines[$j] -notmatch '^(\s*)\S' -or $Matches[1].Length -gt $indent); $j++) { $lines[$j] }) -join "`n"
            # Les ressources réglées par les valeurs de la brique sont comptées avec elles.
            if ($block.Contains(".Values.$name.resources")) { continue }
            foreach ($kind in 'requests', 'limits') {
                # Une quantité non lue ne vaut jamais zéro. Chaque bloc du chart déclare les deux : une absence est une erreur.
                if ($block -notmatch "(?ms)^\s*${kind}:\s*\n(?:(?!^\s*(?:requests|limits):).)*?^\s*memory:\s*([^\s{]+)\s*$") { throw "$kind.memory illisible dans templates/$name.yaml, ligne $($i + 1)" }
                $overhead[$name][$kind] += ConvertTo-Mebibyte $Matches[1] "$kind.memory de templates/$name.yaml"
            }
        }
    }
    $overhead
}

function Get-AppReservation {
    # Mémoire réservée (requests) et plafond (limits) d'une app, en Mio. Pour chaque brique, le premier fichier de valeurs
    # qui la règle l'emporte, comme Helm : config.yaml de homelab, puis deploy/values.yaml de l'app, puis le chart (le dernier).
    param([Parameter(Mandatory)] [object[]] $Values, [hashtable] $Overhead = @{})
    $total = [ordered]@{ requestsMiB = 0; limitsMiB = 0 }
    foreach ($brick in Get-ChartBrick $Values[-1]) {
        $first = { param($path) foreach ($v in $Values) { $found = Get-Value $v $path; if ($null -ne $found) { return $found } } }
        if (-not (& $first "$brick.enabled")) { continue }
        foreach ($kind in 'requests', 'limits') {
            $total["${kind}MiB"] += ConvertTo-Mebibyte (& $first "$brick.resources.$kind.memory") "$brick.resources.$kind.memory"
            if ($Overhead[$brick]) { $total["${kind}MiB"] += $Overhead[$brick][$kind] }
        }
    }
    $total
}

function Get-NodeMemory {
    # Mémoire des machines d'un cluster, en Mio : ses hôtes dans l'inventaire Ansible, leur taille dans OpenTofu.
    param([Parameter(Mandatory)] [string] $HomelabPath, [Parameter(Mandatory)] [string] $Cluster)
    $hosts = Get-Value (Read-YamlFile (Join-Path $HomelabPath 'ansible' 'inventory.yml')) "all.children.$Cluster.hosts"
    if (-not $hosts) { throw "aucune machine pour le cluster « $Cluster » dans l'inventaire Ansible" }
    $tofu = Get-Content -LiteralPath (Join-Path $HomelabPath 'tofu' 'proxmox' 'main.tf') -Raw
    $sum = 0
    foreach ($name in $hosts.Keys) {
        # Le bloc de la ressource va jusqu'à sa dernière accolade, seule en début de ligne.
        $block = [regex]::Match($tofu, "(?ms)^resource `"[^`"]+`" `"$([regex]::Escape($name.Replace('-', '_')))`" \{.*?^\}")
        if ($block.Value -notmatch '(?m)^\s*dedicated\s*=\s*(\d+)') { throw "mémoire de $name introuvable dans tofu/proxmox/main.tf" }
        $sum += [int] $Matches[1]
    }
    $sum
}

function Get-PlatformMemory {
    # Mémoire de la plateforme d'un cluster, en Mio : la borne haute du « Total socle » de homelab/docs/07, une estimation
    # écrite à la main. Ses Go comptent pour des Gio : l'écart va dans le sens de la prudence.
    param([Parameter(Mandatory)] [string] $HomelabPath, [Parameter(Mandatory)] [string] $Cluster)
    $text = Get-Content -LiteralPath (Join-Path $HomelabPath 'docs' '07-plateforme-k3s-gitops.md') -Raw
    # Entre le titre de ce cluster et le titre suivant : le total d'un autre cluster ne compte pas.
    $section = [regex]::Match($text, "(?ms)^\*\*Cluster ``$([regex]::Escape($Cluster))``.*?(?=^\*\*Cluster |^#|\z)").Value
    if ($section -notmatch '(?m)^\| \*\*Total socle\*\* \|[^|]*?(\d+(?:,\d+)?) Go\*\* \|') { throw "ligne « Total socle » du cluster « $Cluster » introuvable dans homelab/docs/07-plateforme-k3s-gitops.md" }
    [int] ([double]::Parse($Matches[1].Replace(',', '.'), [cultureinfo]::InvariantCulture) * 1024)
}

function Get-ClusterEntry {
    # Un cluster de homelab/clusters : ses briques, ses apps et son budget mémoire.
    param([Parameter(Mandatory)] [string] $HomelabPath, [Parameter(Mandatory)] [string] $Name, [Parameter(Mandatory)] $Config, [Parameter(Mandatory)] [scriptblock] $ReadSource)
    $dir = Join-Path $HomelabPath 'clusters' $Name
    $components = foreach ($file in Get-ChildItem -LiteralPath (Join-Path $dir 'platform') -Filter *.yaml -ErrorAction SilentlyContinue | Where-Object Name -notlike '*.sops.yaml') {
        & $ReadSource "homelab, $($file.Name)" {
            foreach ($doc in @(Read-YamlFile $file.FullName -All) | Where-Object { (Get-Value $_ 'kind') -eq 'Application' }) {
                $charts = @(@(Get-Value $doc 'spec.source') + @(Get-Value $doc 'spec.sources') | Where-Object { $_ -and (Get-Value $_ 'chart') } |
                        ForEach-Object { "$($_.chart) $($_.targetRevision)" })
                [ordered]@{ name = Get-Value $doc 'metadata.name'; charts = $charts }
            }
        }
    }
    $chartDir = Join-Path $HomelabPath 'charts' 'app'
    $chart = & $ReadSource "homelab, valeurs du chart des apps ($Name)" { Read-YamlFile (Join-Path $chartDir 'values.yaml') }
    $overhead = if ($chart) { & $ReadSource "homelab, gabarits du chart des apps ($Name)" { Get-ChartOverhead -ChartPath $chartDir -Brick (Get-ChartBrick $chart) } }
    $configs = @(Get-ChildItem -Path (Join-Path $dir 'apps' '*' 'config.yaml') -ErrorAction SilentlyContinue)
    $apps = foreach ($file in $configs) {
        $app = $file.Directory.Name
        & $ReadSource "app $app" {
            if (-not $overhead) { throw 'chart des apps illisible' }
            $settings = Read-YamlFile $file.FullName
            $repo = $Config.repos | Where-Object { $_.name -eq $app } | Select-Object -First 1
            if (-not $repo) { throw "déployée sur « $Name », absente de repos.yaml" }
            # Au tag déployé, et non sur la branche en cours : c'est ce que lit ArgoCD.
            $own = git -C $repo.fullPath show "v$($settings.version):deploy/values.yaml" 2>$null | Out-String
            if ($LASTEXITCODE -ne 0) { throw "deploy/values.yaml illisible au tag v$($settings.version)" }
            $reserved = Get-AppReservation -Values @((Get-Value $settings 'values'), ($own | ConvertFrom-Yaml), $chart) -Overhead $overhead
            [ordered]@{ name = $app; version = "$($settings.version)"; exposure = $settings.exposure; requestsMiB = $reserved.requestsMiB; limitsMiB = $reserved.limitsMiB }
        }
    }
    $node = & $ReadSource "mémoire du cluster $Name" { Get-NodeMemory -HomelabPath $HomelabPath -Cluster $Name }
    $platform = & $ReadSource "mémoire de la plateforme ($Name)" { Get-PlatformMemory -HomelabPath $HomelabPath -Cluster $Name }
    # Le budget se calcule sur les plafonds : c'est ce que les apps peuvent prendre toutes ensemble. Une app illisible
    # manquerait à la somme : la mémoire libre est alors inconnue, et non surestimée.
    $limits = ($apps | ForEach-Object { $_.limitsMiB } | Measure-Object -Sum).Sum
    [ordered]@{
        name = $Name; components = @($components); apps = @($apps)
        memoryMiB = [ordered]@{
            total = $node; platform = $platform; apps = [int] $limits
            free = ($null -ne $node -and $null -ne $platform -and @($apps).Count -eq $configs.Count) ? ($node - $platform - [int] $limits) : $null
        }
    }
}

function Get-PlatformChart {
    # Ce que le chart commun des apps sait déployer : ses briques sont dans ses valeurs, et le schéma refuse tout ce qu'il ne nomme pas.
    param([Parameter(Mandatory)] [string] $HomelabPath)
    $chartDir = Join-Path $HomelabPath 'charts' 'app'
    $schema = Get-Content -LiteralPath (Join-Path $chartDir 'values.schema.json') -Raw | ConvertFrom-Json -AsHashtable
    $properties = $schema.properties
    $bricks = @(Get-ChartBrick (Read-YamlFile (Join-Path $chartDir 'values.yaml')))
    $refused = @($bricks | Where-Object { -not $properties.Contains($_) })
    if ($refused) { throw "briques dans values.yaml, absentes de values.schema.json : $($refused -join ', ')" }
    [ordered]@{
        version  = "$((Read-YamlFile (Join-Path $chartDir 'Chart.yaml')).version)"
        bricks   = $bricks
        exposure = @(Get-Value $properties 'exposure.enum')
        auth     = @(Get-Value $properties 'auth.properties.mode.enum')
        # Tout ce qui n'est pas nommé ici (volume, tâche planifiée, file…) n'est pas couvert.
        settings = @($properties.Keys | Sort-Object)
    }
}

function New-Catalog {
    # Le catalogue entier. Warnings liste les sources illisibles : leur valeur manque, le reste est juste.
    param([Parameter(Mandatory)] [string] $Root)
    $config = Read-ReposConfig -Root $Root
    $warnings = [System.Collections.Generic.List[string]]::new()
    $read = {
        param([string] $What, [scriptblock] $Action)
        try { & $Action } catch { $warnings.Add("$What : $($_.Exception.Message)") }
    }
    $active = @($config.repos | Where-Object { $_.status -eq 'active' })
    $path = { param($kind) ($active | Where-Object { $_.kind -eq $kind } | Select-Object -First 1).fullPath }

    $templates = foreach ($repo in $active | Where-Object { $_.kind -eq 'template' }) { & $read $repo.name { Get-TemplateEntry -Path $repo.fullPath } }
    $harnessPath = & $path 'harness'
    $harness = & $read 'harness' {
        $entry = Get-TemplateEntry -Path $harnessPath
        [ordered]@{ version = $entry.version; modules = @(($entry.options | Where-Object { $_.name -eq 'modules' }).choices); kinds = @(($entry.options | Where-Object { $_.name -eq 'kind' }).choices) }
    }
    $libs = & $read 'libs' { Get-LibEntries -Path (& $path 'libs') }
    $homelab = & $path 'infra'
    $chart = & $read 'homelab, réglages du chart des apps' { Get-PlatformChart -HomelabPath $homelab }
    $clusters = & $read 'homelab, clusters' {
        foreach ($dir in Get-ChildItem -LiteralPath (Join-Path $homelab 'clusters') -Directory -ErrorAction Stop) {
            Get-ClusterEntry -HomelabPath $homelab -Name $dir.Name -Config $config -ReadSource $read
        }
    }
    $apps = foreach ($repo in $active | Where-Object { $_.kind -in 'app', 'game' }) {
        $deployed = foreach ($cluster in $clusters) { $cluster.apps | Where-Object { $_.name -eq $repo.name } | ForEach-Object { @{ cluster = $cluster.name; exposure = $_.exposure } } }
        $deployed = @($deployed) | Select-Object -First 1
        $archi = Get-Value $repo 'archi'
        [ordered]@{
            name = $repo.name; archi = $archi; theme = Get-Value $repo 'theme'
            cluster = Get-Value $deployed 'cluster'; exposure = Get-Value $deployed 'exposure'
        }
    }
    [pscustomobject]@{
        Warnings = $warnings
        Data     = [ordered]@{
            archis = @(Get-AcceptedArchi); harness = $harness; templates = @($templates); libs = @($libs)
            platform = [ordered]@{ chart = $chart; clusters = @($clusters) }; apps = @($apps)
        }
    }
}

function Format-Catalog {
    # Le même contenu, lisible : c'est ce fichier que l'architecte lit en premier.
    param([Parameter(Mandatory)] $Data, [string[]] $Warnings = @())
    $list = { param($values) $values ? (($values | ForEach-Object { "``$_``" }) -join ', ') : '—' }
    $or = { param($value) $null -eq $value -or '' -eq $value ? '?' : $value }
    @(
        '# Capacités de l''écosystème', ''
        'Généré par `scripts/build-catalog.ps1` : ne pas modifier. Contient l''état du homelab, privé : ce fichier n''est pas versionné. Les règles d''affectation sont dans [`rules.md`](rules.md).', ''
        if ($Warnings) { '> **Incomplet.** Ces sources n''ont pas pu être lues, leur contenu manque ci-dessous :'; $Warnings | ForEach-Object { "> - $_" }; '' }
        '## Archis', ''
        'Celles que `new-project.ps1` sait créer. L''auth (`forward-auth` ou `oidc`) s''ajoute à toute archi qui a un back.', ''
        $Data.archis | ForEach-Object { "- $_" }
        ''
        '## Briques', ''
        "**Harness** $(& $or $Data.harness?.version), modules : $(& $list $Data.harness?.modules)."
        foreach ($template in $Data.templates) {
            '', "**$($template.name)** $(& $or $template.version)", ''
            foreach ($option in $template.options) { "- ``$($option.name)`` : $($option.help)$(if ($option.choices) { " ($($option.choices -join ', '))" })" }
        }
        '', '**libs**', ''
        foreach ($lib in $Data.libs) { "- ``$($lib.id)`` $($lib.version ? $lib.version : 'jamais publié') ($($lib.registry), ``$($lib.path)``)" }
        '', '## Plateforme', ''
        $chart = $Data.platform.chart
        if ($chart) {
            "Le chart commun des apps, $($chart.version), déploie $(& $list $chart.bricks), en exposition $(& $list $chart.exposure), avec l'auth $(& $list $chart.auth). Ses réglages : $(& $list $chart.settings). **Tout autre besoin n'est pas couvert.**"
        }
        foreach ($cluster in $Data.platform.clusters) {
            $memory = $cluster.memoryMiB
            '', "### Cluster ``$($cluster.name)``", ''
            "Mémoire (Mio) : $(& $or $memory.total) au total, $(& $or $memory.platform) pour la plateforme, $($memory.apps) de plafonds pour les apps, **$(& $or $memory.free) libres**.", ''
            '**Une estimation, pas une mesure.** La part de la plateforme vient d''un ordre de grandeur écrit à la main dans `homelab/docs/07-plateforme-k3s-gitops.md` : une brique ajoutée depuis n''y est pas. Les plafonds des apps comptent la sauvegarde de la base et la migration d''un déploiement, mais pas l''ancien pod qui reste le temps que le nouveau démarre, ni ce que le système garde sur la machine. Garder la marge de `rules.md`, et mesurer avant une décision serrée.', ''
            '| App | Version | Exposition | Réservé (Mio) | Plafond (Mio) |', '|---|---|---|---|---|'
            foreach ($app in $cluster.apps) { "| $($app.name) | $($app.version) | $($app.exposure) | $($app.requestsMiB) | $($app.limitsMiB) |" }
            '', 'Briques de la plateforme :', ''
            foreach ($component in $cluster.components) { "- $($component.name)$(if ($component.charts) { " ($($component.charts -join ', '))" })" }
        }
        '', '## Apps', '', '| App | Front | Back | Base | Auth | Déployée |', '|---|---|---|---|---|---|'
        foreach ($app in $Data.apps) {
            $a = $app.archi
            "| $($app.name) | $(& $or (Get-Value $a 'frontend')) | $(& $or (Get-Value $a 'backend')) | $((Get-Value $a 'postgres') ? 'oui' : 'non') | $(& $or (Get-Value $a 'auth')) | $($app.cluster ? "$($app.cluster), $($app.exposure)" : 'non') |"
        }
    ) -join "`n"
}

Export-ModuleMember -Function New-Catalog, Format-Catalog, Get-TemplateEntry, Get-LibEntries, ConvertTo-Mebibyte, Get-AppReservation, Get-NodeMemory, Get-PlatformMemory, Get-PlatformChart
