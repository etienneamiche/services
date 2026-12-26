# session-info : au démarrage, rappelle la version du harness et signale ce qui manque.
@{
    Name     = 'session-info'
    Event    = 'SessionStart'
    Profiles = 'minimal', 'standard', 'strict'
    Kind     = 'info'
    Run      = {
        param($ctx)
        Import-Module (Join-Path $ctx.ProjectDir '.harness' 'hooks' 'HarnessVersion.psm1')
        $harness = Get-HarnessSource $ctx.ProjectDir
        $lines = @("Harness $($harness.Version ? $harness.Version : 'inconnue') (kind=$(Get-Value $ctx.Config 'kind' '?'), profil=$($ctx.Profile)).")

        # Dernière version publiée, que le doctor a mise en cache.
        $cache = $harness.Source ? (Get-LatestVersionCache $harness.Source) : ''
        if ($cache -and (Test-Path $cache)) {
            $latest = (Get-Content $cache -Raw | ConvertFrom-Json).version
            if ((Compare-HarnessVersion $harness.Version $latest) -eq 'late') {
                $lines += "Une version plus récente du harness existe ($latest) : la proposer à l'utilisateur (scripts/harness-sync.ps1)."
            }
        }
        if (-not (Test-Path (Join-Path $ctx.ProjectDir '.codegraph'))) {
            $lines += "Index codegraph absent : proposer à l'utilisateur de lancer 'codegraph init'."
        }
        @{ Decision = 'context'; Reason = $lines -join ' ' }
    }
}
