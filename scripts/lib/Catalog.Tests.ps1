BeforeAll {
    Import-Module powershell-yaml
    Import-Module (Join-Path $PSScriptRoot 'Services.psm1') -Force
    Import-Module (Join-Path $PSScriptRoot 'Catalog.psm1') -Force

    # Un écosystème factice : un dépôt de chaque sorte, avec les seuls fichiers que lit le catalogue.
    function New-File([string] $Path, [string] $Text) {
        New-Item -ItemType Directory -Force (Split-Path $Path) | Out-Null
        Set-Content -LiteralPath $Path -Value $Text -Encoding utf8NoBOM
    }
    function New-Repo([string] $Path, [string[]] $Tags) {
        git init -q -b main $Path
        git -C $Path -c core.autocrlf=false add .
        git -C $Path -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q -m init
        foreach ($tag in $Tags) { git -C $Path tag $tag }
    }
    function New-Ecosystem([string] $Root) {
        New-File "$Root/repos.yaml" @'
owner: someone
repos:
  - { name: homelab, kind: infra, status: active }
  - { name: harness, kind: harness, status: active }
  - { name: template-react, kind: template, status: active }
  - { name: template-later, kind: template, status: planned }
  - { name: libs, kind: libs, status: active }
  - { name: shop, kind: app, status: active, theme: app, archi: { frontend: react, backend: dotnet, postgres: true, auth: none } }
  - { name: draft, kind: app, status: active, archi: { frontend: react, backend: none, postgres: false, auth: none } }
'@
        New-File "$Root/harness/copier.yml" @'
_subdirectory: template
kind: { type: str, choices: { "Application": app, "Racine": root } }
modules: { type: str, multiselect: true, choices: [react, dotnet] }
app_images: { type: bool, default: true, when: false }
'@
        New-Repo "$Root/harness" 'v0.9.0', 'v0.10.0', 'v0.10.0-rc'
        New-File "$Root/template-react/copier.yml" @'
theme: { type: str, help: Le thème, choices: { "tech : anguleux": tech, "app : doux": app } }
back_port: { type: int, help: Le port, when: "{{ has_backend }}" }
hidden: { type: str, when: false }
'@
        New-Repo "$Root/template-react" 'v1.0.0'
        New-File "$Root/libs/release.json" '{ "packages": { "ui": { "registry": "npm", "path": "node/ui" }, "new": { "registry": "nuget", "path": "dotnet/new" } } }'
        New-Repo "$Root/libs" 'ui-v0.2.0', 'ui-v0.10.0'
        New-File "$Root/shop/deploy/values.yaml" "frontend: { enabled: true }`nbackend: { enabled: true, resources: { limits: { memory: 1Gi } } }`npostgres: { enabled: true }"
        New-Repo "$Root/shop" 'v1.2.0'
        # Après le tag déployé : ne compte pas.
        New-File "$Root/shop/deploy/values.yaml" 'frontend: { enabled: false }'
        New-File "$Root/homelab/charts/app/Chart.yaml" 'version: 0.3.0'
        New-File "$Root/homelab/charts/app/values.schema.json" '{ "properties": { "exposure": { "enum": ["prive", "public"] }, "auth": { "properties": { "mode": { "enum": ["none"] } } }, "frontend": {}, "backend": {}, "postgres": {} } }'
        New-File "$Root/homelab/charts/app/values.yaml" @'
frontend: { enabled: false, resources: { requests: { memory: 16Mi }, limits: { memory: 64Mi } } }
backend: { enabled: false, resources: { requests: { memory: 96Mi }, limits: { memory: 256Mi } } }
postgres: { enabled: false, resources: { requests: { memory: 256Mi }, limits: { memory: 512Mi } } }
'@
        foreach ($brick in 'frontend', 'backend') { New-File "$Root/homelab/charts/app/templates/$brick.yaml" "resources:`n  {{- toYaml .Values.$brick.resources | nindent 2 }}" }
        New-File "$Root/homelab/charts/app/templates/postgres.yaml" @'
sidecar:
  resources:
    requests:
      cpu: 20m
      memory: 64Mi
    limits:
      memory: 256Mi
---
resources:
  {{- toYaml .Values.postgres.resources | nindent 2 }}
---
job:
  resources:
    requests:
      memory: 32Mi

    limits:
      memory: 128Mi
'@
        New-File "$Root/homelab/clusters/home/platform/tools.yaml" @'
kind: Application
metadata: { name: traefik }
spec: { source: { chart: traefik, targetRevision: 1.2.3 } }
---
kind: Application
metadata: { name: database }
spec: { sources: [ { chart: operator, targetRevision: 4.5.6 }, { path: clusters/home/database } ] }
---
kind: AppProject
metadata: { name: platform }
'@
        New-File "$Root/homelab/clusters/home/platform/token.sops.yaml" 'kind: Application'
        New-File "$Root/homelab/clusters/home/apps/shop/config.yaml" "version: 1.2.0`nexposure: public`nvalues: { postgres: { resources: { requests: { memory: 300Mi } } } }"
        New-File "$Root/homelab/ansible/inventory.yml" "all: { children: { home: { hosts: { k3s-01: } }, edge: { hosts: { edge-01: } } } }"
        New-File "$Root/homelab/tofu/proxmox/main.tf" @'
resource "container" "edge_01" {
  memory {
    dedicated = 512
  }
}

resource "vm" "k3s_01" {
  memory {
    dedicated = 10240
  }
}
'@
        New-File "$Root/homelab/docs/07-plateforme-k3s-gitops.md" "**Cluster ``vps`` :**`n`n| **Total socle** | **≈ 1–9 Go** |`n`n**Cluster ``home`` (socle) :**`n`n| ArgoCD | ~1 Go |`n| **Total socle** | **≈ 2,2–2,5 Go** |`n`n# Suite`n"
    }
}

