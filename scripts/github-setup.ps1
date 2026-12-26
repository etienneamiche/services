#Requires -Version 7.4
<#
.SYNOPSIS
    Pose les labels communs et le ruleset de `main`, et crée le GitHub Project unique de l'écosystème.

.DESCRIPTION
    Se relance sans risque : chaque étape vérifie l'état avant d'agir.
    - Labels : les six labels du cadrage sur chaque dépôt `status: active` de repos.yaml,
      créés ou remis au bon format. Les labels créés par défaut par GitHub sont retirés, seulement
      si aucune issue ni PR ne les utilise.
    - Ruleset : sur chaque dépôt actif et public de type harness, template ou libs, `main` exige une
      PR fusionnée en squash, aux statuts `checks` (la CI) et `auditor` (la revue) verts, refuse le force-push et la suppression, et personne ne contourne la
      règle. Il est créé, ou remis au bon format s'il a été modifié.
    - Project : « services », privé, avec un champ Status à cinq colonnes (Idée → Fait), et les dépôts
      actifs rattachés. Les colonnes ne sont réécrites que tant que le Project est vide : le faire
      plus tard effacerait le statut des cartes.
    Les automatismes du Project (issue fermée → Fait…) ne s'activent pas par l'API : le script
    rappelle à la fin ceux à activer dans l'interface web.

.EXAMPLE
    ./scripts/github-setup.ps1 -WhatIf     # ce qui serait fait, sans rien changer
    ./scripts/github-setup.ps1
#>
[CmdletBinding(SupportsShouldProcess)]
param()

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib' 'Services.psm1') -Force

# -WhatIf ne doit pas s'appliquer au chargement de powershell-yaml : il afficherait ses alias.
$whatIf = $WhatIfPreference
$WhatIfPreference = $false
Import-Module powershell-yaml -ErrorAction SilentlyContinue
$WhatIfPreference = $whatIf
$config = Read-ReposConfig
$owner = $config.owner
if (-not $owner) { throw 'owner vide dans repos.yaml.' }
$repos = @($config.repos | Where-Object { $_.status -eq 'active' })
$rows = [System.Collections.Generic.List[object]]::new()
function Add-Row([string] $target, [string] $state, [string] $detail = '') {
    $rows.Add([pscustomobject]@{ Cible = $target; Etat = $state; Detail = $detail })
}
# Une lecture gh qui échoue lève une erreur : une sortie vide ne doit jamais passer pour « rien trouvé »
# (un label serait supprimé alors qu'il sert, un second Project serait créé).
function Get-GhJson([string[]] $GhArgs) {
    $out = gh @GhArgs
    if ($LASTEXITCODE -ne 0) { throw "lecture impossible : gh $($GhArgs -join ' ')" }
    if ($out) { $out | ConvertFrom-Json }
}

$labels = [ordered]@{
    'feature'        = @{ Color = '1D76DB'; Description = 'Nouvelle fonctionnalité' }
    'bug'            = @{ Color = 'D73A4A'; Description = 'Quelque chose ne marche pas' }
    'harness-update' = @{ Color = '5319E7'; Description = 'Mise à jour ou évolution du harness' }
    'infra'          = @{ Color = '0E8A16'; Description = 'Infrastructure et déploiement' }
    'integration'    = @{ Color = 'FBCA04'; Description = "Mise aux normes d'un site existant (/integrate)" }
    'from-users'     = @{ Color = 'C2E0C6'; Description = 'Signalé par un utilisateur (feedback)' }
}
$githubDefaults = 'documentation', 'duplicate', 'enhancement', 'good first issue', 'help wanted', 'invalid', 'question', 'wontfix', 'accessibility'

$statuses = @(
    @{ name = 'Idée'; color = 'GRAY'; description = 'Notée, pas encore spécifiée (/idea)' }
    @{ name = 'Prêt'; color = 'BLUE'; description = 'Spécifiée, critères d''acceptation écrits (/spec)' }
    @{ name = 'En cours'; color = 'YELLOW'; description = 'En développement (/feature)' }
    @{ name = 'En revue'; color = 'PURPLE'; description = 'PR ouverte, revue auditor (/ship, /audit-pr)' }
    @{ name = 'Fait'; color = 'GREEN'; description = 'Fusionnée' }
)
$projectTitle = 'services'

