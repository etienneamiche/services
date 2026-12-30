BeforeAll {
    Import-Module (Join-Path $PSScriptRoot 'Services.psm1') -Force
}

Describe 'Get-UpgradeHint' {
    It 'demande -Upgrade quand winget n''a pas été lancé' {
        Get-UpgradeHint -WingetExit $null -CommandPath 'C:\x\pnpm.exe' | Should -Be 'relancer avec -Upgrade'
    }

    It 'signale un échec de winget avec son code' {
        Get-UpgradeHint -WingetExit 1603 -CommandPath 'C:\x\node.exe' | Should -BeLike 'winget a échoué (code 1603)*'
    }

    It 'signale une copie qui masque celle de winget, après une installation réussie' {
        Get-UpgradeHint -WingetExit 0 -CommandPath 'C:\x\pnpm.exe' | Should -BeLike '*(C:\x\pnpm.exe) passe avant la sienne*'
    }

    It 'traite « aucune mise à jour applicable » (0x8A15002B) comme une version déjà à jour' {
        Get-UpgradeHint -WingetExit -1978335189 -CommandPath 'C:\x\pnpm.exe' | Should -BeLike '*(C:\x\pnpm.exe) passe avant la sienne*'
    }
}

Describe 'Test-ProjectName' {
    BeforeAll {
        $root = Join-Path $TestDrive 'services'
        New-Item -ItemType Directory -Force (Join-Path $root 'present') | Out-Null
        $config = @{ repos = @(@{ name = 'libs' }, @{ name = 'harness' }) }
    }

    It 'accepte un nom libre' {
        Test-ProjectName -Name 'carnet-2' -Config $config -Root $root | Should -BeNullOrEmpty
    }

    It 'refuse <Name>' -ForEach @(
        @{ Name = 'Carnet' }, @{ Name = '2carnet' }, @{ Name = 'car_net' }, @{ Name = '' }, @{ Name = '../x' }
    ) {
        Test-ProjectName -Name $Name -Config $config -Root $root | Should -BeLike '*minuscules*'
    }

    It 'refuse un dossier réservé de la racine' {
        Test-ProjectName -Name 'drafts' -Config $config -Root $root | Should -BeLike '*réservé*'
    }

    It 'refuse un nom déjà dans repos.yaml' {
        Test-ProjectName -Name 'libs' -Config $config -Root $root | Should -BeLike '*repos.yaml*'
    }

    It 'refuse un dossier qui existe déjà' {
        Test-ProjectName -Name 'present' -Config $config -Root $root | Should -BeLike '*existe déjà*'
    }

    It 'borne le nom à 58 caractères avec une base, comme template-dotnet' {
        Test-ProjectName -Name ('a' * 58) -Config $config -Root $root -Postgres | Should -BeNullOrEmpty
        Test-ProjectName -Name ('a' * 59) -Config $config -Root $root -Postgres | Should -BeLike '*58 caractères au plus (59 ici)*'
        Test-ProjectName -Name ('a' * 59) -Config $config -Root $root | Should -BeNullOrEmpty
    }

    It 'refuse avec auth un tiret final ou doublé, comme template-dotnet' {
        Test-ProjectName -Name 'a-' -Config $config -Root $root -Auth | Should -BeLike '*ni tiret final ni tirets doublés*'
        Test-ProjectName -Name 'a--b' -Config $config -Root $root -Auth | Should -BeLike '*ni tiret final ni tirets doublés*'
        Test-ProjectName -Name 'a-b' -Config $config -Root $root -Auth | Should -BeNullOrEmpty
        Test-ProjectName -Name 'a-' -Config $config -Root $root | Should -BeNullOrEmpty
    }
}

Describe 'Resolve-ProjectArchi' {
    It 'accepte « React seul » et en déduit le module react' {
        $archi = Resolve-ProjectArchi
        $archi.Name | Should -Be 'React seul'
        $archi.Modules | Should -Be @('react')
    }

    It 'accepte « .NET seul » et en déduit le module dotnet' {
        $archi = Resolve-ProjectArchi -Frontend none -Backend dotnet
        $archi.Name | Should -Be '.NET seul'
        $archi.Modules | Should -Be @('dotnet')
    }

    It 'accepte « .NET + BDD », avec le seul module dotnet' {
        $archi = Resolve-ProjectArchi -Frontend none -Backend dotnet -Postgres $true
        $archi.Name | Should -Be '.NET + BDD'
        $archi.Postgres | Should -BeTrue
        $archi.Modules | Should -Be @('dotnet')
    }

    It 'accepte <Label>, avec les modules react et dotnet' -ForEach @(
        @{ Label = '.NET + React'; Postgres = $false }
        @{ Label = '.NET + React + BDD'; Postgres = $true }
    ) {
        $archi = Resolve-ProjectArchi -Backend dotnet -Postgres $Postgres
        $archi.Name | Should -Be $Label
        $archi.Frontend | Should -Be 'react'
        $archi.Postgres | Should -Be $Postgres
        $archi.Modules | Should -Be @('react', 'dotnet')
    }

    It 'refuse <Label>, qui n''existe pas encore, en citant les archis existantes' -ForEach @(
        @{ Label = 'React + BDD'; Splat = @{ Postgres = $true } }
        @{ Label = 'Python seul'; Splat = @{ Frontend = 'none'; Backend = 'python' } }
    ) {
        { Resolve-ProjectArchi @Splat } | Should -Throw '*« React seul », « .NET seul », « .NET + BDD », « .NET + React », « .NET + React + BDD »*voir la roadmap*'
    }

    It 'accepte <Auth> pour chaque archi qui a un back, sans changer ses modules' -ForEach @(
        @{ Auth = 'forward-auth' }
        @{ Auth = 'oidc' }
    ) {
        foreach ($front in 'none', 'react') {
            foreach ($db in $false, $true) {
                $plain = Resolve-ProjectArchi -Frontend $front -Backend dotnet -Postgres $db
                $archi = Resolve-ProjectArchi -Frontend $front -Backend dotnet -Postgres $db -Auth $Auth
                $archi.Name | Should -Be "$($plain.Name) + auth ($Auth)"
                $archi.Auth | Should -Be $Auth
                $archi.Google | Should -BeFalse
                $archi.Modules | Should -Be $plain.Modules
                $plain.Auth | Should -Be 'none'
            }
        }
    }

    It 'rend les valeurs de la liste, quelle que soit la casse reçue' {
        (Resolve-ProjectArchi -Backend DOTNET).Backend | Should -BeExactly 'dotnet'
    }

    It 'accepte google avec un front et oidc' {
        $archi = Resolve-ProjectArchi -Backend dotnet -Auth oidc -Google $true
        $archi.Name | Should -Be '.NET + React + auth (oidc, google)'
        $archi.Google | Should -BeTrue
    }

    It 'refuse <Label>' -ForEach @(
        @{ Label = 'auth sans back'; Splat = @{ Auth = 'oidc' }; Expected = "*Pas d'auth sans back*" }
        @{ Label = 'une auth inconnue, en nommant repos.yaml'; Splat = @{ Backend = 'dotnet'; Auth = 'basic' }; Expected = '*Auth inconnue « basic »*repos.yaml*' }
        @{ Label = 'une auth en majuscules, que les templates refusent'; Splat = @{ Backend = 'dotnet'; Auth = 'OIDC' }; Expected = '*Auth inconnue « OIDC »*' }
        @{ Label = 'google sans auth'; Splat = @{ Backend = 'dotnet'; Google = $true }; Expected = '*google va avec un front et auth: oidc*' }
        @{ Label = 'google avec forward-auth'; Splat = @{ Backend = 'dotnet'; Auth = 'forward-auth'; Google = $true }; Expected = '*google va avec un front et auth: oidc*' }
        @{ Label = 'google sans front'; Splat = @{ Frontend = 'none'; Backend = 'dotnet'; Auth = 'oidc'; Google = $true }; Expected = '*google va avec un front et auth: oidc*' }
    ) {
        { Resolve-ProjectArchi @Splat } | Should -Throw $Expected
    }

    It 'refuse un projet sans front ni back' {
        { Resolve-ProjectArchi -Frontend none } | Should -Throw '*au moins un front ou un back*'
    }
}

Describe 'Format-RepoEntry' {
    It 'produit une entrée que repos.yaml relit avec son archi et son thème' {
        Import-Module powershell-yaml
        $entry = Format-RepoEntry -Name 'carnet' -Theme 'tech' -Archi (Resolve-ProjectArchi)
        $repo = ("repos:`n$entry`n" | ConvertFrom-Yaml).repos[0]
        $repo.name | Should -Be 'carnet'
        $repo.kind | Should -Be 'app'
        $repo.visibility | Should -Be 'private'
        $repo.status | Should -Be 'active'
        $repo.theme | Should -Be 'tech'
        $repo.archi.frontend | Should -Be 'react'
        $repo.archi.backend | Should -Be 'none'
        $repo.archi.postgres | Should -BeFalse
        $repo.archi.auth | Should -Be 'none'
        $repo.ContainsKey('ports') | Should -BeFalse
    }

    It 'ajoute les ports de l''app, relus par repos.yaml' {
        Import-Module powershell-yaml
        $archi = Resolve-ProjectArchi
        $entry = Format-RepoEntry -Name 'carnet' -Theme 'app' -Archi $archi -Ports (Get-ProjectPorts -Block 5230 -Archi $archi)
        $repo = ("repos:`n$entry`n" | ConvertFrom-Yaml).repos[0]
        $repo.ports.front | Should -Be 5230
        $repo.ports.Count | Should -Be 1
    }

    It 'n''écrit pas de thème pour une app sans front, et donne le port du back' {
        Import-Module powershell-yaml
        $archi = Resolve-ProjectArchi -Frontend none -Backend dotnet
        $entry = Format-RepoEntry -Name 'factures' -Theme 'app' -Archi $archi -Ports (Get-ProjectPorts -Block 5240 -Archi $archi)
        $repo = ("repos:`n$entry`n" | ConvertFrom-Yaml).repos[0]
        $repo.ContainsKey('theme') | Should -BeFalse
        $repo.archi.frontend | Should -Be 'none'
        $repo.archi.backend | Should -Be 'dotnet'
        $repo.ports.back | Should -Be 5241
        $repo.ports.Count | Should -Be 1
    }

    It 'écrit postgres et le port de la base pour « .NET + BDD »' {
        Import-Module powershell-yaml
        $archi = Resolve-ProjectArchi -Frontend none -Backend dotnet -Postgres $true
        $entry = Format-RepoEntry -Name 'stock' -Theme 'app' -Archi $archi -Ports (Get-ProjectPorts -Block 5250 -Archi $archi)
        $repo = ("repos:`n$entry`n" | ConvertFrom-Yaml).repos[0]
        $repo.archi.postgres | Should -BeTrue
        $repo.ports.back | Should -Be 5251
        $repo.ports.db | Should -Be 5252
        $repo.ports.Count | Should -Be 2
    }
}

Describe 'Format-RepoEntry avec auth' {
    It 'écrit auth, et google seulement quand il est choisi' {
        Import-Module powershell-yaml
        $google = Format-RepoEntry -Name 'factures' -Theme 'app' -Archi (Resolve-ProjectArchi -Backend dotnet -Auth oidc -Google $true)
        $repo = ("repos:`n$google`n" | ConvertFrom-Yaml).repos[0]
        $repo.archi.auth | Should -Be 'oidc'
        $repo.archi.google | Should -BeTrue
        Format-RepoEntry -Name 'factures' -Theme 'app' -Archi (Resolve-ProjectArchi -Backend dotnet -Auth oidc) | Should -Not -BeLike '*google*'
    }
}

Describe 'Get-BrickData' {
    BeforeAll {
        function Get-Data($Splat) {
            $archi = Resolve-ProjectArchi @Splat
            Get-BrickData -Name 'atelier' -Theme 'tech' -Archi $archi -Ports (Get-ProjectPorts -Block 5260 -Archi $archi)
        }
    }

    It 'ne donne au front seul que son nom, son thème et son port' {
        $data = Get-Data @{}
        @($data.Keys) | Should -Be @('react')
        $data.react | Should -Be @('project_name=atelier', 'theme=tech', 'port=5260')
    }

    It 'ne donne au back seul que son nom et son port, plus sa base avec -Postgres' {
        (Get-Data @{ Frontend = 'none'; Backend = 'dotnet' }).dotnet | Should -Be @('project_name=atelier', 'port=5261')
        $data = Get-Data @{ Frontend = 'none'; Backend = 'dotnet'; Postgres = $true }
        @($data.Keys) | Should -Be @('dotnet')
        $data.dotnet | Should -Be @('project_name=atelier', 'port=5261', 'postgres=true', 'db_port=5262')
    }

    It 'relie le front et le back de « .NET + React + BDD » par leurs réponses croisées' {
        $data = Get-Data @{ Backend = 'dotnet'; Postgres = $true }
        $data.react | Should -Be @('project_name=atelier', 'theme=tech', 'port=5260', 'has_backend=true', 'api=openapi', 'back_port=5261')
        $data.dotnet | Should -Be @('project_name=atelier', 'port=5261', 'has_frontend=true', 'postgres=true', 'db_port=5262')
    }

    It 'passe la même auth aux deux briques, et google au front seul' {
        $data = Get-Data @{ Backend = 'dotnet'; Auth = 'oidc'; Google = $true }
        $data.react | Select-Object -Last 2 | Should -Be @('auth=oidc', 'google=true')
        $data.dotnet | Should -Be @('project_name=atelier', 'port=5261', 'has_frontend=true', 'auth=oidc')
        $data = Get-Data @{ Backend = 'dotnet'; Auth = 'forward-auth' }
        $data.react[-1] | Should -Be 'auth=forward-auth'
        $data.dotnet[-1] | Should -Be 'auth=forward-auth'
    }

    It 'relie aussi le front et le back de « .NET + React », sans base' {
        $data = Get-Data @{ Backend = 'dotnet' }
        $data.react | Should -Be @('project_name=atelier', 'theme=tech', 'port=5260', 'has_backend=true', 'api=openapi', 'back_port=5261')
        $data.dotnet | Should -Be @('project_name=atelier', 'port=5261', 'has_frontend=true')
    }
}

