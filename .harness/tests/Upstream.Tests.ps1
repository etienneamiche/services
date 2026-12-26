#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.5' }

# Autotests de upstream-diff.ps1 (/upstream) : une petite source Copier et un projet qui en vient, hors réseau.
# Lancés par `.harness/tools/doctor.ps1 -Deep`.

BeforeDiscovery {
    $script:NoCopier = -not (Get-Command copier -ErrorAction SilentlyContinue)
}

Describe 'upstream-diff (/upstream)' -Skip:$NoCopier {
    BeforeAll {
        [Console]::OutputEncoding = [Text.Encoding]::UTF8
        function Write-File([string] $Path, [string] $Text) {
            New-Item -ItemType Directory -Force (Split-Path $Path) | Out-Null
            [IO.File]::WriteAllText($Path, $Text)
        }
        function Invoke-Commit([string] $Dir, [string] $Message) {
            git -C $Dir add --all 2>&1 | Out-Null
            git -C $Dir -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false -c core.hooksPath= commit -q -m $Message
        }
        $script:Src = Join-Path $TestDrive 'source'
        Write-File (Join-Path $Src 'copier.yml') "_subdirectory: template`n_answers_file: .copier-answers.brique.yml`n_skip_if_exists:`n  # au projet`n  - src/pages/**`n  - `"notes.md`"`n`nproject_name:`n  type: str`n"
        Write-File (Join-Path $Src 'template' '{{ _copier_conf.answers_file }}.jinja') '{{ _copier_answers | to_nice_yaml }}'
        Write-File (Join-Path $Src 'template' 'config.txt.jinja') "nom={{ project_name }}`nport=1`n"
        Write-File (Join-Path $Src 'template' 'same.txt') "un`ndeux`n"
        Write-File (Join-Path $Src 'template' 'gone.txt') "x`n"
        Write-File (Join-Path $Src 'template' 'été.txt') "x`n"
        [IO.File]::WriteAllBytes((Join-Path $Src 'template' 'logo.bin'), [byte[]](0, 1, 2, 255))
        Write-File (Join-Path $Src 'template' 'notes.md') "x`n"
        Write-File (Join-Path $Src 'template' 'src' 'pages' 'home.txt') "x`n"
        git init -q -b main $Src
        Invoke-Commit $Src 'v1'; git -C $Src tag v1.0.0
        # Une version plus récente : elle ne doit pas paraître dans l'écart.
        Write-File (Join-Path $Src 'template' 'same.txt') "un`ndeux`ntrois`n"
        Invoke-Commit $Src 'v2'; git -C $Src tag v2.0.0

        $script:Proj = Join-Path $TestDrive 'projet'
        $script:Tool = Join-Path $Proj '.harness' 'tools' 'upstream-diff.ps1'
        New-Item -ItemType Directory -Force (Split-Path $Tool) | Out-Null
        Copy-Item (Join-Path $PSScriptRoot '..' 'tools' 'upstream-diff.ps1') $Tool
        New-Item -ItemType Directory -Force (Join-Path $Proj '.harness' 'hooks') | Out-Null
        Copy-Item (Join-Path $PSScriptRoot '..' 'hooks' 'HarnessHooks.psm1') (Join-Path $Proj '.harness' 'hooks')
        # Le motif d'un module compte comme ceux du cœur.
        Write-File (Join-Path $Proj '.harness' 'modules' 'm' 'module.json') '{ "structural": ["^front/gone\\.txt$"] }'
        Write-File (Join-Path $Proj '.harness' 'structural.txt') "# commentaire`n^front/config\.txt$`n"
        $front = Join-Path $Proj 'front'
        Write-File (Join-Path $front '.copier-answers.brique.yml') "_commit: v1.0.0`n_src_path: $($Src -replace '\\', '/')`nproject_name: demo`n"
        Write-File (Join-Path $front 'config.txt') "nom=demo`nport=2`n"
        # Fins de ligne de Windows : pas un changement.
        Write-File (Join-Path $front 'same.txt') "un`r`ndeux`r`n"
        Write-File (Join-Path $front 'notes.md') "à moi`n"
        Write-File (Join-Path $front 'src' 'pages' 'home.txt') "à moi`n"
        Write-File (Join-Path $front 'ajout.txt') "x`n"
        Write-File (Join-Path $front 'été.txt') "y`n"
        [IO.File]::WriteAllBytes((Join-Path $front 'logo.bin'), [byte[]](0, 1, 2, 254))
        git init -q -b main $Proj
        Invoke-Commit $Proj 'init'
        $script:Before = git -C $Proj status --porcelain --untracked-files=all | Out-String

        $script:Temps = { @(Get-ChildItem ([IO.Path]::GetTempPath()) -Directory -Filter 'upstream-*' | Where-Object Name -match '^upstream-[0-9a-f]{32}$').Name }
        $script:Leftovers = & $Temps
        $script:Out = (pwsh -NoProfile -NonInteractive -File $Tool 2>&1) -join "`n"
        $script:Code = $LASTEXITCODE
    }

    It 'montre les fichiers suivis que le projet a changés, avec leur diff' {
        $Code | Should -Be 0 -Because $Out
        $Out | Should -Match '`front/config\.txt` \(modifié, bloc structurel\)'
        $Out | Should -Match '`front/gone\.txt` \(supprimé, bloc structurel\)'
        $Out | Should -Match '(?m)^-port=1$'
        $Out | Should -Match '(?m)^\+port=2$'
    }
    It 'ne montre ni les fins de ligne, ni le retard de version, ni les ajouts du projet' {
        $Out | Should -Not -Match 'same\.txt'
        $Out | Should -Not -Match 'ajout\.txt'
    }
    It 'nomme à part les fichiers que la source ne met jamais à jour, sans leur diff' {
        $Out | Should -Match 'Au projet, jamais mis à jour par la source : front/notes\.md, front/src/pages/home\.txt'
        $Out | Should -Not -Match 'à moi'
    }
    It 'voit un chemin accentué et un fichier binaire' {
        $Out | Should -Match '`front/été\.txt` \(modifié\)'
        $Out | Should -Match '`front/logo\.bin` \(modifié\)'
    }
    It 'n''écrit rien dans le projet, et ne laisse aucun dossier temporaire' {
        @(& $Temps | Where-Object { $_ -notin $Leftovers }) | Should -BeNullOrEmpty
        git -C $Proj status --porcelain --untracked-files=all | Out-String | Should -Be $Before
    }
    It 'compare à une copie de travail de la source : un changement porté n''apparaît plus' {
        Write-File (Join-Path $Src 'template' 'config.txt.jinja') "nom={{ project_name }}`nport=2`n"
        try { $names = (pwsh -NoProfile -NonInteractive -File $Tool -Brick brique -Source $Src -Names 2>&1) -join "`n" }
        finally { git -C $Src checkout -q -- . }
        $names | Should -Not -Match 'config\.txt'
        $names | Should -Match '`front/same\.txt` \(modifié\)'
        $names | Should -Not -Match '```'
    }
    It 'lit _skip_if_exists en ligne, et refuse de se taire quand il est illisible : <Yaml>' -ForEach @(
        @{ Yaml = '["src/pages/**", notes.md]'; Expected = 'Au projet, jamais mis à jour par la source : front/notes\.md, front/src/pages/home\.txt' }
        @{ Yaml = '["src/pages/**", "a,b/**"]'; Expected = '`front/notes\.md`' }
        @{ Yaml = '[]'; Expected = '`front/notes\.md`' }
        @{ Yaml = '"{{ x }}"'; Expected = 'ÉCHEC : _skip_if_exists illisible' }
    ) {
        $file = Join-Path $Src 'copier.yml'
        $saved = Get-Content $file -Raw
        try {
            [IO.File]::WriteAllText($file, ($saved -replace '(?ms)^_skip_if_exists:.*?(?=^project_name)', "_skip_if_exists: $Yaml`n`n"))
            (pwsh -NoProfile -NonInteractive -File $Tool -Brick brique -Source $Src -Names 2>&1) -join "`n" | Should -Match $Expected
        }
        finally { [IO.File]::WriteAllText($file, $saved) }
    }
    It 'échoue en le disant quand la brique est inconnue ou que la source est illisible' {
        $unknown = (pwsh -NoProfile -NonInteractive -File $Tool -Brick autre 2>&1) -join "`n"
        $LASTEXITCODE | Should -Be 1
        $unknown | Should -Match 'aucun fichier de réponses de Copier pour la brique autre'
        $file = Join-Path $Proj 'front' '.copier-answers.brique.yml'
        $saved = Get-Content $file -Raw
        try {
            [IO.File]::WriteAllText($file, ($saved -replace 'v1\.0\.0', 'v9.9.9'))
            $bad = (pwsh -NoProfile -NonInteractive -File $Tool 2>&1) -join "`n"
            $LASTEXITCODE | Should -Be 1
            $bad | Should -Match 'ÉCHEC du rendu'
            [IO.File]::WriteAllText($file, ($saved -replace '(?m)^_src_path: .*$', '_src_path: ext::sh -c id'))
            (pwsh -NoProfile -NonInteractive -File $Tool 2>&1) -join "`n" | Should -Match 'ÉCHEC : source non reconnue'
            # Avec -Source, l'adresse enregistrée ne sert pas.
            (pwsh -NoProfile -NonInteractive -File $Tool -Brick brique -Source $Src -Names 2>&1) -join "`n" | Should -Match '`front/config\.txt`'
        }
        finally { [IO.File]::WriteAllText($file, $saved) }
    }
    It 'nomme le manifeste de module illisible' {
        $file = Join-Path $Proj '.harness' 'modules' 'm' 'module.json'
        $saved = Get-Content $file -Raw
        try {
            [IO.File]::WriteAllText($file, '{ cassé')
            $bad = (pwsh -NoProfile -NonInteractive -File $Tool 2>&1) -join ' '
            $LASTEXITCODE | Should -Be 1
            $bad | Should -Match 'upstream-diff : .*module\.json illisible'
        }
        finally { [IO.File]::WriteAllText($file, $saved) }
    }
}
