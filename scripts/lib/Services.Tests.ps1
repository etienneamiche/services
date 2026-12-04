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