Describe 'Mise à jour d''un projet' {
    BeforeAll {
        # Un projet de test : fichiers de réponses de chaque brique (et compose.yaml pour la base), comme new-project.ps1 les laisse.
        function New-Project([string] $Root, [string] $Name, [int] $Block, [switch] $Front, [switch] $Back, [switch] $Db) {
            $dir = Join-Path $Root $Name
            New-Item -ItemType Directory -Force $dir | Out-Null
            Set-Content (Join-Path $dir '.copier-answers.harness.yml') "# Généré par Copier`n_commit: v0.6.0`n_src_path: gh:o/harness`nkind: app`nmodules:`n- react`nproject_name: $Name"
            if ($Front) {
                New-Item -ItemType Directory -Force (Join-Path $dir 'frontend') | Out-Null
                Set-Content (Join-Path $dir 'frontend' '.copier-answers.react.yml') "_commit: v0.2.0`n_src_path: gh:o/template-react`nport: $Block`nproject_name: $Name`ntheme: 'tech'"
            }
            if ($Back) {
                New-Item -ItemType Directory -Force (Join-Path $dir 'backend') | Out-Null
                Set-Content (Join-Path $dir 'backend' '.copier-answers.dotnet.yml') "_commit: v0.3.0`n_src_path: gh:o/template-dotnet`nport: $($Block + 1)`nproject_name: $Name"
            }
            if ($Db) {
                Set-Content (Join-Path $dir 'backend' 'compose.yaml') "services:`n  db:`n    ports:`n      - `"127.0.0.1:$($Block + 2):5432`"`n"
            }
            $dir
        }
        $root = Join-Path $TestDrive 'maj'
        $front = New-Project $root 'vitrine' 5210 -Front
        $full = New-Project $root 'atelier' 5230 -Front -Back -Db
        New-Project $root 'essai' 5240 -Back -Db | Out-Null
        New-Project $root 'manque' 5250 -Front | Out-Null
        New-Item -ItemType Directory -Force (Join-Path $root 'vide') | Out-Null
        function Get-Entry([string] $Name, [hashtable] $Archi, [hashtable] $Ports, [string] $Theme = 'app') {
            @{ name = $Name; kind = 'app'; status = 'active'; fullPath = (Join-Path $root $Name); theme = $Theme; archi = $Archi; ports = $Ports }
        }
        $config = @{ repos = @(
                (Get-Entry 'vitrine' @{ frontend = 'react'; backend = 'none'; postgres = $false; auth = 'none' } @{ front = 5210 })
                (Get-Entry 'atelier' @{ frontend = 'react'; backend = 'dotnet'; postgres = $true; auth = 'none' } @{ front = 5230; back = 5231; db = 5232 })
                (Get-Entry 'manque' @{ frontend = 'react'; backend = 'dotnet'; postgres = $false; auth = 'none' } @{ front = 5250; back = 5251 })
                @{ name = 'libs'; kind = 'libs'; status = 'active'; fullPath = (Join-Path $root 'libs') }
            )
        }
    }

    Context 'Read-CopierAnswers et Get-ProjectBricks' {
        It 'lit les réponses de premier niveau, sans guillemets, et ignore les listes et les commentaires' {
            $answers = Read-CopierAnswers -Path (Join-Path $front 'frontend' '.copier-answers.react.yml')
            $answers._commit | Should -Be 'v0.2.0'
            $answers.theme | Should -Be 'tech'
            $harness = Read-CopierAnswers -Path (Join-Path $front '.copier-answers.harness.yml')
            $harness.Contains('modules') | Should -BeFalse
            $harness.kind | Should -Be 'app'
        }

        It 'trouve les briques présentes, dans l''ordre des mises à jour' {
            @((Get-ProjectBricks -Path $full).Keys) | Should -Be @('harness', 'react', 'dotnet')
            @((Get-ProjectBricks -Path $front).Keys) | Should -Be @('harness', 'react')
        }
    }

    Context 'Resolve-ProjectState' {
        It 'prend archi, thème et ports dans repos.yaml pour une app connue' {
            $state = Resolve-ProjectState -Name 'atelier' -Config $config -Root $root
            $state.Source | Should -Be 'repos.yaml'
            $state.Archi.Name | Should -Be '.NET + React + BDD'
            $state.Theme | Should -Be 'app'
            @($state.Ports.Values) | Should -Be @(5230, 5231, 5232)
        }

        It 'lit les briques d''une autre copie du projet avec -Path (le worktree d''une propagation)' {
            $copy = Join-Path $TestDrive 'copie-atelier'
            Copy-Item (Join-Path $root 'atelier') $copy -Recurse
            $file = Get-ChildItem $copy -Recurse -Force -Filter '.copier-answers.react.yml' | Select-Object -First 1
            (Get-Content $file.FullName -Raw) -replace '(?m)^_commit: .*$', '_commit: v9.9.9' | Set-Content $file.FullName
            $state = Resolve-ProjectState -Name 'atelier' -Config $config -Root $root -Path $copy
            $state.Path | Should -Be $copy
            $state.Bricks.react._commit | Should -Be 'v9.9.9'
        }
        It 'lit un projet -Local sur le disque : briques, base, thème et ports déclarés' {
            $state = Resolve-ProjectState -Name 'essai' -Config $config -Root $root
            $state.Source | Should -Be 'disque'
            $state.Archi.Name | Should -Be '.NET + BDD'
            @($state.Ports.Keys) | Should -Be @('back', 'db')
            @($state.Ports.Values) | Should -Be @(5241, 5242)
        }

        It 'garde le nom enregistré par le harness, même dans un dossier renommé' {
            $copy = Join-Path $root 'copie'
            Copy-Item -Recurse $front $copy
            (Resolve-ProjectState -Name 'copie' -Config $config -Root $root).Name | Should -Be 'vitrine'
        }

        It 'refuse une app dont repos.yaml annonce une brique absente du disque' {
            { Resolve-ProjectState -Name 'manque' -Config $config -Root $root } | Should -Throw '*ne décrivent pas les mêmes briques : back (backend: dotnet)*'
        }

        It 'refuse une entrée de repos.yaml <Label>' -ForEach @(
            @{ Label = 'qui ignore la base et le back du disque'; Archi = @{ frontend = 'react'; backend = 'none'; postgres = $false; auth = 'none' }; Ports = @{ front = 5230 }; Expected = '*mêmes briques : back (backend: none), base (postgres: false)*' }
            @{ Label = 'qui ignore la base du disque'; Archi = @{ frontend = 'react'; backend = 'dotnet'; postgres = $false; auth = 'none' }; Ports = @{ front = 5230; back = 5231 }; Expected = '*mêmes briques : base (postgres: false)*' }
            @{ Label = 'sans port pour une brique'; Archi = @{ frontend = 'react'; backend = 'dotnet'; postgres = $true; auth = 'none' }; Ports = @{ front = 5230; back = 5231 }; Expected = '*pas de port pour : db (repos.yaml)*' }
            @{ Label = 'aux ports mal formés'; Archi = @{ frontend = 'react'; backend = 'dotnet'; postgres = $true; auth = 'none' }; Ports = 5230; Expected = '*ports doit être une table*' }
            @{ Label = 'à l''auth différente de celle des briques'; Archi = @{ frontend = 'react'; backend = 'dotnet'; postgres = $true; auth = 'oidc' }; Ports = @{ front = 5230; back = 5231; db = 5232 }; Expected = '*pas la même auth : react (auth: none), dotnet (auth: none)*' }
            @{ Label = 'à l''archi refusée'; Archi = @{ frontend = 'react'; backend = 'python'; postgres = $false; auth = 'none' }; Ports = @{ front = 5230; back = 5231 }; Expected = '*Archi non disponible*' }
        ) {
            $bad = @{ repos = @(@{ name = 'atelier'; kind = 'app'; status = 'active'; fullPath = $full; theme = 'app'; archi = $Archi; ports = $Ports }) }
            { Resolve-ProjectState -Name 'atelier' -Config $bad -Root $root } | Should -Throw $Expected
        }

        It 'refuse une entrée de repos.yaml sans bloc archi' {
            $bad = @{ repos = @(@{ name = 'atelier'; kind = 'app'; status = 'active'; fullPath = $full }) }
            { Resolve-ProjectState -Name 'atelier' -Config $bad -Root $root } | Should -Throw '*pas de bloc archi*'
        }

        It 'refuse <Label>' -ForEach @(
            @{ Label = 'un nom invalide'; Name = 'Vitrine'; Expected = '*pas un nom de projet*' }
            @{ Label = 'un dépôt qui n''est pas une app'; Name = 'libs'; Expected = '*seules les apps actives*' }
            @{ Label = 'un dossier absent'; Name = 'inconnu'; Expected = '*absent*' }
            @{ Label = 'un dossier sans harness'; Name = 'vide'; Expected = '*pas de .copier-answers.harness.yml*' }
        ) {
            { Resolve-ProjectState -Name $Name -Config $config -Root $root } | Should -Throw $Expected
        }
    }

    Context 'Projet avec auth' {
        BeforeAll {
            function Add-Answer([string] $Dir, [string] $Brick, [string[]] $Lines) {
                $file = if ($Brick -eq 'react') { Join-Path $Dir 'frontend' '.copier-answers.react.yml' } else { Join-Path $Dir 'backend' '.copier-answers.dotnet.yml' }
                Add-Content $file ($Lines -join "`n")
            }
            function Get-AuthConfig([string] $Name, [hashtable] $Auth) {
                $archi = @{ frontend = 'react'; backend = 'dotnet'; postgres = $false } + $Auth
                @{ repos = @(@{ name = $Name; kind = 'app'; status = 'active'; fullPath = (Join-Path $root $Name); theme = 'app'; archi = $archi; ports = @{ front = 5280; back = 5281 } }) }
            }
            $secured = New-Project $root 'securise' 5280 -Front -Back
            Add-Answer $secured 'react' 'has_backend: true', 'api: openapi', 'back_port: 5281', 'auth: oidc', 'google: true'
            Add-Answer $secured 'dotnet' 'has_frontend: true', 'auth: oidc'
            $mixed = New-Project $root 'melange' 5290 -Front -Back
            Add-Answer $mixed 'react' 'auth: oidc', 'google: true'
            Add-Answer $mixed 'dotnet' 'auth: forward-auth'
            Add-Answer (New-Project $root 'api-auth' 5300 -Back) 'dotnet' 'auth: oidc'
        }

        It 'reprend auth et google, depuis <Source>, et les repasse à chaque brique' -ForEach @(
            @{ Source = 'repos.yaml'; Known = $true }
            @{ Source = 'disque'; Known = $false }
        ) {
            $known = if ($Known) { Get-AuthConfig 'securise' @{ auth = 'oidc'; google = $true } } else { @{ repos = @() } }
            $state = Resolve-ProjectState -Name 'securise' -Config $known -Root $root
            $state.Source | Should -Be $Source
            $state.Archi.Name | Should -Be '.NET + React + auth (oidc, google)'
            $plan = @(Get-UpdatePlan -State $state)
            $plan[1].Data | Select-Object -Last 2 | Should -Be @('auth=oidc', 'google=true')
            $plan[2].Data[-1] | Should -Be 'auth=oidc'
            Get-UpdateRefusal -Plan $plan | Should -BeNullOrEmpty
        }

        It 'refuse une entrée de repos.yaml <Label>' -ForEach @(
            @{ Label = 'sans l''auth des briques'; Auth = @{ auth = 'none' }; Expected = '*pas la même auth : react (auth: oidc), dotnet (auth: oidc), react (google: true)*' }
            @{ Label = 'sans google'; Auth = @{ auth = 'oidc' }; Expected = '*pas la même auth : react (google: true)*' }
        ) {
            { Resolve-ProjectState -Name 'securise' -Config (Get-AuthConfig 'securise' $Auth) -Root $root } | Should -Throw $Expected
        }

        It 'refuse un projet -Local dont le front et le back n''ont pas la même auth' {
            { Resolve-ProjectState -Name 'melange' -Config @{ repos = @() } -Root $root } | Should -Throw '*pas la même auth (oidc, forward-auth)*changer une des briques*'
        }

        It 'donne au front ajouté l''auth du back, et google sur demande' {
            $state = Resolve-ProjectState -Name 'api-auth' -Config @{ repos = @() } -Root $root
            (Resolve-AddTarget -State $state -Add react).Archi.Name | Should -Be '.NET + React + auth (oidc)'
            $target = Resolve-AddTarget -State $state -Add react -Google
            $target.Archi.Name | Should -Be '.NET + React + auth (oidc, google)'
            $plan = @(Get-AddPlan -State $state -Target $target -Add react)
            $plan[1].Data | Select-Object -Last 2 | Should -Be @('auth=oidc', 'google=true')
            $plan[2].Data[-1] | Should -Be 'auth=oidc'
        }

        It 'refuse google pour un back sans oidc, et avec -Add dotnet' {
            $api = Resolve-ProjectState -Name 'essai' -Config $config -Root $root
            { Resolve-AddTarget -State $api -Add react -Google } | Should -Throw '*google va avec un front et auth: oidc*'
            $front = Resolve-ProjectState -Name 'vitrine' -Config $config -Root $root
            { Resolve-AddTarget -State $front -Add dotnet -Google } | Should -Throw '*-Google va avec -Add react*'
        }
    }

    Context 'Get-UpdatePlan' {
        It 'met à jour le harness d''abord, puis chaque brique, avec toutes ses réponses de liaison' {
            $plan = @(Get-UpdatePlan -State (Resolve-ProjectState -Name 'atelier' -Config $config -Root $root))
            $plan.Brick | Should -Be @('harness', 'react', 'dotnet')
            $plan[0].Dir | Should -Be ''
            $plan[0].Answers | Should -Be '.copier-answers.harness.yml'
            $plan[0].From | Should -Be 'v0.6.0'
            $plan[0].Data | Should -Be @('modules=["react","dotnet"]')
            $plan[1].Dir | Should -Be 'frontend'
            $plan[1].Answers | Should -Be '.copier-answers.react.yml'
            $plan[1].Data | Should -Be @('project_name=atelier', 'theme=app', 'port=5230', 'has_backend=true', 'api=openapi', 'back_port=5231')
            $plan[2].Dir | Should -Be 'backend'
            $plan[2].Data | Should -Be @('project_name=atelier', 'port=5231', 'has_frontend=true', 'postgres=true', 'db_port=5232')
        }

        It 'cite les réponses de liaison absentes des fichiers de réponses, que Copier ne mettra pas dans sa base de fusion' {
            $plan = @(Get-UpdatePlan -State (Resolve-ProjectState -Name 'atelier' -Config $config -Root $root))
            $plan[0].Unrecorded | Should -BeNullOrEmpty
            $plan[1].Unrecorded | Should -Be @('has_backend', 'api', 'back_port')
            $plan[2].Unrecorded | Should -Be @('has_frontend', 'postgres', 'db_port')
        }

        It 'refuse une app aux réponses de liaison non enregistrées, en les citant, et laisse passer « React seul »' {
            $plan = @(Get-UpdatePlan -State (Resolve-ProjectState -Name 'atelier' -Config $config -Root $root))
            Get-UpdateRefusal -Plan $plan | Should -BeLike '*react (has_backend, api, back_port), dotnet (has_frontend, postgres, db_port)*avant template-react ou template-dotnet v0.4.0*'
            Get-UpdateRefusal -Plan @(Get-UpdatePlan -State (Resolve-ProjectState -Name 'vitrine' -Config $config -Root $root)) | Should -BeNullOrEmpty
        }

        It 'laisse passer « .NET seul » et refuse « .NET + BDD »' {
            New-Project $root 'api-seule' 5270 -Back | Out-Null
            Get-UpdateRefusal -Plan @(Get-UpdatePlan -State (Resolve-ProjectState -Name 'api-seule' -Config $config -Root $root)) | Should -BeNullOrEmpty
            Get-UpdateRefusal -Plan @(Get-UpdatePlan -State (Resolve-ProjectState -Name 'essai' -Config $config -Root $root)) | Should -BeLike '*: dotnet (postgres, db_port).*'
        }

        It 'ne refuse plus une brique dont les réponses de liaison sont enregistrées' {
            $state = Resolve-ProjectState -Name 'atelier' -Config $config -Root $root
            foreach ($k in 'has_backend', 'api', 'back_port') { $state.Bricks.react[$k] = 'x' }
            foreach ($k in 'has_frontend', 'postgres', 'db_port') { $state.Bricks.dotnet[$k] = 'x' }
            Get-UpdateRefusal -Plan @(Get-UpdatePlan -State $state) | Should -BeNullOrEmpty
        }

        It 'ne met à jour que le harness et le front d''une app « React seul »' {
            $plan = @(Get-UpdatePlan -State (Resolve-ProjectState -Name 'vitrine' -Config $config -Root $root))
            $plan.Brick | Should -Be @('harness', 'react')
            $plan[0].Data | Should -Be @('modules=["react"]')
            $plan[1].Data | Should -Be @('project_name=vitrine', 'theme=app', 'port=5210')
            $plan.Unrecorded | Should -BeNullOrEmpty
        }
    }

    Context 'Resolve-AddTarget' {
        It 'ajoute le back et sa base à « React seul », dans le bloc de ports du projet' {
            $target = Resolve-AddTarget -State (Resolve-ProjectState -Name 'vitrine' -Config $config -Root $root) -Add dotnet -Postgres
            $target.Archi.Name | Should -Be '.NET + React + BDD'
            @($target.Ports.Keys) | Should -Be @('front', 'back', 'db')
            @($target.Ports.Values) | Should -Be @(5210, 5211, 5212)
        }

        It 'ajoute le front à « .NET + BDD », en gardant la base' {
            $target = Resolve-AddTarget -State (Resolve-ProjectState -Name 'essai' -Config $config -Root $root) -Add react
            $target.Archi.Name | Should -Be '.NET + React + BDD'
            @($target.Ports.Values) | Should -Be @(5240, 5241, 5242)
        }

        It 'ajoute un back sans base à « React seul »' {
            (Resolve-AddTarget -State (Resolve-ProjectState -Name 'vitrine' -Config $config -Root $root) -Add dotnet).Archi.Name | Should -Be '.NET + React'
        }

        It 'refuse <Label>' -ForEach @(
            @{ Label = 'un front déjà là'; Name = 'vitrine'; Add = 'react'; Postgres = $false; Expected = '*a déjà un front*' }
            @{ Label = 'un back déjà là'; Name = 'essai'; Add = 'dotnet'; Postgres = $false; Expected = '*a déjà un back*' }
            @{ Label = 'la seule base, ajoutée à un back existant'; Name = 'api-seule'; Add = 'dotnet'; Postgres = $true; Expected = '*ajouter sa seule base n''est pas possible*Program.cs*' }
            @{ Label = '-Postgres avec le front'; Name = 'essai'; Add = 'react'; Postgres = $true; Expected = '*-Postgres va avec -Add dotnet*' }
        ) {
            if (-not (Test-Path (Join-Path $root 'api-seule'))) { New-Project $root 'api-seule' 5270 -Back | Out-Null }
            $state = Resolve-ProjectState -Name $Name -Config $config -Root $root
            { Resolve-AddTarget -State $state -Add $Add -Postgres:$Postgres } | Should -Throw $Expected
        }

        It 'refuse une base pour un nom de plus de 58 caractères' {
            $state = Resolve-ProjectState -Name 'vitrine' -Config $config -Root $root
            $state.Name = 'a' * 59
            { Resolve-AddTarget -State $state -Add dotnet -Postgres } | Should -Throw '*58 caractères au plus (59 ici)*'
        }
    }

    Context 'Get-AddPlan' {
        It 'met à jour le harness et le front avec leurs nouvelles réponses, puis copie le back' {
            $state = Resolve-ProjectState -Name 'vitrine' -Config $config -Root $root
            $target = Resolve-AddTarget -State $state -Add dotnet -Postgres
            $plan = @(Get-AddPlan -State $state -Target $target -Add dotnet)
            $plan.Brick | Should -Be @('harness', 'react', 'dotnet')
            $plan.Action | Should -Be @('update', 'update', 'copy')
            $plan[0].Data | Should -Be @('modules=["react","dotnet"]')
            $plan[1].Data | Should -Be @('project_name=vitrine', 'theme=app', 'port=5210', 'has_backend=true', 'api=openapi', 'back_port=5211')
            $plan[2].Dir | Should -Be 'backend'
            $plan[2].Data | Should -Be @('project_name=vitrine', 'port=5211', 'has_frontend=true', 'postgres=true', 'db_port=5212')
        }

        It 'copie le front avec le thème choisi et met à jour le back présent' {
            $state = Resolve-ProjectState -Name 'essai' -Config $config -Root $root
            $target = Resolve-AddTarget -State $state -Add react
            $plan = @(Get-AddPlan -State $state -Target $target -Add react -Theme 'tech')
            $plan.Action | Should -Be @('update', 'copy', 'update')
            $plan[1].Data | Should -Be @('project_name=essai', 'theme=tech', 'port=5240', 'has_backend=true', 'api=openapi', 'back_port=5241')
            $plan[2].Data | Should -Be @('project_name=essai', 'port=5241', 'has_frontend=true', 'postgres=true', 'db_port=5242')
        }
    }

    Context 'Get-ProjectChanges' {
        It 'liste les fichiers changés, un par fichier, et les conflits' {
            $repo = Join-Path $TestDrive 'changes'
            git init --quiet $repo
            Set-Content (Join-Path $repo 'a.txt') 'a'
            git -C $repo add a.txt
            git -C $repo -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit --quiet -m a
            Set-Content (Join-Path $repo 'a.txt') 'b'
            New-Item -ItemType Directory (Join-Path $repo 'nouveau dossier') | Out-Null
            Set-Content (Join-Path $repo 'nouveau dossier' 'b.txt') 'b'
            $changes = Get-ProjectChanges -Path $repo
            $changes.Changed | Should -Be @('a.txt', 'nouveau dossier/b.txt')
            $changes.Conflicts | Should -BeNullOrEmpty
        }
    }

    Context 'Resolve-ManifestConflict et Assert-NoConflict' {
        BeforeAll {
            function New-ConflictRepo([string] $Name, [string[]] $Files) {
                # Conflit réel inscrit dans l'index (étapes 1 à 3), comme après un copier update --conflict inline.
                $repo = Join-Path $TestDrive $Name
                $commit = @('-c', 'user.name=t', '-c', 'user.email=t@example.invalid', '-c', 'commit.gpgsign=false', 'commit', '--quiet', '--all', '-m')
                git init --quiet --initial-branch main $repo | Out-Null
                New-Item -ItemType Directory -Force (Join-Path $repo '.harness' 'tools') | Out-Null
                # Faux write-manifest.ps1 : écrit un contenu reconnaissable à la place du vrai ; avec -Print, rend un
                # manifeste dont une clé (outil/couvert.txt) est hors des dossiers connus du harness.
                Set-Content (Join-Path $repo '.harness' 'tools' 'write-manifest.ps1') @'
param([switch] $Print)
if ($Print) { return [ordered]@{ 'CLAUDE.md' = 'x'; 'outil/couvert.txt' = 'y' } }
Set-Content -NoNewline -Path (Join-Path $PSScriptRoot '..' 'manifest.json') -Value 'regenere'
'@
                foreach ($file in $Files) { Set-Content (Join-Path $repo $file) 'base' }
                git -C $repo add --all | Out-Null
                git -C $repo @commit base | Out-Null
                git -C $repo switch --quiet --create autre | Out-Null
                foreach ($file in $Files) { Set-Content (Join-Path $repo $file) 'autre' }
                git -C $repo @commit autre | Out-Null
                git -C $repo switch --quiet main | Out-Null
                foreach ($file in $Files) { Set-Content (Join-Path $repo $file) 'projet' }
                git -C $repo @commit projet | Out-Null
                git -C $repo merge --quiet autre 2>&1 | Out-Null
                $repo
            }
        }

        It 'régénère le manifeste en conflit, sans l''indexer, et lève le conflit' {
            $repo = New-ConflictRepo 'manifeste' '.harness/manifest.json'
            (Get-ProjectChanges -Path $repo).Conflicts | Should -Be @('.harness/manifest.json')
            Resolve-ManifestConflict -Path $repo | Should -BeTrue
            Get-Content -Raw (Join-Path $repo '.harness' 'manifest.json') | Should -Be 'regenere'
            (Get-ProjectChanges -Path $repo).Conflicts | Should -BeNullOrEmpty
            git -C $repo diff --cached --name-only | Should -BeNullOrEmpty
            git -C $repo diff --name-only | Should -Be '.harness/manifest.json'
            { Assert-NoConflict -Path $repo } | Should -Not -Throw
        }

        It 'ne touche pas un autre conflit, que Assert-NoConflict nomme' {
            $repo = New-ConflictRepo 'autre-conflit' 'a.txt'
            Resolve-ManifestConflict -Path $repo | Should -BeFalse
            Test-Path (Join-Path $repo '.harness' 'manifest.json') | Should -BeFalse
            { Assert-NoConflict -Path $repo } | Should -Throw '*conflits à résoudre avant ce copier update (1) : a.txt*'
        }

        It 'régénère le manifeste malgré un conflit hors du manifeste' {
            New-Item -ItemType Directory -Force (Join-Path $TestDrive 'hors-manifeste' 'scripts') | Out-Null
            $repo = New-ConflictRepo 'hors-manifeste' @('.harness/manifest.json', 'scripts/launch.ps1')
            Resolve-ManifestConflict -Path $repo | Should -BeTrue
            (Get-ProjectChanges -Path $repo).Conflicts | Should -Be @('scripts/launch.ps1')
            Get-Content -Raw (Join-Path $repo '.harness' 'manifest.json') | Should -Be 'regenere'
        }

        It 'n''exécute pas l''outil d''écriture du manifeste quand il est lui-même en conflit' {
            $repo = New-ConflictRepo 'outil-en-conflit' @('.harness/manifest.json', '.harness/tools/write-manifest.ps1')
            Resolve-ManifestConflict -Path $repo | Should -BeFalse
            { Assert-NoConflict -Path $repo } | Should -Throw '*conflits à résoudre avant ce copier update (2)*'
        }

        It 'laisse le manifeste en conflit quand une clé du manifeste rendu est aussi en conflit' {
            New-Item -ItemType Directory -Force (Join-Path $TestDrive 'cle-couverte' 'outil') | Out-Null
            $repo = New-ConflictRepo 'cle-couverte' @('.harness/manifest.json', 'outil/couvert.txt')
            Resolve-ManifestConflict -Path $repo | Should -BeFalse
            Get-Content -Raw (Join-Path $repo '.harness' 'manifest.json') | Should -BeLike '<<<<<<<*'
        }

        It 'laisse le manifeste en conflit quand un fichier qu''il couvre l''est aussi, pour ne pas signer ses marqueurs' {
            $repo = New-ConflictRepo 'deux-conflits' @('.harness/manifest.json', 'CLAUDE.md')
            Resolve-ManifestConflict -Path $repo | Should -BeFalse
            (Get-ProjectChanges -Path $repo).Conflicts | Should -Be @('.harness/manifest.json', 'CLAUDE.md')
            Get-Content -Raw (Join-Path $repo '.harness' 'manifest.json') | Should -BeLike '<<<<<<<*'
        }
    }

    Context 'Get-HarnessDrift' {
        It 'nomme les fichiers du harness modifiés ou absents, pas les fichiers ajoutés, et rend $null sans manifeste' {
            $repo = Join-Path $TestDrive 'derive'
            New-Item -ItemType Directory -Force (Join-Path $repo '.harness' 'tools'), (Join-Path $repo '.claude' 'skills' 'a') | Out-Null
            # Outil d'écriture du manifeste réduit à l'essentiel : mêmes paramètres et même forme de résultat.
            Set-Content (Join-Path $repo '.harness' 'tools' 'write-manifest.ps1') @'
param([switch] $Print)
$root = (Resolve-Path (Join-Path $PSScriptRoot '..' '..')).Path
$manifest = [ordered]@{}
foreach ($file in 'CLAUDE.md', '.claude/settings.json', '.claude/skills/a/SKILL.md') {
    if (Test-Path (Join-Path $root $file)) { $manifest[$file] = (Get-FileHash (Join-Path $root $file)).Hash }
}
if ($Print) { return $manifest }
$manifest | ConvertTo-Json | Set-Content (Join-Path $root '.harness' 'manifest.json')
'@
            Set-Content (Join-Path $repo 'CLAUDE.md') 'claude'
            Set-Content (Join-Path $repo '.claude' 'settings.json') '{}'
            Get-HarnessDrift -Path $repo | Should -BeNullOrEmpty
            & (Join-Path $repo '.harness' 'tools' 'write-manifest.ps1')
            Get-HarnessDrift -Path $repo | Should -BeNullOrEmpty
            Set-Content (Join-Path $repo '.claude' 'skills' 'a' 'SKILL.md') 'ajouté'
            Get-HarnessDrift -Path $repo | Should -BeNullOrEmpty
            Set-Content (Join-Path $repo 'CLAUDE.md') 'modifié à la main'
            Remove-Item (Join-Path $repo '.claude' 'settings.json')
            Get-HarnessDrift -Path $repo | Should -Be @('.claude/settings.json', 'CLAUDE.md')
        }
    }

    Context 'Invoke-CopierUpdate' {
        BeforeAll {
            $repo = Join-Path $TestDrive 'copier'
            git init --quiet $repo | Out-Null
            # Mock exige que la commande existe : une fonction factice tient lieu de Copier sur un poste qui ne l'a pas.
            $global:ServicesTestsFakeCopier = -not (Get-Command copier -ErrorAction SilentlyContinue)
            if ($global:ServicesTestsFakeCopier) { function global:copier { } }
        }

        AfterAll {
            if ($global:ServicesTestsFakeCopier) { Remove-Item -Path Function:\copier }
            Remove-Variable -Scope Global ServicesTestsFakeCopier -ErrorAction SilentlyContinue
        }

        It 'lève l''échec de Copier sans passer à la résolution du manifeste' {
            Mock copier -ModuleName Services { $global:LASTEXITCODE = 3 }
            Mock Resolve-ManifestConflict -ModuleName Services { $true }
            { Invoke-CopierUpdate -Path $repo -Dir $repo -Answers '.copier-answers.harness.yml' -Harness } | Should -Throw '*code de sortie 3*'
            Should -Invoke Resolve-ManifestConflict -ModuleName Services -Times 0 -Exactly
        }

        It 'passe la version visée à Copier, et rien sans elle' {
            Mock copier -ModuleName Services { $global:LASTEXITCODE = 0 }
            Invoke-CopierUpdate -Path $repo -Dir $repo -Answers 'a.yml' -Ref 'v0.8.0'
            Should -Invoke copier -ModuleName Services -Times 1 -Exactly -ParameterFilter { "$args" -like '*--vcs-ref v0.8.0*' }
            Invoke-CopierUpdate -Path $repo -Dir $repo -Answers 'a.yml'
            Should -Invoke copier -ModuleName Services -Times 1 -Exactly -ParameterFilter { $args -notcontains '--vcs-ref' }
        }

        It 'donne à Copier un cache hors de son dossier par défaut, puis remet la variable : <Before>' -ForEach @(@{ Before = '' }, @{ Before = 'X:/cache' }) {
            Mock copier -ModuleName Services { $global:ServicesTestsCache = $env:COPIER_CACHE_DIR; $global:LASTEXITCODE = 0 }
            $saved = $env:COPIER_CACHE_DIR
            try {
                $env:COPIER_CACHE_DIR = $Before
                Invoke-CopierUpdate -Path $repo -Dir $repo -Answers 'a.yml'
                $global:ServicesTestsCache | Should -Be ($Before ? $Before : (Join-Path ([IO.Path]::GetTempPath()) 'services-copier-cache'))
                [string] $env:COPIER_CACHE_DIR | Should -Be $Before
            }
            finally { $env:COPIER_CACHE_DIR = $saved; Remove-Variable ServicesTestsCache -Scope Global -ErrorAction SilentlyContinue }
        }

        It 'résout le manifeste après le copier update du harness seulement, avec les --data' {
            Mock copier -ModuleName Services { $global:LASTEXITCODE = 0 }
            Mock Resolve-ManifestConflict -ModuleName Services { $false }
            Invoke-CopierUpdate -Path $repo -Dir $repo -Answers 'a.yml' -Data @('x=1') -Harness
            Invoke-CopierUpdate -Path $repo -Dir $repo -Answers 'b.yml'
            Should -Invoke copier -ModuleName Services -Times 1 -Exactly -ParameterFilter { $args -contains '--data' -and $args -contains 'x=1' -and $args -contains 'a.yml' }
            Should -Invoke Resolve-ManifestConflict -ModuleName Services -Times 1 -Exactly
        }
    }
}

