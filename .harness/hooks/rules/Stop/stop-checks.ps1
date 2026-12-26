# stop-checks : à la fin d'un tour, une seule passe de vérifications sur les fichiers
# modifiés (format et typecheck déclarés par les modules, traces de debug oubliées).
# Bloquer l'arrêt renvoie l'agent au travail ; jamais deux fois de suite (stop_hook_active).
@{
    Name     = 'stop-checks'
    Event    = 'Stop'
    Profiles = 'standard', 'strict'
    Kind     = 'info'
    Run      = {
        param($ctx)
        if (Get-Value $ctx.Input 'stop_hook_active' $false) { return }

        $changed = @(git -C $ctx.ProjectDir status --porcelain --untracked-files=all 2>$null | ForEach-Object { $_.Substring(3) -replace '^.* -> ', '' })
        if (-not $changed) { return }
        $problems = [System.Collections.Generic.List[string]]::new()

        # Vérifications déclarées par les modules : .harness/modules/<nom>/module.json → stopChecks.
        # Un contrôle avec `roots` vise chaque dossier de la liste présent dans le projet
        # (frontend/ d'une app, node/ de libs) : `files` porte alors sur le chemin sous ce dossier,
        # et {root} est remplacé par son nom dans la commande.
        # Les modules dans l'ordre de leur nom, sur tout système : le client de l'API (react) se
        # régénère après le build du back (dotnet), qui réécrit openapi.json.
        foreach ($manifest in Get-ChildItem (Join-Path $ctx.ProjectDir '.harness' 'modules' '*' 'module.json') -ErrorAction SilentlyContinue | Sort-Object { $_.Directory.Name }) {
            $module = Get-Content $manifest.FullName -Raw | ConvertFrom-Json -AsHashtable
            foreach ($check in @(Get-Value $module 'stopChecks' @())) {
                $roots = @(Get-Value $check 'roots' @())
                $runs = if ($roots) {
                    foreach ($root in $roots) {
                        if (-not (Test-Path -LiteralPath (Join-Path $ctx.ProjectDir $root) -PathType Container)) { continue }
                        $prefix = "^$([regex]::Escape($root))/"
                        $under = @($changed | Where-Object { $_ -match $prefix } | ForEach-Object { $_ -replace $prefix, '' })
                        if ($under | Where-Object { $_ -match $check.files }) {
                            @{ Label = "$($check.name) ($root)"; Command = $check.command.Replace('{root}', $root) }
                        }
                    }
                } elseif ($changed | Where-Object { $_ -match $check.files }) {
                    @{ Label = $check.name; Command = $check.command }
                }
                foreach ($run in @($runs)) {
                    Push-Location $ctx.ProjectDir
                    try { $output = pwsh -NoProfile -Command $run.Command 2>&1 | Out-String; $ok = $LASTEXITCODE -eq 0 }
                    finally { Pop-Location }
                    if (-not $ok) { $problems.Add("$($run.Label) a échoué :`n$($output.Trim() | Select-Object -First 1)") }
                }
            }
        }

        # Traces de debug ajoutées (profil strict seulement : un Console.WriteLine peut être légitime).
        if ($ctx.Profile -eq 'strict') {
            $added = git -C $ctx.ProjectDir diff -U0 2>$null | Where-Object { $_ -match '^\+[^+]' }
            $debug = @(Get-Value $ctx.Config 'debugPatterns' @())
            $hits = @($added | Where-Object { Test-AnyMatch $_ $debug })
            if ($hits) { $problems.Add("traces de debug ajoutées :`n$(($hits | Select-Object -First 5) -join "`n")") }
        }

        if ($problems.Count -gt 0) {
            @{ Decision = 'block'; Reason = "vérifications de fin de tour en échec. Corriger avant de terminer :`n$($problems -join "`n`n")" }
        }
    }
}