Describe 'New-Catalog' {
    BeforeAll {
        $root = Join-Path $TestDrive 'services'
        New-Ecosystem $root
        $catalog = New-Catalog -Root $root
        $data = $catalog.Data
        $cluster = $data.platform.clusters[0]
    }

    It 'lit tout sans avertissement' { $catalog.Warnings | Should -BeNullOrEmpty }

    It 'donne la dernière version publiée, comparée en nombres et sans les préversions' {
        $data.harness.version | Should -Be 'v0.10.0'
        ($data.libs | Where-Object { $_.id -eq 'ui' }).version | Should -Be '0.10.0'
        ($data.libs | Where-Object { $_.id -eq 'new' }).version | Should -BeNullOrEmpty
    }

    It 'liste les modules et les types du harness' {
        $data.harness.modules | Should -Be 'react', 'dotnet'
        $data.harness.kinds | Sort-Object | Should -Be 'app', 'root'
    }

    It 'ne garde que les templates actifs, et leurs questions posées' {
        $data.templates.name | Should -Be 'template-react'
        $data.templates[0].options.name | Should -Be 'back_port', 'theme'
        $data.templates[0].options[1].choices | Sort-Object | Should -Be 'app', 'tech'
    }

    It 'dit ce que le chart sait déployer' {
        $data.platform.chart.version | Should -Be '0.3.0'
        $data.platform.chart.bricks | Should -Be 'backend', 'frontend', 'postgres'
        $data.platform.chart.exposure | Should -Be 'prive', 'public'
        $data.platform.chart.auth | Should -Be 'none'
    }

    It 'liste les Applications de la plateforme et leurs charts, sans ouvrir les secrets' {
        $cluster.components.name | Should -Be 'traefik', 'database'
        $cluster.components[0].charts | Should -Be 'traefik 1.2.3'
        $cluster.components[1].charts | Should -Be 'operator 4.5.6'
    }

    It 'compte la mémoire d''une app au tag déployé, homelab puis l''app puis le chart, avec ce que le chart ajoute' {
        $cluster.apps[0].requestsMiB | Should -Be (16 + 96 + 300 + 64 + 32)
        $cluster.apps[0].limitsMiB | Should -Be (64 + 1024 + 512 + 256 + 128)
    }

    It 'calcule la mémoire libre sur la borne haute de la plateforme de ce cluster et les plafonds des apps' {
        $cluster.memoryMiB.total | Should -Be 10240
        $cluster.memoryMiB.platform | Should -Be 2560
        $cluster.memoryMiB.free | Should -Be (10240 - 2560 - 1984)
    }

    It 'dit où chaque app est déployée' {
        ($data.apps | Where-Object { $_.name -eq 'shop' }).cluster | Should -Be 'home'
        ($data.apps | Where-Object { $_.name -eq 'draft' }).cluster | Should -BeNullOrEmpty
    }

    It 'se convertit en JSON et en Markdown' {
        ($data | ConvertTo-Json -Depth 12 | ConvertFrom-Json).platform.clusters[0].apps[0].name | Should -Be 'shop'
        $text = Format-Catalog -Data $data -Warnings $catalog.Warnings
        $text | Should -Match '\*\*5696 libres\*\*'
        $text | Should -Match '\| shop \| react \| dotnet \| oui \| none \| home, public \|'
        $text | Should -Match '\| draft \| react \| none \| non \| none \| non \|'
        $text | Should -Match 'Une estimation, pas une mesure'
        $text | Should -Not -Match 'Incomplet'
    }
}