Describe 'Get-LatestTag' {
    It 'donne le plus haut tag vX.Y.Z, dans l''ordre des versions et non du texte' {
        $repo = Join-Path $TestDrive 'tags'
        git init --quiet $repo
        git -C $repo -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit --quiet --allow-empty -m a
        foreach ($tag in 'v0.9.0', 'v0.10.0', 'v0.2.1', 'latest', 'v1.0.0-rc1') { git -C $repo tag $tag }
        Get-LatestTag -Source $repo | Should -Be 'v0.10.0'
    }

    It 'renvoie $null sans tag de cette forme, et lève une erreur sur une source illisible' {
        $repo = Join-Path $TestDrive 'sans-tag'
        git init --quiet $repo
        Get-LatestTag -Source $repo | Should -BeNullOrEmpty
        { Get-LatestTag -Source (Join-Path $TestDrive 'absent') } | Should -Throw '*Impossible de lire les tags*'
    }
}

Describe 'Compare-BrickVersion' {
    It '<Installed> face à <Latest> : <Expected>' -ForEach @(
        @{ Installed = 'v0.7.2'; Latest = 'v0.7.2'; Expected = 'à jour' }
        @{ Installed = 'v0.7.1'; Latest = 'v0.7.2'; Expected = 'retard correctif' }
        @{ Installed = 'v0.7.2'; Latest = 'v0.10.0'; Expected = 'retard mineur' }
        @{ Installed = 'v0.9.0'; Latest = 'v1.0.0'; Expected = 'retard majeur' }
        @{ Installed = 'v0.7.2-3-gabc1234'; Latest = 'v0.7.2'; Expected = 'en avance' }
        @{ Installed = 'v0.7.1-3-gabc1234'; Latest = 'v0.7.2'; Expected = 'retard correctif' }
        @{ Installed = 'v0.8.0'; Latest = 'v0.7.2'; Expected = 'en avance' }
        @{ Installed = 'abc1234'; Latest = 'v0.7.2'; Expected = 'inconnu' }
        @{ Installed = 'v0.7.2-rc.1'; Latest = 'v0.7.2'; Expected = 'inconnu' }
        @{ Installed = 'v0.7.2'; Latest = ''; Expected = 'inconnu' }
    ) { Compare-BrickVersion -Installed $Installed -Latest $Latest | Should -Be $Expected }
}