# Aucune approbation requise : personne d'autre ne peut approuver, et auditor publie un simple commentaire.
# Aucun contournement : les agents utilisent le compte de l'utilisateur, ils en profiteraient aussi.
$rulesetKinds = 'harness', 'template', 'libs'
$rulesetName = 'main : PR obligatoire'
$prParameters = [ordered]@{
    required_approving_review_count   = 0
    dismiss_stale_reviews_on_push     = $false
    require_code_owner_review         = $false
    require_last_push_approval        = $false
    required_review_thread_resolution = $false
    allowed_merge_methods             = @('squash')
}
# Les statuts exigés sur le dernier commit de la PR. Un dépôt dont le harness ne les pose pas encore ne pourrait plus
# rien fusionner : le mettre à jour d'abord.
$requiredChecks = 'auditor', 'checks'
$ruleset = [ordered]@{
    name          = $rulesetName
    target        = 'branch'
    enforcement   = 'active'
    bypass_actors = @()
    # Le nom exact, pas ~DEFAULT_BRANCH : celui-ci vise develop sur un dépôt gitflow, et laisserait main libre.
    conditions    = @{ ref_name = @{ include = @('refs/heads/main'); exclude = @() } }
    rules         = @(
        @{ type = 'deletion' }
        @{ type = 'non_fast_forward' }
        @{ type = 'pull_request'; parameters = $prParameters }
        # Pas de branche à jour exigée : chaque fusion obligerait à refaire la CI et la revue des autres PR ouvertes.
        @{ type = 'required_status_checks'; parameters = [ordered]@{
                strict_required_status_checks_policy = $false
                required_status_checks               = @($requiredChecks | ForEach-Object { @{ context = $_ } })
            }
        }
    )
}
function Test-RulesetCurrent($have) {
    if ($have.target -cne $ruleset.target -or $have.enforcement -cne $ruleset.enforcement -or $have.bypass_actors) { return $false }
    # -cne : les refs Git sont sensibles à la casse. Une exclusion ajoutée retirerait toute la protection.
    foreach ($side in 'include', 'exclude') {
        if ((@($have.conditions.ref_name.$side) -join ',') -cne (@($ruleset.conditions.ref_name.$side) -join ',')) { return $false }
    }
    if ((@($have.rules.type | Sort-Object) -join ',') -ne (@($ruleset.rules.type | Sort-Object) -join ',')) { return $false }
    $current = ($have.rules | Where-Object type -eq 'pull_request').parameters
    if ($current.required_reviewers) { return $false }
    foreach ($key in $prParameters.Keys) {
        if ((@($current.$key) -join ',') -ne (@($prParameters[$key]) -join ',')) { return $false }
    }
    $checks = ($have.rules | Where-Object type -eq 'required_status_checks').parameters
    if ($checks.strict_required_status_checks_policy) { return $false }
    if ((@($checks.required_status_checks.context | Sort-Object) -join ',') -cne ($requiredChecks -join ',')) { return $false }
    $true
}

# 1. Labels, dépôt par dépôt.
foreach ($repo in $repos) {
    $full = "$owner/$($repo.name)"
    $existing = @{}
    try { foreach ($l in Get-GhJson 'label', 'list', '--repo', $full, '--limit', '200', '--json', 'name,color,description') { $existing[$l.name] = $l } }
    catch { Add-Row $full 'FAIL' 'lecture des labels impossible'; continue }

    foreach ($name in $labels.Keys) {
        $want = $labels[$name]
        $have = $existing[$name]
        if ($have -and $have.color -eq $want.Color.ToLower() -and $have.description -eq $want.Description) { continue }
        $verb = if ($have) { 'mis au format' } else { 'créé' }
        if ($PSCmdlet.ShouldProcess($full, "label $name ($verb)")) {
            gh label create $name --repo $full --color $want.Color --description $want.Description --force | Out-Null
            if ($LASTEXITCODE -eq 0) { Add-Row $full "label $verb" $name } else { Add-Row $full 'FAIL' "label $name" }
        }
    }

    foreach ($name in $githubDefaults | Where-Object { $existing.ContainsKey($_) }) {
        # Dans le doute, on garde le label : le supprimer le retire de toutes les issues et PR, sans retour possible.
        try {
            $used = @(Get-GhJson 'issue', 'list', '--repo', $full, '--label', $name, '--state', 'all', '--limit', '1', '--json', 'number').Count +
                    @(Get-GhJson 'pr', 'list', '--repo', $full, '--label', $name, '--state', 'all', '--limit', '1', '--json', 'number').Count
        }
        catch { Add-Row $full 'FAIL' "usage de $name illisible, label gardé"; continue }
        if ($used) { Add-Row $full 'label gardé' "$name (utilisé)"; continue }
        if ($PSCmdlet.ShouldProcess($full, "label $name (retiré, inutilisé)")) {
            gh label delete $name --repo $full --yes | Out-Null
            if ($LASTEXITCODE -eq 0) { Add-Row $full 'label retiré' $name } else { Add-Row $full 'FAIL' "retrait de $name" }
        }
    }
}