Describe 'ConvertTo-Mebibyte' {
    It 'lit <Quantity> comme <Expected> Mio' -ForEach @(
        @{ Quantity = '64Mi'; Expected = 64 }, @{ Quantity = '1.5Gi'; Expected = 1536 }, @{ Quantity = '512M'; Expected = 489 }
        @{ Quantity = '1048576'; Expected = 1 }, @{ Quantity = '1Ki'; Expected = 1 }
    ) { ConvertTo-Mebibyte $Quantity | Should -Be $Expected }
    It 'refuse <_>' -ForEach '', '12mi', '-1Mi', '1 Gi' { { ConvertTo-Mebibyte $_ } | Should -Throw '*illisible*' }
}

Describe 'New-Catalog avec une source abîmée' {
    BeforeEach {
        $root = Join-Path $TestDrive ([guid]::NewGuid())
        New-Ecosystem $root
    }

    It 'signale <What>, et garde le reste' -ForEach @(
        @{ What = 'un budget illisible'; File = 'homelab/docs/07-plateforme-k3s-gitops.md'; Text = 'rien'; Warning = '*Total socle*' }
        @{ What = 'une machine inconnue'; File = 'homelab/tofu/proxmox/main.tf'; Text = ''; Warning = '*k3s-01 introuvable*' }
        @{ What = 'un tag déployé absent'; File = 'homelab/clusters/home/apps/shop/config.yaml'; Text = "version: 9.9.9`nexposure: public"; Warning = '*app shop*v9.9.9*' }
        @{ What = 'une quantité illisible'; File = 'homelab/clusters/home/apps/shop/config.yaml'; Text = "version: 1.2.0`nvalues: { backend: { resources: { limits: { memory: lots } } } }"; Warning = '*app shop*backend.resources.limits.memory*lots*' }
        @{ What = 'une brique sans gabarit'; File = 'homelab/charts/app/templates/postgres.yaml'; Text = $null; Warning = '*postgres*pas de gabarit*' }
        @{ What = 'une quantité réglée ailleurs'; File = 'homelab/charts/app/templates/postgres.yaml'; Text = "resources:`n  requests:`n    memory: {{ .Values.other }}`n  limits:`n    memory: 64Mi"; Warning = '*requests.memory illisible*postgres.yaml, ligne 1' }
        @{ What = 'une brique que le schéma refuse'; File = 'homelab/charts/app/values.schema.json'; Text = '{ "properties": { "frontend": {}, "backend": {} } }'; Warning = '*absentes de values.schema.json : postgres' }
        @{ What = 'un template cassé'; File = 'template-react/copier.yml'; Text = 'a: [b'; Warning = 'template-react*' }
        @{ What = 'un release.json cassé'; File = 'libs/release.json'; Text = '{'; Warning = 'libs*' }
    ) {
        if ($null -eq $Text) { Remove-Item -LiteralPath (Join-Path $root $File) } else { Set-Content -LiteralPath (Join-Path $root $File) -Value $Text }
        $catalog = New-Catalog -Root $root
        $catalog.Warnings[0] | Should -BeLike $Warning
        # Un chart illisible laisse aussi ses apps sans plafond : leur avertissement suit la cause.
        @($catalog.Warnings | Where-Object { $_ -notlike 'app shop : chart des apps illisible' }) | Should -HaveCount 1
        $catalog.Data.harness.version | Should -Be 'v0.10.0'
        $catalog.Data.platform.clusters[0].components.name | Should -Contain 'traefik'
        Format-Catalog -Data $catalog.Data -Warnings $catalog.Warnings | Should -Match 'Incomplet'
    }

    It 'ne donne pas de mémoire libre fausse quand <What> manque' -ForEach @(
        @{ What = 'la taille du nœud'; File = 'homelab/tofu/proxmox/main.tf'; Text = '' }
        @{ What = 'une app'; File = 'homelab/clusters/home/apps/shop/config.yaml'; Text = "version: 9.9.9`nexposure: public" }
    ) {
        Set-Content -LiteralPath (Join-Path $root $File) -Value $Text
        (New-Catalog -Root $root).Data.platform.clusters[0].memoryMiB.free | Should -BeNullOrEmpty
    }

    It 'signale un homelab non cloné' {
        Rename-Item (Join-Path $root 'homelab') 'elsewhere'
        $catalog = New-Catalog -Root $root
        $catalog.Warnings | Should -HaveCount 2
        $catalog.Data.platform.clusters | Should -BeNullOrEmpty
        Format-Catalog -Data $catalog.Data -Warnings $catalog.Warnings | Should -Match 'homelab'
    }
}