Describe 'Get-BrickVersions' {
    BeforeAll {
        $root = Join-Path $TestDrive 'versions'
        foreach ($n in 'app', 'lib', 'nu') { New-Item -ItemType Directory -Force (Join-Path $root $n 'frontend') | Out-Null }
        Set-Content (Join-Path $root 'app' '.copier-answers.harness.yml') "_commit: v0.7.1`n_src_path: gh:o/harness"
        Set-Content (Join-Path $root 'app' 'frontend' '.copier-answers.react.yml') "_commit: v0.6.1`n_src_path: gh:o/template-react"
        Set-Content (Join-Path $root 'lib' '.copier-answers.harness.yml') "_commit: v0.7.2`n_src_path: gh:o/harness"
        $config = @{ repos = @(
                @{ name = 'app'; status = 'active'; fullPath = (Join-Path $root 'app') }
                @{ name = 'lib'; status = 'active'; fullPath = (Join-Path $root 'lib') }
                @{ name = 'nu'; status = 'active'; fullPath = (Join-Path $root 'nu') }
                @{ name = 'absent'; status = 'active'; fullPath = (Join-Path $root 'absent') }
                @{ name = 'prevu'; status = 'planned'; fullPath = (Join-Path $root 'lib') }
            ) }
        Mock Get-LatestTag -ModuleName Services { $Source -eq 'gh:o/harness' ? 'v0.7.2' : 'v0.6.1' }
    }
    It 'rend une ligne par brique des dépôts actifs, et lit chaque source une seule fois' {
        $rows = @(Get-BrickVersions -Config $config)
        ($rows | ForEach-Object { "$($_.Depot)/$($_.Brique)=$($_.Etat)" }) -join ' ; ' | Should -Be 'app/harness=retard correctif ; app/react=à jour ; lib/harness=à jour'
        Should -Invoke Get-LatestTag -ModuleName Services -Times 2 -Exactly
    }
    It 'donne « inconnu » pour un fichier de réponses tronqué, sans arrêter le tableau' {
        $file = Join-Path $root 'nu' '.copier-answers.harness.yml'
        Set-Content $file 'kind: app'
        try { (Get-BrickVersions -Config $config | Where-Object Depot -eq 'nu').Etat | Should -Be 'inconnu' }
        finally { Remove-Item $file }
    }
    It 'donne « inconnu » aux briques d''une source injoignable, et lit les autres' {
        Mock Get-LatestTag -ModuleName Services { if ($Source -eq 'gh:o/harness') { throw 'Impossible de lire les tags.' }; 'v0.6.1' }
        $rows = @(Get-BrickVersions -Config $config -WarningAction SilentlyContinue)
        ($rows | ForEach-Object { "$($_.Depot)/$($_.Brique)=$($_.Etat)" }) -join ' ; ' | Should -Be 'app/harness=inconnu ; app/react=à jour ; lib/harness=inconnu'
    }
    It 'lit la référence Git donnée, pas le dossier de travail' {
        $dir = Join-Path $root 'git'
        git init -q -b main $dir
        Set-Content (Join-Path $dir '.copier-answers.harness.yml') "_commit: v0.7.1`n_src_path: gh:o/harness"
        git -C $dir add -A; git -C $dir -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q -m init
        Set-Content (Join-Path $dir '.copier-answers.harness.yml') "_commit: v0.7.2`n_src_path: gh:o/harness"
        $one = @{ repos = @(@{ name = 'git'; status = 'active'; fullPath = $dir }) }
        (Get-BrickVersions -Config $one).Installee | Should -Be 'v0.7.2'
        (Get-BrickVersions -Config $one -Refs @{ git = 'main' }).Installee | Should -Be 'v0.7.1'
    }
    It 'compare à la version demandée, sans lire les tags' {
        $rows = @(Get-BrickVersions -Config $config -Brick 'harness' -Latest 'v0.8.0')
        $rows.Etat | Should -Be 'retard mineur', 'retard mineur'
        Should -Invoke Get-LatestTag -ModuleName Services -Times 0 -Exactly
    }
}

Describe 'Get-RepoAudit et Open-PackageIssue' {
    BeforeAll {
        $global:ServicesTestsFakeGh = -not (Get-Command gh -ErrorAction SilentlyContinue)
        if ($global:ServicesTestsFakeGh) { function global:gh { } }
        function New-AuditRepo([string[]] $Before, [string] $Tag, [string[]] $After, [string] $Release) {
            $dir = Join-Path $TestDrive "audit-$([guid]::NewGuid())"
            git init -q -b main $dir
            git -C $dir config user.name t; git -C $dir config user.email t@example.invalid; git -C $dir config commit.gpgsign false
            if ($Release) { Set-Content (Join-Path $dir 'release.json') $Release; git -C $dir add -A }
            foreach ($subject in $Before) { git -C $dir commit -q --allow-empty -m $subject }
            if ($Tag) { git -C $dir tag $Tag }
            foreach ($subject in $After) { git -C $dir commit -q --allow-empty -m $subject }
            git -C $dir update-ref refs/remotes/origin/main main
            $dir
        }
        # Ce que gh répond, par commande ; $null : la commande échoue.
        $answers = @{}
        Mock gh -ModuleName Services {
            $key = "$($args[0]) $($args[1])"
            if ($key -eq 'run list') { $key += " $($args[$args.IndexOf('--workflow') + 1])" }
            $global:LASTEXITCODE = [int] ($null -eq $answers[$key])
            $answers[$key]
        }
        function Get-Line($Rows, [string] $Item) { ($Rows | Where-Object Controle -eq $Item | ForEach-Object { "$($_.Etat) $($_.Detail)" }) -join ' / ' }
    }
    BeforeEach {
        $answers.Clear()
        $answers['workflow list'] = '[]'; $answers['pr list'] = '[]'; $answers['issue list'] = '[]'
    }
    AfterAll {
        if ($global:ServicesTestsFakeGh) { Remove-Item -Path Function:\gh }
        Remove-Variable -Name ServicesTestsFakeGh -Scope Global
    }

    It 'rend une ligne par contrôle, même sans rien à lire : <Empty>' -ForEach @(@{ Empty = '[]' }, @{ Empty = '' }) {
        $answers['workflow list'] = $Empty; $answers['pr list'] = $Empty
        $rows = Get-RepoAudit -Slug 'o/r' -Path (New-AuditRepo 'feat: a (#1)') -Branch main
        $rows.Controle -join ' ' | Should -Be 'branches versions CI publication PR commits'
        $rows.Etat | Select-Object -Unique | Should -Be 'OK'
        Get-Line $rows 'publication' | Should -Be 'OK aucun tag'
        Get-Line $rows 'CI' | Should -Be 'OK aucun passage sur main'
    }
    It 'signale une branche par défaut autre que main, et une branche develop' {
        $repo = New-AuditRepo 'feat: a (#1)'
        git -C $repo update-ref refs/remotes/origin/autre main
        Get-Line (Get-RepoAudit -Slug 'o/r' -Path $repo -Branch main) 'branches' | Should -Be 'OK main par défaut, pas de develop'
        Get-Line (Get-RepoAudit -Slug 'o/r' -Path $repo -Branch autre) 'branches' | Should -Be 'WARN branche par défaut : autre, main attendue'
        git -C $repo update-ref refs/remotes/origin/develop main
        Get-Line (Get-RepoAudit -Slug 'o/r' -Path $repo -Branch main) 'branches' | Should -Be 'WARN develop existe encore'
        Get-Line (Get-RepoAudit -Slug 'o/r' -Path $repo -Branch develop) 'branches' | Should -Be 'WARN branche par défaut : develop, main attendue ; develop existe encore'
    }
    It 'lit le dernier passage terminé de chaque workflow, et nomme celui qui échoue' {
        $answers['workflow list'] = '[{"id":1,"name":"checks"},{"id":2,"name":"publish"},{"id":3,"name":"jamais"}]'
        $answers['run list 1'] = '[{"conclusion":"success","url":"u1"}]'
        $answers['run list 2'] = '[{"conclusion":"failure","url":"u2"}]'
        $answers['run list 3'] = '[]'
        $repo = New-AuditRepo 'feat: a (#1)'
        Get-Line (Get-RepoAudit -Slug 'o/r' -Path $repo -Branch main) 'CI' | Should -Be 'WARN publish : failure u2'
        $answers['run list 2'] = '[{"conclusion":"skipped","url":"u2"}]'
        Get-Line (Get-RepoAudit -Slug 'o/r' -Path $repo -Branch main) 'CI' | Should -Be 'OK checks, publish'
    }
    It 'met en échec ce que GitHub ne rend pas, sans arrêter les autres contrôles' {
        $answers['workflow list'] = $null; $answers['pr list'] = $null
        $rows = Get-RepoAudit -Slug 'o/r' -Path (New-AuditRepo 'feat: a (#1)') -Branch main
        Get-Line $rows 'CI' | Should -BeLike 'FAIL*'
        Get-Line $rows 'PR' | Should -BeLike 'FAIL*'
        Get-Line $rows 'commits' | Should -BeLike 'OK*'
        $answers['workflow list'] = '[{"id":1,"name":"checks"}]'
        Get-Line (Get-RepoAudit -Slug 'o/r' -Path (New-AuditRepo 'feat: a (#1)') -Branch main) 'CI' | Should -BeLike 'FAIL checks : illisible'
    }
    It 'signale les PR sans issue, sauf celles de Renovate' {
        $answers['pr list'] = '[{"number":4,"headRefName":"renovate/x","closingIssuesReferences":[]},{"number":5,"headRefName":"feature/1-a","closingIssuesReferences":[{"number":1}]}]'
        $repo = New-AuditRepo 'feat: a (#1)'
        Get-Line (Get-RepoAudit -Slug 'o/r' -Path $repo -Branch main) 'PR' | Should -Be 'INFO 2 ouverte(s) : #4, #5'
        $answers['pr list'] = '[{"number":6,"headRefName":"x","closingIssuesReferences":[]}]'
        Get-Line (Get-RepoAudit -Slug 'o/r' -Path $repo -Branch main) 'PR' | Should -Be 'WARN 1 ouverte(s) : #6 ; sans issue liée : #6'
    }
    It 'compte les commits et juge leurs titres depuis la dernière version seulement' {
        $repo = New-AuditRepo 'vieux titre' 'v1.0.0' 'feat: b (#2)', 'mauvais titre'
        $rows = Get-RepoAudit -Slug 'o/r' -Path $repo -Branch main
        Get-Line $rows 'publication' | Should -Be 'INFO 2 commit(s) depuis v1.0.0'
        Get-Line $rows 'commits' | Should -Be 'WARN 1 hors convention (depuis v1.0.0) : mauvais titre'
        (Get-RepoAudit -Slug 'o/r' -Path $repo -Branch main -Kind 'ideas').Controle | Should -Not -Contain 'commits'
    }
    It 'suit chaque paquet de libs par son propre tag et son dossier' {
        $repo = New-AuditRepo 'feat: a (#1)' 'ui-v0.1.0' @() '{ "packages": { "ui": { "path": "node/ui" }, "hosting": { "path": "dotnet/h" } } }'
        New-Item -ItemType Directory -Force (Join-Path $repo 'node' 'ui') | Out-Null
        Set-Content (Join-Path $repo 'node' 'ui' 'a.txt') 'x'
        New-Item -ItemType Directory -Force (Join-Path $repo 'dotnet' 'h') | Out-Null
        Set-Content (Join-Path $repo 'dotnet' 'h' 'a.txt') 'x'
        git -C $repo add -A; git -C $repo commit -q -m 'feat: b (#2)'; git -C $repo update-ref refs/remotes/origin/main main
        Get-Line (Get-RepoAudit -Slug 'o/libs' -Path $repo -Branch main) 'publication' | Should -Be 'INFO hosting : jamais publié / INFO ui : 1 commit(s) depuis ui-v0.1.0'
    }
    It 'dit ce que release.json a d''inexploitable, et finit l''examen : <Release>' -ForEach @(
        @{ Release = '{ "packages": '; Expected = 'FAIL release.json illisible*' }
        @{ Release = '{ "autre": 1 }'; Expected = 'FAIL release.json illisible*' }
        @{ Release = '{ "packages": ["ui"] }'; Expected = 'FAIL release.json illisible*' }
        @{ Release = '{ "packages": { "ui": { "registry": "npm" } } }'; Expected = 'FAIL ui : « path » absent*' }
        @{ Release = '{ "packages": { "ui": { "path": ["node/ui"] } } }'; Expected = 'FAIL ui : « path » absent*' }
        @{ Release = '{ "packages": { "ui": { "path": "node/ancien" } } }'; Expected = 'FAIL ui : « node/ancien » (release.json) introuvable sur main' }
        @{ Release = '{ "packages": { "ui": { "path": "../ailleurs" } } }'; Expected = 'FAIL ui : « ../ailleurs » (release.json) introuvable sur main' }
        @{ Release = '{ "packages": {} }'; Expected = 'INFO aucun paquet déclaré*' }
    ) {
        $rows = & { $ErrorActionPreference = 'Stop'; Get-RepoAudit -Slug 'o/libs' -Path (New-AuditRepo 'feat: a (#1)' $null @() $Release) -Branch main }
        Get-Line $rows 'publication' | Should -BeLike $Expected
        $rows.Controle | Should -Contain 'commits'
    }
    It 'met une version inconnue en échec, à côté des retards' {
        $versions = [pscustomobject]@{ Brique = 'harness'; Installee = 'v0.7.0'; Derniere = 'v0.8.0'; Etat = 'retard mineur' }, [pscustomobject]@{ Brique = 'react'; Installee = 'v0.6.1'; Derniere = $null; Etat = 'inconnu' }
        Get-Line (Get-RepoAudit -Slug 'o/r' -Path (New-AuditRepo 'feat: a (#1)') -Branch main -Versions $versions) 'versions' |
            Should -BeLike 'FAIL react : version inconnue*.copier-answers.react.yml* / WARN harness v0.7.0 : retard mineur (v0.8.0)'
    }
    It 'ouvre une issue une seule fois, et jamais en aperçu : <Label>' -ForEach @(
        @{ Label = 'aucune du même titre'; Known = '[{"title":"Autre","url":"u"}]'; State = 'ouverte'; Created = 1 }
        @{ Label = 'déjà ouverte'; Known = '[{"title":"paquet cassé","url":"u9"}]'; State = 'déjà ouverte'; Created = 0 }
        @{ Label = 'issues illisibles'; Known = $null; State = 'illisible'; Created = 0 }
        @{ Label = 'aperçu'; Known = '[]'; State = 'à ouvrir'; Created = 0; Preview = $true }
    ) {
        $answers['issue list'] = $Known; $answers['issue create'] = 'https://github.com/o/r/issues/1'
        $uses = [pscustomobject]@{ Fichier = 'package.json'; Version = '1.0.0' }
        (Open-PackageIssue -Slug 'o/r' -Package 'p' -Title 'Paquet cassé' -Body 'Corps.' -Uses $uses -WhatIf:([bool] $Preview)).Etat | Should -Be $State
        Should -Invoke gh -ModuleName Services -Times $Created -Exactly -ParameterFilter { "$args" -match '(?s)^issue create.*--title Paquet cassé --label bug.*Corps\..*`package\.json` : 1\.0\.0' }
    }
}