# 2. Le ruleset de main. Un dépôt privé n'y a pas droit sur GitHub Free.
foreach ($repo in $repos | Where-Object { $_.kind -in $rulesetKinds -and $_.visibility -eq 'public' }) {
    $full = "$owner/$($repo.name)"
    try {
        $found = Get-GhJson 'api', "repos/$full/rulesets" | Where-Object name -eq $rulesetName | Select-Object -First 1
        $have = if ($found) { Get-GhJson 'api', "repos/$full/rulesets/$($found.id)" }
    }
    catch { Add-Row $full 'FAIL' 'lecture des rulesets impossible'; continue }
    if ($have -and (Test-RulesetCurrent $have)) { continue }

    $verb, $method, $path = if ($have) { 'remis au format', 'PUT', "repos/$full/rulesets/$($have.id)" } else { 'créé', 'POST', "repos/$full/rulesets" }
    if ($PSCmdlet.ShouldProcess($full, "ruleset « $rulesetName » ($verb)")) {
        $ruleset | ConvertTo-Json -Depth 6 | gh api -X $method $path --input - | Out-Null
        if ($LASTEXITCODE -eq 0) { Add-Row $full "ruleset $verb" $rulesetName } else { Add-Row $full 'FAIL' "ruleset $rulesetName" }
    }
}

# 3. Le Project unique.
# --closed : un Project fermé est signalé, jamais recréé.
$project = (Get-GhJson 'project', 'list', '--owner', $owner, '--limit', '100', '--closed', '--format', 'json').projects | Where-Object title -eq $projectTitle | Select-Object -First 1
if ($project -and $project.closed) { throw "le Project « $projectTitle » (n° $($project.number)) est fermé : le rouvrir dans l'interface web, puis relancer." }
if (-not $project) {
    if ($PSCmdlet.ShouldProcess("$owner/$projectTitle", 'création du Project (privé)')) {
        $project = gh project create --owner $owner --title $projectTitle --format json | ConvertFrom-Json
        if ($LASTEXITCODE -ne 0 -or -not $project) { throw 'création du Project impossible.' }
        Add-Row "Project $projectTitle" 'créé' "n° $($project.number)"
    }
}
if ($project) {
    $n = $project.number
    $view = gh api graphql -f query='query($login: String!, $n: Int!) { user(login: $login) { projectV2(number: $n) {
        id public items(first: 1) { totalCount } repositories(first: 100) { nodes { name } }
        field(name: "Status") { ... on ProjectV2SingleSelectField { id options { name } } } } } }' -f login=$owner -F n=$n --jq '.data.user.projectV2' | ConvertFrom-Json
    if ($LASTEXITCODE -ne 0 -or -not $view.id) { throw "lecture du Project n° $n impossible." }

    if ($view.public -and $PSCmdlet.ShouldProcess("Project $projectTitle", 'passage en privé')) {
        gh project edit $n --owner $owner --visibility PRIVATE | Out-Null
        if ($LASTEXITCODE -eq 0) { Add-Row "Project $projectTitle" 'rendu privé' } else { Add-Row "Project $projectTitle" 'FAIL' 'passage en privé' }
    }

    # Les colonnes : réécrites seulement si elles diffèrent, et seulement sur un Project vide.
    $current = @($view.field.options.name) -join '|'
    $wanted = @($statuses.name) -join '|'
    if ($current -ne $wanted) {
        if ($view.items.totalCount -gt 0) {
            Add-Row "Project $projectTitle" 'WARN' "colonnes à revoir à la main ($current) : le Project a déjà des cartes"
        }
        elseif ($PSCmdlet.ShouldProcess("Project $projectTitle", "colonnes : $($wanted -replace '\|', ' → ')")) {
            $mutation = 'mutation($id: ID!, $options: [ProjectV2SingleSelectFieldOptionInput!]!) {
                updateProjectV2Field(input: { fieldId: $id, singleSelectOptions: $options }) { clientMutationId } }'
            $body = @{ query = $mutation; variables = @{ id = $view.field.id; options = $statuses } } | ConvertTo-Json -Depth 5
            $body | gh api graphql --input - | Out-Null
            if ($LASTEXITCODE -eq 0) { Add-Row "Project $projectTitle" 'colonnes posées' ($wanted -replace '\|', ' → ') }
            else { Add-Row "Project $projectTitle" 'FAIL' 'colonnes' }
        }
    }

    $linked = @($view.repositories.nodes.name)
    foreach ($repo in $repos | Where-Object { $linked -notcontains $_.name }) {
        if ($PSCmdlet.ShouldProcess("Project $projectTitle", "rattacher $($repo.name)")) {
            gh project link $n --owner $owner --repo "$owner/$($repo.name)" | Out-Null
            if ($LASTEXITCODE -eq 0) { Add-Row "Project $projectTitle" 'dépôt rattaché' $repo.name } else { Add-Row "Project $projectTitle" 'FAIL' "rattacher $($repo.name)" }
        }
    }
}

if ($rows.Count) { $rows | Format-Table -AutoSize | Out-Host } elseif (-not $WhatIfPreference) { Write-Host 'Rien à faire : labels, ruleset et Project sont déjà en place.' }
if ($project) {
    Write-Host "Project : n° $($project.number), https://github.com/users/$owner/projects/$($project.number)"
    Write-Host "À activer à la main (Project → Workflows) : « Item closed » et « Pull request merged » → Fait, « Item reopened » → En cours."
}
if ($rows | Where-Object Etat -eq 'FAIL') { exit 1 }
