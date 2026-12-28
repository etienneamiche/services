BeforeAll {
    Import-Module (Join-Path $PSScriptRoot 'Roadmap.psm1') -Force
    $sample = @'
# Roadmap — `wiki`

Chaque ligne numérotée est une feature.

1. **Hors de toute version**

---

## `v0.1` — Cœur documentaire

*Objectif : lire et écrire,
puis exporter.*

1. **Référentiel et CRUD (`db` + `api`)**
   - Migration initiale.
     - Détail en retrait.
   - Permissions.
2. **Consultation (`web`)** (#7) : l'accueil.

---

## v0.2 - Capture

3. **Envoi depuis le téléphone**

Un paragraphe au bord.
   - Une ligne en retrait qui n'appartient à rien.

## Horizon

- **`v1.1`** : plus tard.
4. **Hors version**
'@
}

Describe 'ConvertFrom-Roadmap' {
    BeforeAll { $items = @(ConvertFrom-Roadmap -Lines ($sample -split '\r?\n')) }

    It 'ne garde que les features d''une version' {
        $items.Title | Should -Be 'Référentiel et CRUD (db + api)', 'Consultation (web)', 'Envoi depuis le téléphone'
        $items.Version | Should -Be 'v0.1', 'v0.1', 'v0.2'
    }
    It 'lit l''objectif, le nom de la version et le numéro déjà écrit' {
        $items[0].Goal | Should -Be 'Objectif : lire et écrire, puis exporter.'
        $items[2].VersionName | Should -Be 'Capture'
        $items[0].Issue | Should -BeNullOrEmpty
        $items[1].Issue | Should -Be 7
    }
    It 'rattache à la feature ses lignes en retrait, et elles seules' {
        $items[0].Details | Should -HaveCount 3
        $items[1].Details | Should -Be "l'accueil."
        $items[2].Details | Should -HaveCount 0
    }
    It 'retire la mise en forme d''un titre, pas l''étoile d''un chemin' {
        (ConvertFrom-Roadmap -Lines '## v1', '1. **API *Agents* (`/api/external/*`, `/api/mcp/*`)**').Title | Should -Be 'API Agents (/api/external/*, /api/mcp/*)'
    }
    It 'refuse une feature sans gras plutôt que de l''oublier' {
        { ConvertFrom-Roadmap -Lines '## v0.1', '1. **Une**', '2. Deux' } | Should -Throw '*ligne 3*2. Deux*'
    }
    It 'ne rend rien pour un fichier vide' { ConvertFrom-Roadmap -Lines @() | Should -BeNullOrEmpty }
    It 'ne rend rien pour un fichier sans version' { ConvertFrom-Roadmap -Lines '# Roadmap', '', '- à faire' | Should -BeNullOrEmpty }
}

Describe 'Format-RoadmapIssue' {
    It 'reprend la liste sans son retrait commun, et cite la version' {
        $body = Format-RoadmapIssue (ConvertFrom-Roadmap -Lines ($sample -split '\r?\n'))[0]
        $body | Should -Match '(?m)^- Migration initiale\.$'
        $body | Should -Match '(?m)^  - Détail en retrait\.$'
        $body | Should -Match '- \[ \] À préciser par `/spec`\.'
        $body | Should -Match 'version v0\.1 \(Cœur documentaire\).*lire et écrire'
    }
    It 'reprend le titre quand la feature n''a pas de détail' {
        Format-RoadmapIssue (ConvertFrom-Roadmap -Lines ($sample -split '\r?\n'))[2] | Should -Match '(?m)^Envoi depuis le téléphone$'
    }
}

Describe 'Publish-Roadmap (gh factice)' {
    BeforeEach {
        $file = Join-Path $TestDrive 'ROADMAP.md'
        Set-Content -LiteralPath $file -Value $sample -NoNewline
        $script:Next = 20; $script:Milestones = @('v0.1'); $script:Issues = @(); $script:Calls = @(); $script:FailOn = ''
        Mock gh -ModuleName Roadmap {
            $script:Calls += , "$args"
            $global:LASTEXITCODE = 0
            if ($script:FailOn -and "$args" -match $script:FailOn) { $global:LASTEXITCODE = 1; return 'boum' }
            if ("$args" -match '^api --paginate') { return $script:Milestones }
            if ("$args" -match '^issue list') { return ConvertTo-Json -InputObject @($script:Issues) -Depth 5 }
            if ("$args" -match '^issue create') { $script:Next++; return "https://github.com/o/wiki/issues/$($script:Next)" }
        }
    }

    It 'crée ce qui manque, dans l''ordre, et écrit les numéros sans changer le reste' {
        $rows = @(Publish-Roadmap -Path $file -Repo 'o/wiki')
        $rows.Issue | Should -Be 21, 7, 22
        $rows.Etat | Should -Be 'créée', 'déjà publiée', 'créée'
        @($Calls -match '^api repos/o/wiki/milestones').Count | Should -Be 1
        $expected = $sample.Replace('(`db` + `api`)**', '(`db` + `api`)** (#21)').Replace('téléphone**', 'téléphone** (#22)')
        Get-Content -LiteralPath $file -Raw | Should -BeExactly $expected
    }
    It 'ne crée rien une seconde fois' {
        Publish-Roadmap -Path $file -Repo 'o/wiki' | Out-Null
        $script:Calls = @()
        (Publish-Roadmap -Path $file -Repo 'o/wiki').Etat | Should -Be 'déjà publiée', 'déjà publiée', 'déjà publiée'
        $Calls -match 'create|milestones -f' | Should -BeNullOrEmpty
    }
    It 'garde les numéros déjà créés quand une création échoue, et reprend ensuite' {
        $script:FailOn = 'issue create.*téléphone'
        { Publish-Roadmap -Path $file -Repo 'o/wiki' } | Should -Throw '*boum*'
        Get-Content -LiteralPath $file -Raw | Should -Match '\(#21\)'
        $script:FailOn = ''
        (Publish-Roadmap -Path $file -Repo 'o/wiki').Issue | Should -Be 21, 7, 22
    }
    It 'retrouve une issue créée dont le numéro n''avait pas été écrit' {
        $script:Issues = @(@{ number = 5; title = 'Référentiel et CRUD (db + api)'; milestone = @{ title = 'v0.1' } }, @{ number = 6; title = 'Envoi depuis le téléphone'; milestone = $null })
        $rows = @(Publish-Roadmap -Path $file -Repo 'o/wiki')
        $rows.Issue | Should -Be 5, 7, 21
        $rows[0].Etat | Should -Be 'retrouvée'
    }
    It 'se limite aux versions demandées, et place la carte de chaque issue créée' {
        $script:Cards = @()
        (Publish-Roadmap -Path $file -Repo 'o/wiki' -Item (Read-Roadmap -Path $file -Version 'v0.2') -OnCreated { param($n) $script:Cards += $n }).Issue | Should -Be 21
        $script:Cards | Should -Be 21
    }
    It 'garde les fins de ligne CRLF' {
        Set-Content -LiteralPath $file -Value ($sample -replace '\r?\n', "`r`n") -NoNewline
        Publish-Roadmap -Path $file -Repo 'o/wiki' | Out-Null
        Get-Content -LiteralPath $file -Raw | Should -Not -Match '(?<!\r)\n'
    }
    It 'dit quelles versions existent quand on en demande une absente' {
        $bad = Join-Path $TestDrive 'mauvaise.md'
        Set-Content $bad "## ``v0.1`` — Nom`n`n1. Sans gras"
        { Read-Roadmap -Path $bad } | Should -Throw '*mauvaise.md : ligne 3*'
        { Read-Roadmap -Path $file -Version 'v0.1', 'v0.9' } | Should -Throw '*pour v0.9 (versions trouvées : v0.1, v0.2)'
    }
    It 'refuse une roadmap sans feature (<_>)' -ForEach '# Roadmap', '' {
        Set-Content -LiteralPath $file -Value $_ -NoNewline
        { Publish-Roadmap -Path $file -Repo 'o/wiki' } | Should -Throw '*aucune feature*'
    }
}

Describe 'Copy-ProjectDraft' {
    It 'range chaque brouillon, remplace l''ARCHITECTURE.md du harness et garde les originaux' {
        $drafts, $project = (Join-Path $TestDrive 'drafts'), (Join-Path $TestDrive 'project')
        New-Item -ItemType Directory -Force $drafts, $project | Out-Null
        foreach ($name in 'SPEC.md', 'INFRA.md', 'ARCHITECTURE.md', 'ROADMAP.md', 'notes.txt') { Set-Content (Join-Path $drafts $name) "draft $name" }
        Set-Content (Join-Path $project 'ARCHITECTURE.md') 'à compléter'
        $result = Copy-ProjectDraft -Drafts $drafts -Project $project
        $result.Copied | Should -Be 'SPEC.md', 'INFRA.md', 'ARCHITECTURE.md', 'ROADMAP.md'
        $result.Other | Should -Be 'notes.txt'
        Get-ChildItem $drafts | Should -HaveCount 5
        Get-Content (Join-Path $project 'ARCHITECTURE.md') | Should -Be 'draft ARCHITECTURE.md'
        Get-Content (Join-Path $project 'docs' 'INFRA.md') | Should -Be 'draft INFRA.md'
    }

    Context 'AGENTS.md' {
        BeforeEach {
            $root = Join-Path $TestDrive (New-Guid)
            $drafts, $project = (Join-Path $root 'drafts'), (Join-Path $root 'project')
            New-Item -ItemType Directory -Force $drafts, $project | Out-Null
            Set-Content (Join-Path $drafts 'SPEC.md') 'draft SPEC.md'
            $agents = Join-Path $project 'AGENTS.md'
            $template = "# wiki`n`n## Spécificités de ce projet`n`n*À compléter : ce qui distingue ce projet des conventions communes (domaine, contraintes, pièges connus).*`n`n## Conventions communes`n`n@.harness/conventions/core.md`n"
        }

        It 'met le brouillon à la place de la ligne à compléter, sans toucher au reste (<Name>)' -ForEach @(
            @{ Name = 'LF'; Newline = "`n" }
            @{ Name = 'CRLF'; Newline = "`r`n" }
        ) {
            Set-Content $agents $template.Replace("`n", $Newline) -NoNewline
            Set-Content (Join-Path $drafts 'AGENTS.md') "- Coût en `$ : `$0, `$& et `$1.`r`n- **Piège** : é.`n"
            $result = Copy-ProjectDraft -Drafts $drafts -Project $project
            $result.Copied | Should -Be 'SPEC.md', 'AGENTS.md'
            $result.Other | Should -BeNullOrEmpty
            $expected = "# wiki`n`n## Spécificités de ce projet`n`n- Coût en `$ : `$0, `$& et `$1.`n- **Piège** : é.`n`n## Conventions communes`n`n@.harness/conventions/core.md`n"
            # En octets : l'absence de BOM compte aussi.
            [IO.File]::ReadAllBytes($agents) | Should -Be ([Text.Encoding]::UTF8.GetBytes($expected.Replace("`n", $Newline)))
        }

        It 'ne change rien sans brouillon' {
            Set-Content $agents $template -NoNewline
            (Copy-ProjectDraft -Drafts $drafts -Project $project).Copied | Should -Be 'SPEC.md'
            Get-Content $agents -Raw | Should -BeExactly $template
        }

        It 'refuse, sans rien écrire, si la ligne est introuvable' {
            Set-Content (Join-Path $drafts 'AGENTS.md') '- Brouillon.'
            Set-Content $agents '# wiki' -NoNewline
            { Copy-ProjectDraft -Drafts $drafts -Project $project } | Should -Throw '*Aucun brouillon*'
            Get-Content $agents -Raw | Should -BeExactly '# wiki'
            Join-Path $project 'docs' | Should -Not -Exist
        }

        It 'refuse, sans rien écrire, si le projet n''a pas d''AGENTS.md' {
            Set-Content (Join-Path $drafts 'AGENTS.md') '- Brouillon.'
            { Copy-ProjectDraft -Drafts $drafts -Project $project } | Should -Throw '*Aucun brouillon*'
            Get-ChildItem $project | Should -BeNullOrEmpty
        }
    }
}