Describe 'Test-CommitSubject' {
    It '<Subject> : <Expected>' -ForEach @(
        @{ Subject = 'feat(api): add PDF export (#42)'; Expected = $true }
        @{ Subject = 'chore(release): v0.7.2 (#141)'; Expected = $true }
        @{ Subject = 'fix(scripts)!: drop the old key (#68) (#72)'; Expected = $true }
        @{ Subject = 'feat: add PDF export'; Expected = $false }
        @{ Subject = 'Add PDF export (#42)'; Expected = $false }
        @{ Subject = 'wip: x (#1)'; Expected = $false }
    ) { Test-CommitSubject $Subject | Should -Be $Expected }
}

Describe 'Get-PackageUses' {
    BeforeAll {
        $repo = Join-Path $TestDrive 'packages'
        New-Item -ItemType Directory -Force (Join-Path $repo 'front'), (Join-Path $repo 'back') | Out-Null
        Set-Content (Join-Path $repo 'front' 'package.json.jinja') "{`n  `"dependencies`": {`n    `"react`": `"19.2.0`",`n    `"react-dom`": `"19.2.1`"`n  }`n}"
        Set-Content (Join-Path $repo 'front' 'pnpm-lock.yaml') 'react: 19.2.0'
        Set-Content (Join-Path $repo 'back' 'App.csproj') '<Project><ItemGroup><PackageReference Include="Npgsql" /><PackageReference Include="Npgsql.Json" Version="9.0.0" /></ItemGroup></Project>'
        Set-Content (Join-Path $repo 'Directory.Packages.props') '<Project><ItemGroup><PackageVersion Include="Npgsql" Version="10.0.1" /></ItemGroup></Project>'
        git -C $repo init -q -b main
        git -C $repo add -A
        git -C $repo -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q -m 'chore: init'
        # Le dossier de travail ne compte pas.
        Set-Content (Join-Path $repo 'front' 'package.json.jinja') '{}'
    }
    It 'trouve un paquet npm par son nom exact, hors du fichier de verrouillage' {
        $uses = @(Get-PackageUses -Path $repo -Ref main -Package react)
        $uses | Should -HaveCount 1
        $uses[0].Fichier | Should -Be 'front/package.json.jinja'
        $uses[0].Version | Should -Be '19.2.0'
    }
    It 'trouve un paquet NuGet, sans tenir compte de la casse, avec sa version centrale' {
        $uses = @(Get-PackageUses -Path $repo -Ref main -Package npgsql | Sort-Object Fichier)
        $uses.Fichier | Should -Be 'back/App.csproj', 'Directory.Packages.props'
        $uses.Version | Should -Be '(version centrale)', '10.0.1'
    }
    It 'ne rend rien pour un paquet absent' {
        Get-PackageUses -Path $repo -Ref main -Package 'reac' | Should -BeNullOrEmpty
    }
}

Describe 'Select-SyncTarget' {
    BeforeAll {
        $versions = @(
            [pscustomobject]@{ Depot = 'a'; Etat = 'retard mineur' }, [pscustomobject]@{ Depot = 'b'; Etat = 'à jour' }
            [pscustomobject]@{ Depot = 'c'; Brique = 'react'; Etat = 'inconnu' }, [pscustomobject]@{ Depot = 'd'; Etat = 'en avance' }
        )
    }
    It 'prend les retards, et met à part une version inconnue sans arrêter les autres' {
        $sync = Select-SyncTarget -Versions $versions
        $sync.Targets.Depot | Should -Be 'a'
        $sync.Blind.Depot | Should -Be 'c'
        $sync.Blind.Detail | Should -BeLike 'react : version inconnue*.copier-answers.react.yml*'
        # Un échec pour de vrai, pas dans un aperçu.
        Test-SyncFailed $sync.Blind | Should -BeTrue
        Test-SyncFailed $sync.Blind -Preview | Should -BeFalse
        Test-SyncFailed ([pscustomobject]@{ Etat = 'arrêté' }) -Preview | Should -BeTrue
        Test-SyncFailed ([pscustomobject]@{ Etat = 'PR ouverte' }) | Should -BeFalse
        Test-SyncFailed @() | Should -BeFalse
    }
    It 'force les dépôts nommés, sauf une version inconnue' {
        $sync = Select-SyncTarget -Versions $versions -Name b, c
        $sync.Targets.Depot | Should -Be 'b'
        $sync.Blind.Depot | Should -Be 'c'
        (Select-SyncTarget -Versions $versions -Name b).Blind | Should -BeNullOrEmpty
    }
}

Describe 'Propagation des templates' {
    BeforeAll {
        $wt = $TestDrive
        # Toujours une fonction : pnpm est un script .ps1 sur certains postes, que Mock ne remplace pas.
        function global:pnpm { }
        $react = [pscustomobject]@{ Brique = 'react'; Installee = 'v0.6.1'; Derniere = 'v0.7.0' }
        $dotnet = [pscustomobject]@{ Brique = 'dotnet'; Installee = 'v0.6.1'; Derniere = 'v0.6.2' }
        Mock Resolve-ProjectState -ModuleName Services { @{ Bricks = @{ react = @{ _src_path = 'gh:o/template-react' }; dotnet = @{ _src_path = 'gh:o/template-dotnet' } } } }
        Mock Get-UpdatePlan -ModuleName Services {
            foreach ($b in 'harness', 'react', 'dotnet') { [pscustomobject]@{ Brick = $b; Dir = "dir-$b"; Answers = "$b.yml"; Data = @("x=$b"); From = 'v0.6.1'; Unrecorded = @() } }
        }
        Mock Invoke-CopierUpdate -ModuleName Services { }
        Mock Get-ProjectChanges -ModuleName Services { [pscustomobject]@{ Changed = @(); Conflicts = @() } }
        Mock pnpm -ModuleName Services { $global:LASTEXITCODE = 0 }
    }
    AfterAll {
        Remove-Item -Path Function:\pnpm
    }
    It 'nomme la branche, l''issue et le commit d''après les briques' {
        $sync = Get-TemplateSync -Bricks $react, $dotnet
        $sync.Branch | Should -Be 'chore/templates-react-v0.7.0-dotnet-v0.6.2'
        $sync.Title | Should -Be 'Templates : react v0.7.0, dotnet v0.6.2'
        $sync.Subject | Should -Be 'chore(templates): update react to v0.7.0 and dotnet to v0.6.2'
    }
    It 'ne met à jour que la brique demandée, à la version visée, sans installer les paquets pour le back seul' {
        $summary = Invoke-TemplateUpdate -Path $wt -Name app -Config @{} -Bricks $dotnet
        $summary | Should -BeLike '*- dotnet : v0.6.1 → v0.6.2 (*https://github.com/o/template-dotnet/releases/tag/v0.6.2*'
        $summary | Should -Not -BeLike '*react*'
        Should -Invoke Invoke-CopierUpdate -ModuleName Services -Times 1 -Exactly
        Should -Invoke Invoke-CopierUpdate -ModuleName Services -Times 1 -Exactly -ParameterFilter { $Answers -eq 'dotnet.yml' -and $Ref -eq 'v0.6.2' -and "$Data" -eq 'x=dotnet' }
        Should -Invoke pnpm -ModuleName Services -Times 0 -Exactly
        Should -Invoke Resolve-ProjectState -ModuleName Services -Times 1 -Exactly -ParameterFilter { $Path -eq $wt }
    }
    It 'installe les paquets quand le front change, et le dit s''il échoue' {
        $null = Invoke-TemplateUpdate -Path $wt -Name app -Config @{} -Bricks $react
        Should -Invoke pnpm -ModuleName Services -Times 1 -Exactly
        Mock pnpm -ModuleName Services { $global:LASTEXITCODE = 1; 'réseau coupé' }
        { Invoke-TemplateUpdate -Path $wt -Name app -Config @{} -Bricks $react } | Should -Throw '*pnpm install : réseau coupé*'
    }
    It 's''arrête au premier conflit, sans toucher à la brique suivante' {
        Mock Get-ProjectChanges -ModuleName Services { [pscustomobject]@{ Changed = @('a'); Conflicts = @('a') } }
        $null = Invoke-TemplateUpdate -Path $wt -Name app -Config @{} -Bricks $react, $dotnet
        Should -Invoke Invoke-CopierUpdate -ModuleName Services -Times 1 -Exactly
        Should -Invoke pnpm -ModuleName Services -Times 0 -Exactly
    }
    It 'refuse avant d''écrire : brique absente de la branche, ou réponse de liaison non enregistrée' {
        { Invoke-TemplateUpdate -Path $wt -Name app -Config @{} -Bricks ([pscustomobject]@{ Brique = 'python'; Derniere = 'v1.0.0' }) } | Should -Throw '*brique absente*python*'
        Mock Get-UpdateRefusal -ModuleName Services { 'Réponses de liaison non enregistrées' }
        { Invoke-TemplateUpdate -Path $wt -Name app -Config @{} -Bricks $react } | Should -Throw '*non enregistrées*'
        Should -Invoke Invoke-CopierUpdate -ModuleName Services -Times 0 -Exactly
    }
}

Describe 'Invoke-RepoSync' {
    BeforeAll {
        # Un dépôt avec son origine locale, un doctor factice (en échec si `casse` existe), et un gh simulé.
        $global:ServicesTestsFakeGh = -not (Get-Command gh -ErrorAction SilentlyContinue)
        if ($global:ServicesTestsFakeGh) { function global:gh { } }
        function New-SyncRepo {
            $dir = Join-Path $TestDrive "sync-$([guid]::NewGuid())"
            $repo = Join-Path $dir 'repo'
            New-Item -ItemType Directory -Force (Join-Path $repo '.harness' 'tools') | Out-Null
            Set-Content (Join-Path $repo '.harness' 'tools' 'doctor.ps1') 'if (Test-Path (Join-Path $PSScriptRoot .. .. casse)) { "hooks  FAIL  cassé"; exit 1 }; exit 0'
            Set-Content (Join-Path $repo 'a.txt') 'avant'
            git init -q --bare -b main (Join-Path $dir 'origin.git')
            git -C $repo init -q -b main
            git -C $repo config user.name t; git -C $repo config user.email t@example.invalid; git -C $repo config commit.gpgsign false
            git -C $repo add -A; git -C $repo commit -q -m 'chore: init'
            git -C $repo remote add origin (Join-Path $dir 'origin.git')
            git -C $repo push -q origin main
            # Du travail en cours, que la propagation ne doit ni voir ni changer.
            Set-Content (Join-Path $repo 'a.txt') 'en cours'
            @{ Slug = 'o/repo'; RepoPath = $repo; Worktree = (Join-Path $dir 'wt'); Branch = 'chore/harness-v0.8.0'; Title = 'Harness v0.8.0'; Subject = 'chore(harness): update to v0.8.0' }
        }
        function Get-RemoteBranches($Sync) { @(git -C $Sync.RepoPath ls-remote --heads origin | ForEach-Object { ($_ -split 'refs/heads/')[1] }) }
        Mock gh -ModuleName Services {
            $global:LASTEXITCODE = 0
            switch ("$($args[0]) $($args[1])") { 'repo view' { 'main' } 'issue create' { 'https://github.com/o/repo/issues/12' } 'pr create' { 'https://github.com/o/repo/pull/13' } }
        }
    }
    AfterAll {
        if ($global:ServicesTestsFakeGh) { Remove-Item -Path Function:\gh }
        Remove-Variable -Name ServicesTestsFakeGh -Scope Global
    }

    It 'ouvre une PR liée à son issue, sans toucher au dossier de travail' {
        $sync = New-SyncRepo
        $row = Invoke-RepoSync @sync -Update { param($path) Set-Content (Join-Path $path 'b.txt') 'neuf'; 'Résumé.' }
        $row.Etat | Should -Be 'PR ouverte'
        $row.Detail | Should -Be 'https://github.com/o/repo/pull/13'
        Get-RemoteBranches $sync | Should -Contain $sync.Branch
        git -C $sync.RepoPath log -1 --format=%s "origin/$($sync.Branch)" | Should -Be 'chore(harness): update to v0.8.0 (#12)'
        Should -Invoke gh -ModuleName Services -Times 1 -Exactly -ParameterFilter { "$args" -like 'pr create*--base main*Closes #12*Résumé.*' }
        Get-Content (Join-Path $sync.RepoPath 'a.txt') | Should -Be 'en cours'
        git -C $sync.RepoPath branch --show-current | Should -Be 'main'
        Test-Path $sync.Worktree | Should -BeFalse
        git -C $sync.RepoPath branch --list $sync.Branch | Should -BeNullOrEmpty
        # Sans checks.yml, aucun contrôle à lancer.
        Should -Invoke gh -ModuleName Services -Times 0 -Exactly -ParameterFilter { $args[0] -eq 'workflow' }
    }
    It 'ne lance pas les contrôles une seconde fois quand ils partent seuls sur la PR' {
        $sync = New-SyncRepo
        $update = { param($path) $dir = Join-Path $path '.github' 'workflows'; New-Item -ItemType Directory -Force $dir | Out-Null; Set-Content (Join-Path $dir 'checks.yml') "on:`n  pull_request:`n  workflow_dispatch:"; 'Résumé.' }
        (Invoke-RepoSync @sync -Update $update).Etat | Should -Be 'PR ouverte'
        Should -Invoke gh -ModuleName Services -Times 0 -Exactly -ParameterFilter { $args[0] -eq 'workflow' }
    }
    It 'lance les contrôles du dépôt sur la PR, et garde la PR quand GitHub les refuse' {
        $sync = New-SyncRepo
        $update = { param($path) $dir = Join-Path $path '.github' 'workflows'; New-Item -ItemType Directory -Force $dir | Out-Null; Set-Content (Join-Path $dir 'checks.yml') 'x'; 'Résumé.' }
        (Invoke-RepoSync @sync -Update $update).Detail | Should -Be 'https://github.com/o/repo/pull/13'
        Should -Invoke gh -ModuleName Services -Times 1 -Exactly -ParameterFilter { "$args" -eq "workflow run checks.yml --repo o/repo --ref $($sync.Branch)" }
        Mock gh -ModuleName Services -ParameterFilter { $args[0] -eq 'workflow' } { $global:LASTEXITCODE = 1; 'HTTP 403' }
        $sync = New-SyncRepo
        $row = Invoke-RepoSync @sync -Update $update
        $row.Etat | Should -Be 'PR ouverte'
        $row.Detail | Should -BeLike 'https://github.com/o/repo/pull/13 (contrôles non lancés*HTTP 403)'
    }
    It 'passe un dépôt dont la branche existe déjà sur GitHub' {
        $sync = New-SyncRepo
        git -C $sync.RepoPath push -q origin "main:refs/heads/$($sync.Branch)"
        (Invoke-RepoSync @sync -Update { throw 'jamais appelé' }).Etat | Should -Be 'déjà proposé'
    }
    It 'distingue une branche locale jamais poussée' {
        $sync = New-SyncRepo
        git -C $sync.RepoPath branch $sync.Branch
        $row = Invoke-RepoSync @sync -Update { throw 'jamais appelé' }
        $row.Etat | Should -Be 'arrêté'
        $row.Detail | Should -BeLike '*jamais poussée*'
        git -C $sync.RepoPath branch --list $sync.Branch | Should -Not -BeNullOrEmpty
    }
    It 'garde la PR quand la carte du Project est refusée, et le dit' {
        Mock gh -ModuleName Services -ParameterFilter { "$args" -like 'issue edit*' } { $global:LASTEXITCODE = 1; 'scope manquant' }
        $sync = New-SyncRepo
        $row = Invoke-RepoSync @sync -Update { param($path) Set-Content (Join-Path $path 'b.txt') 'neuf'; 'Résumé.' }
        $row.Etat | Should -Be 'PR ouverte'
        $row.Detail | Should -BeLike 'https://github.com/o/repo/pull/13 (issue absente du Project*scope manquant)'
    }
    It 'ne laisse rien quand la mise à jour est refusée ou ne change rien : <Label>' -ForEach @(
        @{ Label = 'refus'; Update = { throw 'fichiers du harness modifiés à la main' }; Etat = 'arrêté' }
        @{ Label = 'aucun changement'; Update = { 'Résumé.' }; Etat = 'rien à faire' }
    ) {
        $sync = New-SyncRepo
        (Invoke-RepoSync @sync -Update $Update).Etat | Should -Be $Etat
        Test-Path $sync.Worktree | Should -BeFalse
        git -C $sync.RepoPath branch --list $sync.Branch | Should -BeNullOrEmpty
        Get-RemoteBranches $sync | Should -Be 'main'
    }
    It 'garde le worktree et n''ouvre rien : <Label>' -ForEach @(
        @{ Label = 'erreur après une écriture'; Detail = '*pnpm install*worktree gardé*'; Update = { param($path) Set-Content (Join-Path $path 'b.txt') 'neuf'; throw 'pnpm install : réseau coupé' } }
        @{ Label = 'doctor en échec'; Detail = '*doctor en échec*hooks  FAIL  cassé*'; Update = { param($path) Set-Content (Join-Path $path 'casse') 'x'; 'Résumé.' } }
        @{ Label = 'refus du pre-commit'; Detail = '*commit*refusé par le hook*worktree gardé*'; Update = {
                param($path)
                $hooks = Join-Path (git -C $path rev-parse --path-format=absolute --git-common-dir) 'hooks'
                New-Item -ItemType Directory -Force $hooks | Out-Null
                [IO.File]::WriteAllText((Join-Path $hooks 'pre-commit'), "#!/bin/sh`necho 'refusé par le hook'`nexit 1`n")
                if (-not $IsWindows) { chmod +x (Join-Path $hooks 'pre-commit') }
                Set-Content (Join-Path $path 'b.txt') 'neuf'; 'Résumé.'
            } }
        @{ Label = 'conflit'; Detail = '*conflits à résoudre*a.txt*'; Update = {
                param($path)
                $ids = 'base', 'nous', 'eux' | ForEach-Object { $_ | git -C $path hash-object -w --stdin }
                "0 $('0' * 40)`ta.txt`n100644 $($ids[0]) 1`ta.txt`n100644 $($ids[1]) 2`ta.txt`n100644 $($ids[2]) 3`ta.txt" | git -C $path update-index --index-info
                'Résumé.'
            } }
        @{ Label = 'conflit, sans résumé (templates)'; Detail = '*conflits à résoudre*a.txt*'; Update = {
                param($path)
                $ids = 'base', 'nous', 'eux' | ForEach-Object { $_ | git -C $path hash-object -w --stdin }
                "0 $('0' * 40)`ta.txt`n100644 $($ids[0]) 1`ta.txt`n100644 $($ids[1]) 2`ta.txt`n100644 $($ids[2]) 3`ta.txt" | git -C $path update-index --index-info
            } }
    ) {
        $sync = New-SyncRepo
        $row = Invoke-RepoSync @sync -Update $Update
        $row.Etat | Should -Be 'arrêté'
        $row.Detail | Should -BeLike $Detail
        Test-Path $sync.Worktree | Should -BeTrue
        Get-RemoteBranches $sync | Should -Be 'main'
        Should -Invoke gh -ModuleName Services -Times 0 -Exactly -ParameterFilter { $args[1] -eq 'create' }
        # Le passage suivant ne l'écrase pas.
        (Invoke-RepoSync @sync -Update { throw 'jamais appelé' }).Detail | Should -BeLike '*un worktree précédent est resté*'
    }
}

Describe 'Update-RepoEntryText' {
    BeforeAll {
        $archi = Resolve-ProjectArchi -Frontend react -Backend dotnet -Postgres $true
        $ports = [ordered]@{ front = 5210; back = 5211; db = 5212 }
        $text = @(
            '# Dépôts'
            'repos:'
            '  - name: demo-stack'
            '    kind: app'
            '    visibility: private'
            '    status: active       # phase 6'
            '    theme: app'
            '    archi: { frontend: react, backend: none, postgres: false, auth: none }'
            '    ports: { front: 5210 }'
            ''
            '  - name: autre'
            '    kind: app'
        ) -join "`n"
    }

    It 'remplace archi et ports de l''entrée, sans toucher au reste ni aux commentaires' {
        $new = Update-RepoEntryText -Text $text -Name 'demo-stack' -Theme 'app' -Archi $archi -Ports $ports
        $new -split "`n" | Should -Be @(
            '# Dépôts'
            'repos:'
            '  - name: demo-stack'
            '    kind: app'
            '    visibility: private'
            '    status: active       # phase 6'
            '    theme: app'
            '    archi: { frontend: react, backend: dotnet, postgres: true, auth: none }'
            '    ports: { front: 5210, back: 5211, db: 5212 }'
            ''
            '  - name: autre'
            '    kind: app'
        )
    }

    It 'ajoute le thème d''un front ajouté, et garde les fins de ligne CRLF' {
        $api = ($text -replace "    theme: app`n", '' -replace 'frontend: react, backend: none', 'frontend: none, backend: dotnet' -replace 'front: 5210', 'back: 5211') -replace "`n", "`r`n"
        $new = Update-RepoEntryText -Text $api -Name 'demo-stack' -Theme 'tech' -Archi (Resolve-ProjectArchi -Frontend react -Backend dotnet) -Ports ([ordered]@{ front = 5210; back = 5211 })
        $api | Should -Not -BeLike '*theme:*'
        $new | Should -BeLike "*status: active       # phase 6`r`n    theme: tech`r`n    archi: { frontend: react, backend: dotnet, postgres: false, auth: none }`r`n    ports: { front: 5210, back: 5211 }`r`n`r`n  - name: autre*"
    }

    It 'garde les commentaires de fin de ligne et la place des clés remplacées' {
        $commented = $text -replace '(    archi: \{[^}]*\})', '$1  # front seul' -replace '(    ports: \{ front: 5210 \})', "`$1`n    path: ailleurs"
        $new = Update-RepoEntryText -Text $commented -Name 'demo-stack' -Theme 'app' -Archi $archi -Ports $ports
        $new | Should -BeLike "*    theme: app`n    archi: { frontend: react, backend: dotnet, postgres: true, auth: none }  # front seul`n    ports: { front: 5210, back: 5211, db: 5212 }`n    path: ailleurs`n*"
    }

    It 'refuse une entrée absente, ou dont une clé tient sur plusieurs lignes' {
        { Update-RepoEntryText -Text $text -Name 'inconnu' -Theme 'app' -Archi $archi -Ports $ports } | Should -Throw '*absent de repos.yaml*'
        $multi = $text -replace '    ports: \{ front: 5210 \}', "    ports:`n      front: 5210"
        { Update-RepoEntryText -Text $multi -Name 'demo-stack' -Theme 'app' -Archi $archi -Ports $ports } | Should -Throw '*une ligne par clé*'
    }
}

Describe 'Ports locaux' {
    BeforeAll {
        function New-App([string] $Root, [string] $Name, [int] $Port) {
            New-Item -ItemType Directory -Force (Join-Path $Root $Name 'frontend') | Out-Null
            Set-Content (Join-Path $Root $Name 'frontend' '.copier-answers.react.yml') "_commit: v0.1.0`nport: $Port`nproject_name: $Name"
        }
        function New-Api([string] $Root, [string] $Name, [int] $Port) {
            New-Item -ItemType Directory -Force (Join-Path $Root $Name 'backend') | Out-Null
            Set-Content (Join-Path $Root $Name 'backend' '.copier-answers.dotnet.yml') "_commit: v0.1.0`nport: $Port`nproject_name: $Name"
        }
        function New-Db([string] $Root, [string] $Name, [int] $Port) {
            # Extrait du backend/compose.yaml de template-dotnet (option postgres) : le port se lit dans ports de db.
            New-Item -ItemType Directory -Force (Join-Path $Root $Name 'backend') | Out-Null
            Set-Content (Join-Path $Root $Name 'backend' 'compose.yaml') "services:`n  db:`n    image: postgres:18-alpine`n    ports:`n      - `"127.0.0.1:${Port}:5432`"`n"
        }
    }

    Context 'Get-ProjectPorts' {
        It 'donne front +0, back +1, db +2, pour les seules briques présentes' {
            $ports = Get-ProjectPorts -Block 5210 -Archi @{ Frontend = 'react'; Backend = 'dotnet'; Postgres = $true }
            @($ports.Keys) | Should -Be @('front', 'back', 'db')
            @($ports.Values) | Should -Be @(5210, 5211, 5212)
            @((Get-ProjectPorts -Block 5210 -Archi @{ Frontend = 'none'; Backend = 'python'; Postgres = $false }).Keys) | Should -Be @('back')
        }
    }

    Context 'Get-DeclaredFrontPort' {
        It 'lit la réponse port de template-react' {
            $root = Join-Path $TestDrive 'declared'
            New-App $root 'app' 5220
            Get-DeclaredFrontPort -Path (Join-Path $root 'app') | Should -Be 5220
        }

        It 'lit le server.port du playground de libs, 5173 quand Vite le laisse par défaut' {
            $vite = Join-Path $TestDrive 'libs' 'node' 'playground' 'vite.config.ts'
            New-Item -ItemType Directory -Force (Split-Path $vite) | Out-Null
            Set-Content $vite "export default defineConfig({`n  plugins: [react()],`n});"
            Get-DeclaredFrontPort -Path (Join-Path $TestDrive 'libs') | Should -Be 5173
            Set-Content $vite "export default defineConfig({`n  server: { port: 5200, strictPort: true },`n});"
            Get-DeclaredFrontPort -Path (Join-Path $TestDrive 'libs') | Should -Be 5200
        }

        It 'ne trouve rien dans un dossier sans front' {
            Get-DeclaredFrontPort -Path $TestDrive | Should -BeNullOrEmpty
        }
    }

    Context 'Get-DeclaredBackPort' {
        It 'lit la réponse port de template-dotnet' {
            $root = Join-Path $TestDrive 'declared-back'
            New-Api $root 'api' 5231
            Get-DeclaredBackPort -Path (Join-Path $root 'api') | Should -Be 5231
        }

        It 'ne trouve rien dans un dossier sans back' {
            Get-DeclaredBackPort -Path $TestDrive | Should -BeNullOrEmpty
        }
    }

    Context 'Get-DeclaredDbPort' {
        It 'lit le port publié vers le 5432 de Postgres dans backend/compose.yaml' {
            $root = Join-Path $TestDrive 'declared-db'
            New-Db $root 'api' 5232
            Get-DeclaredDbPort -Path (Join-Path $root 'api') | Should -Be 5232
        }

        It 'lit aussi le port entre guillemets simples ou sans IP, mais pas un autre port de conteneur' {
            $dir = Join-Path $TestDrive 'declared-db-forms' 'api' 'backend'
            New-Item -ItemType Directory -Force $dir | Out-Null
            $compose = Join-Path $dir 'compose.yaml'
            Set-Content $compose "services:`n  db:`n    ports:`n      - '5242:5432'`n"
            Get-DeclaredDbPort -Path (Split-Path $dir) | Should -Be 5242
            Set-Content $compose "services:`n  db:`n    ports:`n      - `"127.0.0.1:5242:6432`"`n"
            Get-DeclaredDbPort -Path (Split-Path $dir) | Should -BeNullOrEmpty
        }

        It 'ne trouve rien dans un dossier sans base' {
            Get-DeclaredDbPort -Path $TestDrive | Should -BeNullOrEmpty
        }
    }

    Context 'Get-NextPortBlock' {
        It 'prend 5200 quand rien n''est pris' {
            $root = Join-Path $TestDrive 'vide'
            New-Item -ItemType Directory -Force $root | Out-Null
            Get-NextPortBlock -Config @{ repos = @(@{ name = 'harness' }) } -Root $root | Should -Be 5200
        }

        It 'prend le premier bloc libre, trous compris, en comptant les projets -Local' {
            $root = Join-Path $TestDrive 'pris'
            New-App $root 'essai' 5221
            $config = @{ repos = @(
                    @{ name = 'libs'; ports = @{ front = 5200 } }
                    @{ name = 'demo'; ports = @{ front = 5230; back = 5231 } }
                )
            }
            Get-NextPortBlock -Config $config -Root $root | Should -Be 5210
            $config.repos += @{ name = 'autre'; ports = @{ db = 5212 } }
            Get-NextPortBlock -Config $config -Root $root | Should -Be 5240
        }

        It 'compte le back d''un projet -Local sans front' {
            $root = Join-Path $TestDrive 'api-local'
            New-Api $root 'essai-api' 5201
            Get-NextPortBlock -Config @{ repos = @() } -Root $root | Should -Be 5210
            $usage = @(Get-PortUsage -Config @{ repos = @() } -Root $root)
            $usage.Brick | Should -Be 'back'
            $usage.Source | Should -Be 'disque'
        }

        It 'compte la base d''un projet -Local' {
            $root = Join-Path $TestDrive 'db-local'
            New-Api $root 'stock' 5201
            New-Db $root 'stock' 5202
            New-Db $root 'base-seule' 5212
            $usage = @(Get-PortUsage -Config @{ repos = @() } -Root $root)
            @($usage | Where-Object Brick -eq 'db' | Sort-Object Port).Port | Should -Be @(5202, 5212)
            Get-NextPortBlock -Config @{ repos = @() } -Root $root | Should -Be 5220
        }

        It 'ne compte pas deux fois un dépôt dont le dossier diffère du nom' {
            $root = Join-Path $TestDrive 'chemin'
            New-App $root 'xdir' 5220
            $config = @{ repos = @(@{ name = 'x'; ports = @{ front = 5220 }; fullPath = (Join-Path $root 'xdir') }) }
            @(Get-PortUsage -Config $config -Root $root).Count | Should -Be 1
            Test-PortRegistry -Config $config -Root $root | Should -BeNullOrEmpty
        }

        It 'ignore une entrée mal formée sans planter' {
            $root = Join-Path $TestDrive 'vide'
            $config = @{ repos = @(@{ name = 'casse'; ports = 5200 }, @{ name = 'bon'; ports = @{ front = 5200 } }) }
            Get-NextPortBlock -Config $config -Root $root | Should -Be 5210
        }
    }

    Context 'Test-PortRegistry' {
        BeforeAll {
            $root = Join-Path $TestDrive 'registre'
            New-App $root 'bon' 5210
            New-App $root 'decale' 5173
        }

        It 'ne signale rien quand les blocs et les fronts concordent' {
            $config = @{ repos = @(@{ name = 'bon'; ports = @{ front = 5210; back = 5211 }; fullPath = (Join-Path $root 'bon') }) }
            Test-PortRegistry -Config $config -Root $root | Should -BeNullOrEmpty
        }

        It 'refuse un doublon' {
            $config = @{ repos = @(
                    @{ name = 'bon'; ports = @{ front = 5210 }; fullPath = (Join-Path $root 'bon') }
                    @{ name = 'copie'; ports = @{ front = 5210 } }
                )
            }
            $problem = Test-PortRegistry -Config $config -Root $root
            $problem.Level | Should -Be 'FAIL'
            $problem.Message | Should -BeLike '*port 5210 pris plusieurs fois : bon (front, repos.yaml), copie (front, repos.yaml)*'
        }

        It 'signale un front qui ne démarre pas sur son port' {
            $config = @{ repos = @(@{ name = 'decale'; ports = @{ front = 5220 }; fullPath = (Join-Path $root 'decale') }) }
            $problem = Test-PortRegistry -Config $config -Root $root
            $problem.Level | Should -Be 'WARN'
            $problem.Message | Should -BeLike '*decale : le front démarre sur 5173, repos.yaml lui donne 5220*'
        }

        It 'signale un back qui ne démarre pas sur son port' {
            $apiRoot = Join-Path $TestDrive 'registre-api'
            New-Api $apiRoot 'api' 5080
            $config = @{ repos = @(@{ name = 'api'; ports = @{ back = 5251 }; fullPath = (Join-Path $apiRoot 'api') }) }
            $problem = Test-PortRegistry -Config $config -Root $apiRoot
            $problem.Level | Should -Be 'WARN'
            $problem.Message | Should -BeLike '*api : le back démarre sur 5080, repos.yaml lui donne 5251*'
        }

        It 'signale une base qui ne tourne pas sur son port' {
            $dbRoot = Join-Path $TestDrive 'registre-db'
            New-Api $dbRoot 'stock' 5261
            New-Db $dbRoot 'stock' 5432
            $config = @{ repos = @(@{ name = 'stock'; ports = @{ back = 5261; db = 5262 }; fullPath = (Join-Path $dbRoot 'stock') }) }
            $problem = Test-PortRegistry -Config $config -Root $dbRoot
            $problem.Level | Should -Be 'WARN'
            $problem.Message | Should -BeLike '*stock : la base démarre sur 5432, repos.yaml lui donne 5262*'
        }

        It 'signale <Why>' -ForEach @(
            @{ Why = 'un port hors de son décalage'; Ports = @{ front = 5240; back = 5245 }; Message = '*hors d''un bloc*' }
            @{ Why = 'un bloc non aligné'; Ports = @{ front = 5205 }; Message = '*hors d''un bloc*' }
            @{ Why = 'un port sous 5200'; Ports = @{ front = 5190 }; Message = '*hors d''un bloc*' }
            @{ Why = 'une brique inconnue'; Ports = @{ redis = 5213 }; Message = '*brique « redis » inconnue*' }
            @{ Why = 'des ports en scalaire'; Ports = 5200; Message = '*ports doit être une table*' }
            @{ Why = 'des ports en liste'; Ports = @(5200); Message = '*ports doit être une table*' }
            @{ Why = 'une table vide'; Ports = @{}; Message = '*ports doit être une table*' }
            @{ Why = 'un port non numérique'; Ports = @{ front = '52OO' }; Message = '*« 52OO » de front n''est pas un entier*' }
            @{ Why = 'un port en liste'; Ports = @{ front = @(5230) }; Message = '*« 5230 » de front n''est pas un entier*' }
            @{ Why = 'un port au-delà de 65535'; Ports = @{ front = 70000 }; Message = '*« 70000 » de front n''est pas un entier*' }
        ) {
            $config = @{ repos = @(@{ name = 'x'; ports = $Ports }) }
            (Test-PortRegistry -Config $config -Root $root).Message | Should -BeLike $Message
        }
    }
}

Describe 'Resolve-LaunchScript' {
    BeforeAll {
        $root = Join-Path $TestDrive 'services'
        foreach ($app in 'avec', 'local') {
            New-Item -ItemType Directory -Force (Join-Path $root $app 'scripts') | Out-Null
            Set-Content (Join-Path $root $app 'scripts' 'launch.ps1') ''
        }
        New-Item -ItemType Directory -Force (Join-Path $root 'sans') | Out-Null
        $config = @{ repos = @(
                @{ name = 'avec'; kind = 'app'; status = 'active'; fullPath = (Join-Path $root 'avec') }
                @{ name = 'sans'; kind = 'app'; status = 'active'; fullPath = (Join-Path $root 'sans') }
                @{ name = 'futur'; kind = 'app'; status = 'planned'; fullPath = (Join-Path $root 'futur') }
                @{ name = 'absent'; kind = 'app'; status = 'active'; fullPath = (Join-Path $root 'absent') }
                @{ name = 'services'; kind = 'root'; status = 'active'; fullPath = (Join-Path $root 'avec') }
            )
        }
    }

    It 'trouve le script d''une app de repos.yaml' {
        Resolve-LaunchScript -App 'avec' -Config $config -Root $root | Should -Be (Join-Path $root 'avec' 'scripts' 'launch.ps1')
    }

    It 'trouve le script d''un projet -Local, absent de repos.yaml' {
        Resolve-LaunchScript -App 'local' -Config $config -Root $root | Should -Be (Join-Path $root 'local' 'scripts' 'launch.ps1')
    }

    It 'refuse <App> : <Why>' -ForEach @(
        @{ App = 'futur'; Why = 'planned'; Message = '*planned*' }
        @{ App = 'absent'; Why = 'pas sur le disque'; Message = '*absent*' }
        @{ App = 'inconnu'; Why = 'ni dans repos.yaml ni sur le disque'; Message = '*absent*' }
        @{ App = 'sans'; Why = 'pas de scripts/launch.ps1'; Message = '*pas de scripts/launch.ps1*' }
        @{ App = '..\avec'; Why = 'nom invalide'; Message = '*pas un nom de projet*' }
        @{ App = 'services'; Why = 'la racine, qui n''a pas de lanceur d''app'; Message = '*type « root »*' }
    ) {
        { Resolve-LaunchScript -App $App -Config $config -Root $root } | Should -Throw $Message
    }
}

Describe 'Get-LibPackage' {
    BeforeAll {
        function New-Libs([string] $Release, [string] $NpmVersion = '0.2.0', [string] $CsprojVersion = '<Version>0.3.0-rc.1</Version>') {
            $root = Join-Path $TestDrive ([guid]::NewGuid())
            New-Item -ItemType Directory -Force (Join-Path $root 'node' 'ui'), (Join-Path $root 'dotnet' 'src' 'Hosting'), (Join-Path $root 'dotnet' 'src' 'Migrator') | Out-Null
            Set-Content (Join-Path $root 'dotnet' 'src' 'Migrator' 'Migrator.csproj') '<Project Sdk="Microsoft.NET.Sdk"><PropertyGroup><Version>0.1.0</Version></PropertyGroup></Project>'
            Set-Content (Join-Path $root 'dotnet' 'src' 'Migrator' 'Dockerfile') 'FROM scratch'
            Set-Content (Join-Path $root 'node' '.node-version') '24'
            Set-Content (Join-Path $root 'release.json') $Release
            Set-Content (Join-Path $root 'node' 'ui' 'package.json') "{ `"name`": `"@x/ui`", `"version`": `"$NpmVersion`" }"
            Set-Content (Join-Path $root 'dotnet' 'src' 'Hosting' 'Hosting.csproj') "<Project Sdk=`"Microsoft.NET.Sdk`"><PropertyGroup><IsPackable>true</IsPackable></PropertyGroup><PropertyGroup>$CsprojVersion</PropertyGroup></Project>"
            $root
        }
        $release = '{ "packages": { "ui": { "registry": "npm", "path": "node/ui" }, "hosting": { "registry": "nuget", "path": "dotnet/src/Hosting" } } }'
    }

    It 'lit un paquet npm et sa version dans package.json' {
        $pkg = Get-LibPackage -LibsPath (New-Libs $release) -Id 'ui'
        $pkg.Registry | Should -Be 'npm'
        $pkg.Version | Should -Be '0.2.0'
        $pkg.Tag | Should -Be 'ui-v0.2.0'
    }

    It 'lit un paquet NuGet et la <Version> de son .csproj, préversion comprise' {
        $pkg = Get-LibPackage -LibsPath (New-Libs $release) -Id 'hosting'
        $pkg.Path | Should -Be 'dotnet/src/Hosting'
        $pkg.Tag | Should -Be 'hosting-v0.3.0-rc.1'
    }

    It 'refuse un paquet absent de release.json, en citant les paquets connus' {
        { Get-LibPackage -LibsPath (New-Libs $release) -Id 'api' } | Should -Throw '*absent de release.json (connus : hosting, ui)*'
    }

    It 'refuse un libs sans release.json' {
        $root = Join-Path $TestDrive 'vide'
        New-Item -ItemType Directory -Force $root | Out-Null
        { Get-LibPackage -LibsPath $root -Id 'ui' } | Should -Throw '*release.json absent*'
    }

    It 'refuse un paquet npm hors de node/' {
        $bad = '{ "packages": { "ui": { "registry": "npm", "path": "dotnet/src/Hosting" } } }'
        { Get-LibPackage -LibsPath (New-Libs $bad) -Id 'ui' } | Should -Throw '*sous node/*'
    }

    It 'refuse un registre inconnu' {
        $bad = '{ "packages": { "ui": { "registry": "pypi", "path": "node/ui" } } }'
        { Get-LibPackage -LibsPath (New-Libs $bad) -Id 'ui' } | Should -Throw '*registre « pypi » inconnu*'
    }

    It 'lit une image GHCR, sa version dans le .csproj et son nom complet' {
        $ghcr = '{ "packages": { "migrator": { "registry": "ghcr", "path": "dotnet/src/Migrator", "image": "marblestudio-migrator" } } }'
        $pkg = Get-LibPackage -LibsPath (New-Libs $ghcr) -Id 'migrator' -Owner 'EtienneX'
        $pkg.Registry | Should -BeExactly 'ghcr'
        $pkg.Version | Should -BeExactly '0.1.0'
        $pkg.Tag | Should -BeExactly 'migrator-v0.1.0'
        $pkg.Image | Should -BeExactly 'ghcr.io/etiennex/marblestudio-migrator'
    }

    It 'ne donne pas d''image pour un paquet npm ou NuGet' {
        (Get-LibPackage -LibsPath (New-Libs $release) -Id 'hosting').Image | Should -BeNullOrEmpty
    }

    It 'refuse une image sans Dockerfile' {
        $root = New-Libs '{ "packages": { "migrator": { "registry": "ghcr", "path": "dotnet/src/Migrator", "image": "m" } } }'
        Remove-Item (Join-Path $root 'dotnet' 'src' 'Migrator' 'Dockerfile')
        { Get-LibPackage -LibsPath $root -Id 'migrator' -Owner 'o' } | Should -Throw '*Dockerfile absent*'
    }

    It 'refuse une image au nom invalide' {
        $bad = '{ "packages": { "migrator": { "registry": "ghcr", "path": "dotnet/src/Migrator", "image": "Bad_Name" } } }'
        { Get-LibPackage -LibsPath (New-Libs $bad) -Id 'migrator' -Owner 'o' } | Should -Throw '*« image » du paquet*'
    }

    It 'refuse une image sans propriétaire GitHub' {
        $ghcr = '{ "packages": { "migrator": { "registry": "ghcr", "path": "dotnet/src/Migrator", "image": "m" } } }'
        { Get-LibPackage -LibsPath (New-Libs $ghcr) -Id 'migrator' } | Should -Throw '*propriétaire GitHub*'
    }

    It 'refuse une image hors de dotnet/' {
        $bad = '{ "packages": { "migrator": { "registry": "ghcr", "path": "node/ui", "image": "m" } } }'
        { Get-LibPackage -LibsPath (New-Libs $bad) -Id 'migrator' -Owner 'o' } | Should -Throw '*une image vit sous dotnet/*'
    }

    It 'refuse un chemin <Path> (<Registry>)' -ForEach @(
        @{ Registry = 'npm'; Path = 'node/../node/ui' }
        @{ Registry = 'nuget'; Path = 'dotnet/../dotnet/src/Hosting' }
        @{ Registry = 'ghcr'; Path = 'dotnet/src/../src/Migrator' }
        @{ Registry = 'nuget'; Path = 'dotnet/..\..\outside' }
        @{ Registry = 'ghcr'; Path = 'dotnet\src\Migrator' }
    ) {
        $bad = (@{ packages = @{ p = @{ registry = $Registry; path = $Path; image = 'm' } } } | ConvertTo-Json -Depth 4)
        { Get-LibPackage -LibsPath (New-Libs $bad) -Id 'p' -Owner 'o' } | Should -Throw '*pas de segment ..*'
    }

    It 'refuse un paquet .NET sans .csproj ou avec plusieurs (<Registry>, <Count>)' -ForEach @(
        @{ Registry = 'nuget'; Path = 'dotnet/src/Hosting'; Count = 0 }
        @{ Registry = 'nuget'; Path = 'dotnet/src/Hosting'; Count = 2 }
        @{ Registry = 'ghcr'; Path = 'dotnet/src/Migrator'; Count = 0 }
        @{ Registry = 'ghcr'; Path = 'dotnet/src/Migrator'; Count = 2 }
    ) {
        $root = New-Libs (@{ packages = @{ p = @{ registry = $Registry; path = $Path; image = 'm' } } } | ConvertTo-Json -Depth 4)
        $dir = Join-Path $root $Path
        if ($Count -eq 0) { Get-ChildItem $dir -Filter '*.csproj' | Remove-Item }
        else { Set-Content (Join-Path $dir 'Other.csproj') '<Project />' }
        { Get-LibPackage -LibsPath $root -Id 'p' -Owner 'o' } | Should -Throw "*un seul .csproj attendu*($Count trouvé(s))*"
    }

    It 'signale le .csproj avant le Dockerfile, comme la CI' {
        $root = New-Libs '{ "packages": { "migrator": { "registry": "ghcr", "path": "dotnet/src/Migrator", "image": "m" } } }'
        $dir = Join-Path $root 'dotnet' 'src' 'Migrator'
        Remove-Item (Join-Path $dir 'Dockerfile')
        Set-Content (Join-Path $dir 'Other.csproj') '<Project />'
        { Get-LibPackage -LibsPath $root -Id 'migrator' } | Should -Throw '*un seul .csproj attendu*'
    }

    It 'refuse un Dockerfile dont la casse diffère' {
        $root = New-Libs '{ "packages": { "migrator": { "registry": "ghcr", "path": "dotnet/src/Migrator", "image": "m" } } }'
        $dir = Join-Path $root 'dotnet' 'src' 'Migrator'
        Remove-Item (Join-Path $dir 'Dockerfile')
        Set-Content (Join-Path $dir 'dockerfile') 'FROM scratch'
        { Get-LibPackage -LibsPath $root -Id 'migrator' -Owner 'o' } | Should -Throw '*Dockerfile absent*'
    }

    It 'refuse un nom d''image qui n''est pas du texte' {
        $bad = '{ "packages": { "migrator": { "registry": "ghcr", "path": "dotnet/src/Migrator", "image": ["abc"] } } }'
        { Get-LibPackage -LibsPath (New-Libs $bad) -Id 'migrator' -Owner 'o' } | Should -Throw '*« image » du paquet*'
    }

    It 'refuse un .csproj sans <Version>' {
        { Get-LibPackage -LibsPath (New-Libs $release -CsprojVersion '') -Id 'hosting' } | Should -Throw '*forme attendue*'
    }

    It 'refuse une version qui n''est pas semver' {
        { Get-LibPackage -LibsPath (New-Libs $release -NpmVersion '1.2') -Id 'ui' } | Should -Throw '*forme attendue*'
    }

    It 'refuse un registre dont la casse diffère, comme la CI' {
        $bad = '{ "packages": { "ui": { "registry": "NPM", "path": "node/ui" } } }'
        { Get-LibPackage -LibsPath (New-Libs $bad) -Id 'ui' } | Should -Throw '*registre « NPM » inconnu*'
    }

    It 'refuse une <Version> que la CI ne lirait pas (<Name>)' -ForEach @(
        @{ Name = 'avec un attribut'; Xml = '<Version Condition="true">0.3.0</Version>' }
        @{ Name = 'sur plusieurs lignes'; Xml = "<Version>`n0.3.0`n</Version>" }
    ) {
        { Get-LibPackage -LibsPath (New-Libs $release -CsprojVersion $Xml) -Id 'hosting' } | Should -Throw '*forme attendue*'
    }

    It 'refuse un paquet npm sans node/.node-version' {
        $root = New-Libs $release
        Remove-Item (Join-Path $root 'node' '.node-version')
        { Get-LibPackage -LibsPath $root -Id 'ui' } | Should -Throw '*node/.node-version absent*'
    }

    It 'refuse un identifiant que le tag ne permet pas, même déclaré' {
        $bad = '{ "packages": { "UI": { "registry": "npm", "path": "node/ui" } } }'
        { Get-LibPackage -LibsPath (New-Libs $bad) -Id 'UI' } | Should -Throw '*minuscules*'
    }

    It 'refuse un dossier de paquet introuvable' {
        $bad = '{ "packages": { "ui": { "registry": "npm", "path": "node/absent" } } }'
        { Get-LibPackage -LibsPath (New-Libs $bad) -Id 'ui' } | Should -Throw '*introuvable*'
    }
}

Describe 'New-DevSecretValue' {
    It 'tire une valeur base64url de la taille demandée, différente à chaque appel' {
        $a = [Net.NetworkCredential]::new('', (New-DevSecretValue)).Password
        $b = [Net.NetworkCredential]::new('', (New-DevSecretValue)).Password
        $a | Should -Match '^[A-Za-z0-9_-]{43}$'
        $a | Should -Not -Be $b
        [Net.NetworkCredential]::new('', (New-DevSecretValue -Bytes 64)).Password.Length | Should -Be 86
    }
}

Describe 'Set-DevSecret (sops factice)' {
    BeforeAll {
        # Un homelab jetable, et un sops factice natif en tête du PATH (un .cmd, comme un vrai
        # exécutable : il reçoit les octets de l'entrée standard, encodés par PowerShell). Il note ses
        # arguments et son entrée, puis imite sops : encrypt rend un fichier chiffré, set ajoute la clé.
        # ZZ_SOPS_FAIL le fait échouer ; ZZ_SOPS_PLAIN lui fait laisser la valeur en clair.
        $script:Bin = Join-Path $TestDrive 'bin'
        New-Item -ItemType Directory -Force $script:Bin | Out-Null
        Set-Content (Join-Path $script:Bin 'sops.cmd') "@`"$(Join-Path $PSHOME 'pwsh.exe')`" -NoProfile -File `"%~dp0sops-stub.ps1`" %*`r`n@exit /b %ERRORLEVEL%"
        Set-Content (Join-Path $script:Bin 'sops-stub.ps1') @'
$buffer = [IO.MemoryStream]::new()
[Console]::OpenStandardInput().CopyTo($buffer)
$stdin = [Text.UTF8Encoding]::new($false, $true).GetString($buffer.ToArray())
@{ args = @($args); stdin = $stdin; cwd = (Get-Location).Path } | ConvertTo-Json | Set-Content $env:ZZ_SOPS_LOG
if ($env:ZZ_SOPS_FAIL) { exit 2 }
$cipher = if ($env:ZZ_SOPS_PLAIN) { 'en-clair' } else { 'ENC[AES256_GCM,data:x]' }
if ($args[0] -eq 'encrypt') {
    "$(@(($stdin | ConvertFrom-Json -AsHashtable).Keys)[0]): $cipher"; 'sops:'; '    version: 3.13.3'
}
if ($args[0] -eq 'set') {
    $key = $args[3] -replace '[\[\]"]', ''
    $lines = @(Get-Content $args[2] | Where-Object { $_ -notmatch "^${key}:" })
    Set-Content $args[2] (@("${key}: $cipher") + $lines)
}
exit 0
'@
        $script:PathBefore = $env:PATH
        $env:PATH = $script:Bin + [IO.Path]::PathSeparator + $env:PATH
        function New-Homelab {
            $h = Join-Path $TestDrive "homelab-$([guid]::NewGuid())"
            New-Item -ItemType Directory -Force $h | Out-Null
            Set-Content (Join-Path $h '.sops.yaml') 'creation_rules: []'
            $env:ZZ_SOPS_LOG = Join-Path $h 'sops.json'
            $h
        }
        function Read-SopsLog([string] $Homelab) { Get-Content (Join-Path $Homelab 'sops.json') -Raw | ConvertFrom-Json }
        $script:Value = ConvertTo-SecureString 'valeur "factice" é' -AsPlainText -Force
    }
    AfterAll {
        $env:PATH = $script:PathBefore
        Remove-Item env:ZZ_SOPS_LOG, env:ZZ_SOPS_FAIL, env:ZZ_SOPS_PLAIN -ErrorAction SilentlyContinue
    }

    It 'crée le fichier par sops encrypt, la valeur passant par l''entrée standard seulement' {
        $h = New-Homelab
        $r = Set-DevSecret -App 'carnet' -Key 'Db__Password' -Value $script:Value -Homelab $h
        $r.Created | Should -BeTrue
        $log = Read-SopsLog $h
        @($log.args) | Should -Be @('encrypt', '--filename-override', 'secrets/dev/carnet.sops.yaml', '--input-type', 'json', '--output-type', 'yaml')
        ($log.stdin | ConvertFrom-Json -AsHashtable)['Db__Password'] | Should -Be 'valeur "factice" é'
        $log.cwd | Should -Be $h
        $file = Join-Path $h 'secrets' 'dev' 'carnet.sops.yaml'
        Get-Content $file -Raw | Should -Match '(?m)^sops:'
        Get-Content $file -Raw | Should -Not -Match 'factice'
    }

    It 'ajoute une clé à un fichier existant par sops set --value-stdin' {
        $h = New-Homelab
        $dir = New-Item -ItemType Directory -Force (Join-Path $h 'secrets' 'dev')
        Set-Content (Join-Path $dir 'carnet.sops.yaml') "Autre: ENC[x]`nsops:`n    version: 3.13.3"
        $r = Set-DevSecret -App 'carnet' -Key 'Db__Password' -Value $script:Value -Homelab $h
        $r.Created | Should -BeFalse
        $r.Replaced | Should -BeFalse
        $log = Read-SopsLog $h
        @($log.args)[0..2] | Should -Be @('set', '--value-stdin', 'secrets/dev/carnet.sops.yaml')
        # L'interpréteur de commandes du sops factice (.cmd) retire les guillemets : seuls les crochets et le nom exact restent sûrs.
        @($log.args)[3] | Should -MatchExactly '^\["?Db__Password"?\]$'
        $log.stdin | ConvertFrom-Json | Should -Be 'valeur "factice" é'
        Get-DevSecretKeys -File (Join-Path $dir 'carnet.sops.yaml') | Should -BeExactly @('Db__Password', 'Autre')
    }

    It 'refuse de remplacer une clé existante sans -Force, et la remplace avec' {
        $h = New-Homelab
        $dir = New-Item -ItemType Directory -Force (Join-Path $h 'secrets' 'dev')
        Set-Content (Join-Path $dir 'carnet.sops.yaml') "Db__Password: ENC[x]`nsops:`n    version: 3.13.3"
        { Set-DevSecret -App 'carnet' -Key 'Db__Password' -Value $script:Value -Homelab $h } | Should -Throw '*existe déjà*-Force*'
        Test-Path (Join-Path $h 'sops.json') | Should -BeFalse
        (Set-DevSecret -App 'carnet' -Key 'Db__Password' -Value $script:Value -Homelab $h -Force).Replaced | Should -BeTrue
    }

    It 'ne crée aucun fichier quand sops échoue' {
        $h = New-Homelab
        $env:ZZ_SOPS_FAIL = '1'
        try { { Set-DevSecret -App 'carnet' -Key 'K' -Value $script:Value -Homelab $h } | Should -Throw '*n''est pas créé*' }
        finally { Remove-Item env:ZZ_SOPS_FAIL }
        Test-Path (Join-Path $h 'secrets' 'dev' 'carnet.sops.yaml') | Should -BeFalse
    }

    It 'refuse un nom d''app, un nom de clé ou un homelab invalides, avant tout appel à sops' -TestCases @(
        @{ App = 'Carnet'; Key = 'K'; Message = '*nom d''app*' }
        @{ App = '../x'; Key = 'K'; Message = '*nom d''app*' }
        @{ App = 'carnet'; Key = '1K'; Message = '*variable d''environnement*' }
        @{ App = 'carnet'; Key = 'a-b'; Message = '*variable d''environnement*' }
        @{ App = 'carnet'; Key = 'sops'; Message = '*réservé*' }
        @{ App = 'carnet'; Key = "K`n"; Message = '*variable d''environnement*' }
        @{ App = 'carnet'; Key = 'Api_unencrypted'; Message = '*_unencrypted*' }
        @{ App = 'carnet'; Key = 'True'; Message = '*mot réservé de YAML*' }
    ) {
        $h = New-Homelab
        { Set-DevSecret -App $App -Key $Key -Value $script:Value -Homelab $h } | Should -Throw $Message
        Test-Path (Join-Path $h 'sops.json') | Should -BeFalse
    }

    It 'refuse une clé qui ne diffère d''une clé existante que par la casse, même avec -Force' {
        $h = New-Homelab
        $dir = New-Item -ItemType Directory -Force (Join-Path $h 'secrets' 'dev')
        Set-Content (Join-Path $dir 'carnet.sops.yaml') "Db__Password: ENC[x]`nsops:`n    version: 3.13.3"
        { Set-DevSecret -App 'carnet' -Key 'DB__PASSWORD' -Value $script:Value -Homelab $h -Force } | Should -Throw '*que par la casse*'
        Test-Path (Join-Path $h 'sops.json') | Should -BeFalse
    }

    It 'n''écrit rien quand sops laisse une valeur en clair, à la création comme à l''ajout' {
        $h = New-Homelab
        $env:ZZ_SOPS_PLAIN = '1'
        try {
            { Set-DevSecret -App 'carnet' -Key 'K' -Value $script:Value -Homelab $h } | Should -Throw '*en clair*n''est pas créé*'
            Test-Path (Join-Path $h 'secrets' 'dev' 'carnet.sops.yaml') | Should -BeFalse

            $file = Join-Path (New-Item -ItemType Directory -Force (Join-Path $h 'secrets' 'dev')) 'carnet.sops.yaml'
            Set-Content $file "Autre: ENC[x]`nsops:`n    version: 3.13.3"
            $before = Get-Content $file -Raw
            { Set-DevSecret -App 'carnet' -Key 'K' -Value $script:Value -Homelab $h } | Should -Throw '*en clair*remis comme avant*'
            Get-Content $file -Raw | Should -Be $before
        }
        finally { Remove-Item env:ZZ_SOPS_PLAIN }
    }

    It 'refuse un homelab sans .sops.yaml' {
        $h = New-Homelab
        Remove-Item (Join-Path $h '.sops.yaml')
        { Set-DevSecret -App 'carnet' -Key 'K' -Value $script:Value -Homelab $h } | Should -Throw '*.sops.yaml*'
    }

    It 'refuse une valeur vide' {
        $h = New-Homelab
        { Set-DevSecret -App 'carnet' -Key 'K' -Value ([securestring]::new()) -Homelab $h } | Should -Throw '*vide*'
    }

    It 'secret-new.ps1 écrit une valeur générée sans l''afficher, et secret-set.ps1 refuse une entrée redirigée' {
        # Les scripts copiés dans une racine jetable : leur homelab est le dossier voisin, jetable aussi.
        $svc = Join-Path $TestDrive "svc-$([guid]::NewGuid())"
        New-Item -ItemType Directory -Force (Join-Path $svc 'scripts' 'lib'), (Join-Path $svc 'homelab') | Out-Null
        foreach ($f in 'secret-new.ps1', 'secret-set.ps1') { Copy-Item (Join-Path $PSScriptRoot '..' $f) (Join-Path $svc 'scripts') }
        Copy-Item (Join-Path $PSScriptRoot 'Services.psm1') (Join-Path $svc 'scripts' 'lib')
        Set-Content (Join-Path $svc 'homelab' '.sops.yaml') 'creation_rules: []'
        $env:ZZ_SOPS_LOG = Join-Path $svc 'sops.json'

        $out = pwsh -NoProfile -File (Join-Path $svc 'scripts' 'secret-new.ps1') -App carnet -Key Db__Password -Generate *>&1 | Out-String
        $LASTEXITCODE | Should -Be 0
        $out | Should -Match 'Db__Password : valeur générée \(32 octets\), chiffrée dans homelab/secrets/dev/carnet\.sops\.yaml \(créé\)'
        $value = ((Get-Content $env:ZZ_SOPS_LOG -Raw | ConvertFrom-Json).stdin | ConvertFrom-Json -AsHashtable)['Db__Password']
        $value | Should -Match '^[A-Za-z0-9_-]{43}$'
        $out | Should -Not -Match ([regex]::Escape($value))

        $out = pwsh -NoProfile -File (Join-Path $svc 'scripts' 'secret-new.ps1') -App carnet -Key Db__Password -Generate *>&1 | Out-String
        $LASTEXITCODE | Should -Be 1
        $out | Should -Match 'existe déjà'

        $out = 'x' | pwsh -NoProfile -File (Join-Path $svc 'scripts' 'secret-set.ps1') -App carnet -Key Other *>&1 | Out-String
        $LASTEXITCODE | Should -Be 1
        $out | Should -Match 'au clavier'
    }

    It 'lit les noms de clés d''un fichier chiffré, guillemets compris, sans la section sops' {
        $f = Join-Path $TestDrive 'keys.sops.yaml'
        Set-Content $f "A_KEY: ENC[x]`nB__Key: ENC[y]`n'true': ENC[z]`n`"Off`": clair`n# commentaire: non`nsops:`n    age: []"
        Get-DevSecretKeys -File $f | Should -Be @('A_KEY', 'B__Key', 'true', 'Off')
        @(Get-DevSecretEntries -Lines (Get-Content $f) | Where-Object { -not $_.Encrypted }).Key | Should -Be @('Off')
        Get-DevSecretKeys -File (Join-Path $TestDrive 'absent.yaml') | Should -BeNullOrEmpty
    }
}

Describe 'Read-DevSecretValue' {
    BeforeAll {
        function New-Reader([string[]] $Answers) {
            $queue = [Collections.Generic.Queue[string]]::new([string[]] $Answers)
            { param($Prompt) $s = $queue.Dequeue(); if ($s) { ConvertTo-SecureString $s -AsPlainText -Force } else { [securestring]::new() } }.GetNewClosure()
        }
    }
    It 'rend la valeur saisie deux fois à l''identique' {
        $v = Read-DevSecretValue -Key 'K' -Reader (New-Reader 'abc é', 'abc é')
        [Net.NetworkCredential]::new('', $v).Password | Should -Be 'abc é'
    }
    It 'refuse deux saisies différentes, et une saisie vide' {
        { Read-DevSecretValue -Key 'K' -Reader (New-Reader 'abc', 'abd') } | Should -Throw '*diffèrent*'
        { Read-DevSecretValue -Key 'K' -Reader (New-Reader '', '') } | Should -Throw '*vide*'
    }
}

Describe 'Set-DevSecret avec le vrai sops' -Skip:(-not ((Get-Command sops -ErrorAction SilentlyContinue) -and (Get-Command age-keygen -ErrorAction SilentlyContinue))) {
    It 'chiffre une valeur générée, que sops exec-env rend à un processus, sans jamais l''afficher' {
        # Clé age jetable et homelab jetable : aucun vrai secret n'est touché.
        $root = Join-Path $TestDrive 'real'
        $h = Join-Path $root 'homelab'
        New-Item -ItemType Directory -Force $h | Out-Null
        $key = Join-Path $root 'test-age.txt'
        $recipient = ((age-keygen -pq=false -o $key 2>&1 | Out-String) -split '\s+' | Where-Object { $_ -like 'age1*' } | Select-Object -First 1)
        $recipient | Should -Match '^age1[0-9a-z]{58}$'
        Set-Content (Join-Path $h '.sops.yaml') "creation_rules:`n  - path_regex: secrets[/\\].*\.sops\.ya?ml$`n    key_groups:`n      - age:`n          - $recipient"
        $before = $env:SOPS_AGE_KEY_FILE
        $env:SOPS_AGE_KEY_FILE = $key
        try {
            Set-DevSecret -App 'demo' -Key 'ZZ_ONE' -Value (New-DevSecretValue) -Homelab $h | Out-Null
            Set-DevSecret -App 'demo' -Key 'ZZ_TWO' -Value (ConvertTo-SecureString 'deux é' -AsPlainText -Force) -Homelab $h | Out-Null
            $file = Join-Path $h 'secrets' 'dev' 'demo.sops.yaml'
            Get-DevSecretKeys -File $file | Should -Be @('ZZ_ONE', 'ZZ_TWO')
            (Get-Content $file -Raw) | Should -Not -Match 'deux'
            $files = @(Get-ChildItem $root -Recurse -File).Name | Sort-Object
            $files | Should -Be @('.sops.yaml', 'demo.sops.yaml', 'test-age.txt')
            $check = 'if ($env:ZZ_ONE -match ''^[A-Za-z0-9_-]{43}$'' -and $env:ZZ_TWO -eq (''deux'' + '' é'')) { ''ok'' } else { ''ko'' }'
            $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($check))
            $out = sops exec-env $file "pwsh -NoProfile -EncodedCommand $encoded" | Out-String
            $out.Trim() | Should -Be 'ok'
        }
        finally { if ($null -eq $before) { Remove-Item env:SOPS_AGE_KEY_FILE -ErrorAction SilentlyContinue } else { $env:SOPS_AGE_KEY_FILE = $before } }
    }
}
