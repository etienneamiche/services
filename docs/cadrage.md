# Cadrage — écosystème `services`

*Version de travail du 2026-10-11. Rien n'est encore construit. Les points marqués ❓ attendent une réponse (§19).*

## 1. Objectif

Un seul point d'entrée, `services/`, pour **démarrer, intégrer, développer, tester, livrer, auditer et mettre à jour** tous les projets. Chaque projet suit les mêmes pratiques, et ses spécificités sont isolées.

**Contraintes retenues :**
- GitHub Free, compte personnel ;
- **les briques communes publiques** (`services`, `harness`, les templates, `libs`, `feedback`) ; **`homelab`, ce qui décrit l'infra et les apps sont privés**, avec leurs images ;
- Windows natif, **PowerShell 7** pour tous les scripts ;
- **un outil d'agent remplaçable** ([ADR 0004](adr/0004-independant-de-l-outil.md)) : tout le savoir vit dans les dépôts. Claude Code, en local, est l'outil de référence, et le seul dont les garde-fous sont branchés ;
- **les scripts plutôt que les MCP** (`gh`, `git`, `copier`…), avec **codegraph** comme exception assumée ;
- uniquement des branches simples : ni worktree, ni rebase interactif, ni manipulation Git complexe.

---

## 2. Les dépôts

| Dépôt | Visibilité | Rôle | Versionné par |
|---|---|---|---|
| `services` | Public | Dépôt racine : harness racine, scripts transverses, `repos.yaml`, ce document. **Aucun détail d'infra** : le harness racine pointe vers `homelab/docs/` | — |
| `homelab` | **Privé** | Infra as code (Ansible, OpenTofu, clusters, chart générique, secrets SOPS) et **doc homelab** (`docs/`, reprise de `homelab-doc/`) | — |
| `cockpit` | **Privé** | Tableau de bord et portail de l'écosystème : vue globale, PR, issues, annuaire, roadmap, CI, versions et suivi d'état (§12). Remplace `services-map` et Homepage | Tags `vX.Y.Z` sur `main`, par `/release` |
| `harness` | Public | Template Copier du harness : un cœur commun et des modules par techno. Porte aussi les workflows réutilisables et la configuration commune de Renovate | Tags semver sur `main` |
| `template-react` · `template-dotnet` · `template-python` | Public | Templates Copier des briques de code | Tags semver sur `main` |
| `template-game-multi` | Public | Template Copier d'un jeu multijoueur : serveur .NET SignalR (lobby, salles, état côté serveur) + client React (boucle de jeu, canvas) + contrats de messages partagés | Tags semver sur `main` |
| `libs` | Public | **Monorepo** des bibliothèques communes, publiées sur **nuget.org, npmjs et PyPI**. Contient aussi les thèmes et le *playground* de thèmes (§11) | Un tag par paquet sur `main` |
| `feedback` | Public | Service central de signalement de bugs et de demandes de features (§10) | Tags `vX.Y.Z` sur `main`, par `/release` |
| `project-ideas` | **Privé** | Les idées de projets : une liste centrale avec un statut, et une page par idée quand elle mûrit (§9 bis) | — (`main` seul) |
| `<app>` | **Privé** | **Une app = un dépôt monorepo** : front, back (s'il y en a un), `deploy/` et docs dans le même dépôt (§3) | Tags `vX.Y.Z` sur `main`, par `/release` ; git-cliff calcule la version depuis les commits |

**Règle : une app = un monorepo.** Le front, le back, la config de déploiement et la doc d'une app vivent ensemble, avec **une seule version** pour l'ensemble (doc 07 §5). On ne crée jamais un dépôt par couche (`factures-front`, `factures-api`…).

**`main` seul partout** ([ADR 0003](adr/0003-main-seul.md)) : une branche courte par issue, une PR fusionnée en squash, une version par tag. Pas de `develop`. `new-project.ps1` crée les dépôts ainsi, et `audit.ps1` signale un dépôt qui s'en écarte.

**Le harness, les templates et `libs` passent eux aussi par une PR et `/audit-pr`** : une modification s'y répercute dans tous les projets. Ces dépôts sont publics, donc la protection de branche GitHub est gratuite : un *ruleset*, posé par `scripts/github-setup.ps1`, y impose la PR sur `main`, en plus du hook `git-guard`. Il exige un squash, refuse le force-push et la suppression, et personne ne le contourne : les agents utilisent le compte de l'utilisateur. Il ne demande aucune approbation, mais exige deux statuts verts sur le dernier commit : `checks`, posé par la CI, et `auditor`, posé par `/audit-pr` ou `merge-pr.ps1` d'après le verdict publié. La PR de Renovate qui ne contient que des correctifs et des dépendances de dev est dispensée de revue : son workflow pose lui-même `auditor`, une fois la CI verte, puis la fusionne. Limite : ces statuts protègent d'un oubli, pas d'un compte qui en poserait un à la main.

⚠️ **`homelab` est privé**, donc sans protection de branche sur GitHub Free. Or fusionner dans `homelab` = déployer. Le garde-fou repose donc sur `git-guard` (§6), via le harness de type `infra` installé dans `homelab` avant H1, et sur la discipline. GitHub Pro reste une option plus tard.

⚠️ **Les apps sont privées aussi** (2026-12-02), dépôts et images. Elles ont donc la même limite que `homelab` : pas de *ruleset*, pas de *push protection* gratuite (§17), et 2 000 minutes d'Actions par mois, partagées entre les dépôts privés. Le harness et la revue `auditor` les protègent. Le cluster tire leurs images de GHCR avec un jeton en lecture, chiffré par SOPS dans `homelab`.

### `services` ne versionne que lui-même

Les autres dépôts sont clonés **à l'intérieur** de `services/`, et un `.gitignore` en liste blanche les rend invisibles : on ignore tout, puis on ré-autorise uniquement le harness racine. Un commit dans `services` ne voit jamais les sous-dépôts.

```gitignore
/*
!/.gitignore
!/STARTUP.md
!/AGENTS.md
!/CLAUDE.md
!/ARCHITECTURE.md
!/.copier-answers.harness.yml
!/.gitleaks.toml
!/.github/
!/.claude/
!/.harness/
!/scripts/
!/docs/
!/repos.yaml
```

`repos.yaml` est la source de vérité de l'écosystème, lue par tous les scripts :

```yaml
owner: <compte>
repos:
  - { name: homelab, kind: infra, private: true }
  - { name: harness, kind: harness }
  - { name: libs, kind: libs }
  - name: factures
    kind: app
    archi: { frontend: react, backend: dotnet, postgres: true, auth: oidc }
    theme: app
  - name: quiz-party
    kind: game
    archi: { template: game-multi }
```

---

## 3. Composer un projet : templates et harness

Toutes les archis se fabriquent **par composition, dans un seul dépôt**. Copier applique plusieurs templates au même monorepo, chacun avec son propre fichier de réponses, donc sa propre version :

```
<app>/                             ← UN dépôt GitHub, UNE version (tag vX.Y.Z)
├── .copier-answers.harness.yml    ← version du harness
├── frontend/                      ← template-react        (absent si l'app n'a pas de front)
├── backend/                       ← template-dotnet ou template-python (absent si pas de back)
├── deploy/                        ← values.yaml : les réglages de l'app, pour le chart générique que `homelab` héberge
├── docs/
└── …
```

| Archi | Briques |
|---|---|
| React seul | harness + react |
| .NET + React | harness + react + dotnet ; le front reçoit `api: openapi` |
| .NET + React + BDD | harness + react + dotnet, `postgres: true` |
| … + auth | toute archi qui a un back, `auth: oidc` (ou `forward-auth`) ; avec un front et `oidc`, `google: true` en option |
| Python + React | harness + react + python |
| .NET seul | harness + dotnet |
| .NET + BDD | harness + dotnet, `postgres: true` |
| Jeu solo | harness + react, `kind: game`, avec son propre thème |
| Jeu multijoueur | harness + **template-game-multi** |

L'auth et la base sont des **options** des templates, pas des templates à part : une ligne du tableau n'est qu'une combinaison de briques et d'options. Le jeu multijoueur est l'exception : client et serveur partagent leurs contrats de messages, donc ils vivent dans un même template.

**Pourquoi Copier.** Une nouvelle version d'un template s'applique par `copier update`, en *merge* à trois voies, sur un projet qui a divergé. La version installée est lue dans le fichier de réponses.

- **Fichiers du template** (régénérés à chaque mise à jour) : `.harness/**`, `.claude/agents/**`, `.claude/skills/**`, les hooks, les workflows CI.
- **Fichiers du projet** (créés une fois, jamais écrasés) : `AGENTS.md`, `ARCHITECTURE.md`, `ROADMAP.md`, `docs/**`, le code métier.

### Assembler les briques : `new-project.ps1`

Copier ne compose pas plusieurs templates de lui-même. C'est `new-project.ps1` qui assemble un projet.

- **L'archi se décrit une seule fois**, dans le bloc `archi` de `repos.yaml` : `frontend` (`react` · `none`), `backend` (`dotnet` · `python` · `none`), `postgres`, `auth`, `google`. Tout le reste en est déduit. Le thème d'une app avec un front se choisit à côté, par `theme:` (§11).
- **`new-project.ps1` porte la liste des archis acceptées** (le tableau ci-dessus), rangée dans le module commun `scripts/lib/Services.psm1` pour ses tests. Il refuse une combinaison absente de la liste, puis lance un `copier copy` pour le harness et un par template, dans son dossier (`frontend/`, `backend/`). Il passe les réponses déduites par `--data`, donc on ne répond jamais deux fois à la même question.
- **Le harness ne connaît que ses `modules`.** `new-project.ps1` les déduit de `archi` (`frontend: react` → `react`, `backend: dotnet` → `dotnet`…). Le harness ne lit pas `archi`.
- **Les briques se parlent par des questions de liaison** de chaque template : `has_frontend`, `has_backend`, `api` (`openapi` · `none`), `postgres`, `auth`, `google`, les ports. Par exemple, front + back donne `api: openapi` et un client généré côté React, et front seul donne `api: none`. `new-project.ps1` les passe par `--data`. Depuis template-react et template-dotnet v0.4.0, elles sont enregistrées dans le fichier de réponses, jamais cachées (`when: false`) : Copier rendrait sinon les deux versions de sa fusion avec leurs valeurs par défaut.
- **L'auth se choisit à la création**, par `-Auth forward-auth|oidc` (et `-Google`), pour une archi qui a un back : l'utilisateur et ses permissions viennent de l'API. Le front et le back reçoivent la même valeur. En local, l'API connecte un utilisateur fictif, sans Authelia. Ces deux modes sont pour une app privée : Authelia n'est pas joignable d'Internet. `-Google` ne fonctionne pas avec elle : la connexion Google d'une app publique est prévue dans son back, et reste à écrire. `update-project.ps1` refuse un projet dont `repos.yaml` et les briques n'ont pas la même auth.
- **Chaque fichier a un seul propriétaire.** Un template n'écrit que dans son dossier. Les fichiers communs à la racine (`scripts/launch.ps1`, `scripts/db.ps1`, CI, `.gitignore`) viennent du harness, qui les construit à partir des `module.json` des modules présents. Postgres est une option de `template-dotnet` : son `compose.yaml` vit dans `backend/`, avec le migrateur commun (ADR 0002), et le `scripts/db.ps1` du harness démarre et migre la base au lancement.
- **Les ports locaux viennent d'un registre**, la clé `ports` de chaque app dans `repos.yaml`. Chaque app reçoit un bloc de 10 ports à partir de 5200 : `front` au premier, `back` au deuxième, `db` (le Postgres de Docker) au troisième, le reste en réserve. `new-project.ps1` prend le premier bloc libre, en comptant les projets `-Local` présents sur le disque, et passe ses ports aux templates. Ni l'utilisateur ni un agent ne choisissent un port. Le doctor racine signale un port pris deux fois, un bloc mal formé, ou un front, un back ou une base qui ne démarre pas sur son port. Les domaines et l'exposition d'une app déployée sont dans le dépôt privé `homelab` (tableau « Apps » de `docs/adressage.md`) ; la page d'état locale réunit les deux.
- **Un projet se met à jour par `update-project.ps1`** : `copier update` du harness, puis de chaque brique, au dernier tag, avec les réponses de liaison repassées depuis `archi`, `theme` et `ports` de `repos.yaml`. Le harness passe en premier, car son `copier update` refuse un dépôt dont un dossier a changé. Les changements restent non commités, pour la relecture et la PR de l'app. Limite : l'ancien rendu de la fusion de Copier ne lit que le fichier de réponses. Une brique créée avant v0.4.0 de son template n'y a pas ses réponses de liaison, et sa fusion partirait de leurs valeurs par défaut. Le script refuse donc tout le projet dès qu'une brique a une réponse de liaison non enregistrée ; le README de chaque template dit comment les insérer à la main avant la première mise à jour.
- **Une brique s'ajoute après coup** : `new-project.ps1 -Name <app> -Add react|dotnet [-Postgres] [-Google]` met à jour les `modules` du harness et les réponses de liaison de la brique présente (`copier update --data`, même version), applique le nouveau template dans son dossier, au port de son bloc, régénère le client de l'API quand le projet a un front et un back, et met à jour le bloc `archi` et les `ports` de `repos.yaml`. Passer de « .NET seul » à « .NET + React » ne crée pas de nouveau projet. Les briques présentes doivent être à leur dernier tag (`update-project.ps1` d'abord), et rien n'est commité. Un front ajouté reprend l'auth du back ; un back ajouté n'en a pas. Ajouter la seule base à un back existant est refusé : `Program.cs` et `appsettings*.json`, que l'app modifie, ne sont jamais réécrits par une mise à jour de `template-dotnet`.
- **Chaque archi de la liste est testée** : générée, lancée, et validée par le doctor (critères des phases 5, 6 et 13 ; « Python + React » à sa sortie de réserve, voir la roadmap ; puis par la CI de `harness`, à chaque PR).

---

## 4. Contenu du harness, dans un projet

```
<app>/
├── CLAUDE.md                 → une seule ligne : @AGENTS.md (AGENTS.md serait aussi lu sans lui)
├── AGENTS.md                 → spécificités du projet + imports :
│                               @.harness/conventions/core.md, qui importe celles des modules
├── ARCHITECTURE.md           → au projet
├── ROADMAP.md                → au projet. Versions et liens vers les issues
├── docs/                     → doc du projet (SPEC.md, décisions…)
├── .codegraph/               → index codegraph (ignoré par Git)
├── .harness/
│   ├── conventions/*.md      → conventions communes
│   ├── modules/<techno>/     → conventions et réglages de chaque techno (selon l'archi)
│   ├── hooks/*.ps1           → un dispatcher par événement (§6)
│   ├── structural.txt        → liste des « blocs structurels » (§8.3)
│   └── manifest.json         → empreinte SHA-256 des fichiers du harness
├── .claude/
│   ├── settings.json         → hooks, permissions, modèle, env, plugins (ponytail…),
│   │                           claudeMdExcludes (instructions de la racine services)
│   ├── agents/*.md           → subagents à modèle imposé (§5)
│   └── skills/*/SKILL.md     → les workflows (§7)
├── scripts/                  → launch.ps1, db.ps1 (harness) ; test.ps1, lint.ps1, build.ps1 (au projet, facultatifs)
└── .github/
    ├── workflows/            → appels aux workflows réutilisables de harness@vX :
    │                           images.yml (images au tag), packages.yml (Renovate),
    │                           checks.yml (contrôles de chaque PR)
    ├── ISSUE_TEMPLATE/       → feature, bug
    └── pull_request_template.md
```

Une mise à jour du harness ne réécrit pas `AGENTS.md`, donc jamais de conflit sur les spécificités du projet. Seule une migration (`_migrations` de Copier) peut y corriger un chemin que le harness a renommé. Les workflows réutilisables et la configuration de Renovate vivent dans `harness` : monter de version le harness fait aussi monter la CI. Un dépôt qui doit ajuster Renovate ajoute son propre `renovate.json`.

Le **harness racine** de `services/` est généré par le même dépôt `harness`, avec `kind: root`.

**Les instructions de la racine ne fuient pas dans les projets.** Claude Code charge les `CLAUDE.md` des dossiers parents. Une session ouverte dans `services/<app>/` lirait donc les instructions d'infra de la racine. Le `settings.json` de chaque projet les exclut avec `claudeMdExcludes: ["**/services/CLAUDE.md", "**/services/AGENTS.md"]`. Le dossier racine doit donc s'appeler `services`.

**Les plugins** sont présents dans chaque projet : **ponytail**, les LSP selon la techno (`csharp-lsp`, `typescript-lsp`, `pyright-lsp`), [dotnet/skills](https://github.com/dotnet/skills) pour .NET, et le skill shadcn pour React. Les déclarer dans `settings.json` ne suffit pas à les installer : ils sont installés **par script**, avec `claude plugin install <plugin> --scope project`. C'est le rôle de `new-project.ps1`, de `pull-all.ps1` sur un nouveau poste, et de `harness-doctor -Fix`.

---

## 5. Modèles et subagents

| Subagent | Modèle | Usage |
|---|---|---|
| (session principale) | **opus** | Conversation, orchestration |
| `dev` | **opus** | Implémentation |
| `architect` | **opus** | Spécification, conception d'architecture, roadmap |
| `auditor` | **opus** | Audit, analyse d'intégration, et **revue complète obligatoire avant chaque fusion** (§7) |
| `explorer` | **haiku** | Explorer le code (codegraph d'abord) et rapporter ce qui a été trouvé à la session principale |
| `linter` | **haiku** | Nettoyer le lint : lancer les formateurs et linters du projet, corriger les avertissements restants |
| `git-ops` | **haiku** | Messages de commit, commits, push, PR, changelog, labels, issues |
| `reviewer` | **haiku** | Revue d'un diff |
| `cartographer` | **haiku** | Résumer l'architecture existante d'un projet ou de l'écosystème (`ARCHITECTURE.md`, catalogue) |
| impeccable (4 agents, `inherit`) | → opus | Autorisés, puisque la session est en Opus |

**La règle :** Opus conçoit et écrit le code. Haiku fait tout ce qui est mécanique ou de la lecture : explorer, nettoyer, écrire un message, relire un diff, résumer. Sonnet n'a pas de rôle attitré.

L'agent intégré `Explore` n'est pas sur la liste blanche de `model-guard` : c'est `explorer` qui le remplace, avec son modèle imposé.

### L'architecte connaît tout l'écosystème

L'agent `architect` du harness racine ne lit pas tous les dépôts à chaque fois. Il s'appuie sur un **catalogue** tenu à jour automatiquement :

```
services/docs/catalog/
├── catalog.json        ← GÉNÉRÉ par build-catalog.ps1, non versionné :
│                          · templates : options (lues dans leurs copier.yml), versions (tags)
│                          · libs : paquets et versions publiées
│                          · plateforme : clusters et leurs briques ; expositions, modes d'auth
│                            et réglages du chart commun (lus dans homelab)
│                          · budget : mémoire de chaque cluster, prise et libre
│                          · apps existantes : archi, cluster, exposition (repos.yaml)
├── CAPABILITIES.md     ← GÉNÉRÉ, non versionné : la même chose, lisible
└── rules.md            ← écrit à la main : règles d'affectation (ex. « une app ne va
                           sur le VPS que si elle doit survivre à une coupure de la maison »)
```

Les décisions d'architecture de l'écosystème sont à part, dans `services/docs/adr/` (une par fichier, numérotées).

`build-catalog.ps1` est relancé par `pull-all.ps1`, et se lance à la main après une release. Il lit les dépôts clonés, sans réseau : l'architecte raisonne sur l'état de Git, pas sur un souvenir. Une source illisible est signalée en tête de `CAPABILITIES.md`, et la mémoire libre n'est donnée que si tout son calcul est lisible. **Les deux fichiers générés ne sont pas versionnés** : ils décrivent le homelab, privé, et `services` est public.

**Filet de sécurité : `CLAUDE_CODE_SUBAGENT_MODEL=haiku`.** Cette variable, posée dans `settings.json` → `env`, ne s'applique qu'aux agents **sans modèle déclaré**, comme `general-purpose`. Elle n'écrase ni un modèle déclaré ni `inherit`.

**Attention :** un paramètre `model` passé lors de l'appel d'un agent écrase son modèle déclaré. C'est ce que bloque `model-guard`. *(Vérifié pendant le spike : [`spike-claude-code.md`](spike-claude-code.md).)*

---

## 6. Les hooks (PowerShell)

**Architecture**, validée par le spike ([`spike-claude-code.md`](spike-claude-code.md)) :
- **Un point d'entrée unique** (`.harness/hooks/dispatch.ps1 <Événement>`), qui enchaîne les règles dans un seul processus, pour deux raisons :
  - lancer `pwsh` coûte ~220 ms à chaque déclenchement ;
  - les hooks d'un même événement tournent **en parallèle**, et leurs écritures partagées se corrompent.
- **Une règle par fichier, rangée par événement** (`rules/PreToolUse/git-guard.ps1`…). Le dispatcher ne charge que les règles de l'événement en cours, et découvre aussi celles des modules (`.harness/modules/<nom>/rules/<Événement>/`).
- **Des matchers ciblés**, pour ne payer que là où une règle s'applique :
  - `PreToolUse` sur `Agent|Bash|PowerShell|Edit|Write` ;
  - `PostToolUse` sur `Edit|Write` seulement ;
  - **rien sur `Read`**, l'outil le plus appelé : ses accès aux secrets sont bloqués nativement par `permissions.deny` ;
  - rien non plus sur `Glob`, `Grep` ou codegraph.
- **Latence mesurée (v0.1)** : ~390 ms par déclenchement, dont ~220 ms de démarrage de `pwsh`. Si la gêne est réelle à l'usage, le dispatcher sera compilé en exécutable .NET natif (AOT).
- **Entrée et sortie en UTF-8 forcé** dans chaque hook, sinon les accents du JSON sont corrompus.
- **Un refus** se fait par un JSON `permissionDecision: "deny"` avec sa raison, et le code de sortie 0.
- **L'appelant se reconnaît** à `agent_type` et `agent_id`, absents dans la session principale.
- **Profils** `minimal | standard | strict`, choisis par `HARNESS_HOOK_PROFILE`. On peut couper une règle précise avec `HARNESS_DISABLED_HOOKS`.
- **Les gardes de sécurité échouent fermé** (erreur = refus). **Les hooks d'information échouent ouvert.**

| Règle | Événement | Effet | Origine |
|---|---|---|---|
| `model-guard` | `PreToolUse` sur `Agent` | **Refuse** tout `subagent_type` hors liste blanche (y compris `general-purpose`), et **tout appel qui contient un paramètre `model`**, puisqu'il écraserait le modèle de l'agent | maison |
| `git-guard` | `PreToolUse` sur `Bash`/`PowerShell` | Refuse `git commit`, `git push`, `gh pr *`, `gh issue create` et `gh release` **hors du subagent `git-ops`**. Refuse aussi `git worktree`, `rebase -i`, `push --force`, `--no-verify`, le push direct sur `main`/`develop`, la fusion d'une PR `homelab`, et un message de commit sans `(#n)`. **Refuse tout `gh pr merge` : une PR se fusionne par `.harness/tools/merge-pr.ps1`, qui exige une revue `auditor` approuvée sur son dernier commit** (§7) | maison + ECC |
| `destructive-guard` | `PreToolUse` sur `Bash`/`PowerShell` | Au premier essai de `rm -rf`, `git reset --hard`, `tofu destroy`, `kubectl delete` ou `DROP TABLE` : refus. L'agent doit lister ce qui sera touché, donner un plan de retour arrière et citer ta demande. Le second essai passe | ECC |
| `config-protection` | `PreToolUse` sur `Edit`/`Write` | Bloque la modification des configs de lint et de format, de `.harness/**`, `.claude/settings.json`, `.github/workflows/**` et `.sops.yaml`. On les change par `/upstream` | ECC, étendu |
| `secret-guard` | `PreToolUse` + `UserPromptSubmit` | Refuse `sops -d` vers la sortie standard et la lecture de `.env`, `*.key`, `*.pem` et des clés age. Détecte les jetons collés dans un prompt. Détail des 7 couches : §17 | maison + ECC |
| `doc-sprawl` | `PreToolUse` sur `Write` | Avertit quand un agent crée un `.md` hors de `docs/` et des fichiers connus | ECC |
| `structural-watch` | `PostToolUse` sur `Edit`/`Write` | Fichier listé dans `structural.txt` → « bloc structurel modifié, proposer `/upstream` » | maison |
| `stop-checks` | `Stop` | Une seule passe de format et de typecheck sur les fichiers modifiés pendant le tour, plus une recherche de traces de debug oubliées | ECC |
| `session-info` | `SessionStart` | Affiche la version du harness, prévient si elle est en retard, et signale un index codegraph absent | maison |
| (permissions) | `settings.json` | `deny` sur `EnterWorktree` | maison |

Nos hooks cohabitent sans erreur avec le hook global de codegraph et ceux de ponytail. Leurs latences s'additionnent.

---

## 7. Flux de travail

**Un seul GitHub Project** pour tout l'écosystème : « services » (n° 1, privé), auquel chaque dépôt actif est rattaché. `scripts/github-setup.ps1` le crée et pose les labels.

- Labels de type, les mêmes sur chaque dépôt : `feature`, `bug`, `harness-update`, `infra`, `integration`, `from-users`. Les labels créés par défaut par GitHub sont retirés, s'ils ne servent à rien.
- Colonnes : `Idée` → `Prêt` → `En cours` → `En revue` → `Fait`.
- Les issues sont ajoutées au board par les skills (`gh project item-add`). Une issue créée à la main, depuis le web, n'y arrive pas toute seule.
- Les automatismes du Project (issue fermée ou PR fusionnée → `Fait`, issue rouverte → `En cours`) s'activent dans l'interface web : l'API ne le permet pas. Aucun skill ne passe une carte en `Fait` : sans ces automatismes, elle reste en `En revue` après la fusion, et seul `board.ps1`, lancé par `git-ops`, l'y place.
- Les **milestones GitHub** correspondent aux versions de `ROADMAP.md`.

### Skills de projet (écrits maison, courts, sans Superpowers)

| Skill | Ce qu'il fait | Modèle |
|---|---|---|
| `/idea` | Idéation guidée. Produit une issue `feature` dans `Idée` | opus |
| `/spec <n>` | Critères d'acceptation, impacts, plan. Passe l'issue en `Prêt` | opus (`architect`) |
| `/feature <n>` | Crée `feature/<n>-<slug>` depuis `main`, implémente et teste | `dev` + `git-ops` |
| `/ship` | Commit `feat(scope): … (#n)`, push, PR `Closes #n` | `git-ops` |
| `/review` | Revue rapide du diff en cours, pendant le développement | `reviewer` (haiku) |
| `/audit-pr` | **Revue complète avant fusion** (voir ci-dessous). Obligatoire : sans elle, la fusion est refusée | `auditor` (opus) |
| `/release` | `release/x.y.z`, changelog (git-cliff), fusion, tag, PR de version dans `homelab` | `git-ops` |
| `/upstream` | Remonte un bloc structurel vers son template (§8.3) | `dev` + `git-ops` |
| `/audit` | Audit du projet | `auditor` |
| `/lint` | Nettoie le lint du projet | `linter` |
| `/retro` | Ce qui a gêné l'agent devient une règle de `AGENTS.md` ou une issue `harness-update` | opus |
| `/doctor` | Lance le doctor du projet (`.harness/tools/doctor.ps1`) et explique les écarts. À la racine, c'est `harness-doctor.ps1` pour tout l'écosystème | opus |
| `/help-harness` | L'expert du harness : hooks, modules, versions, mises à jour. Pour un doctor en échec, c'est `/doctor`. Existe aussi à la racine | opus |

### La revue avant fusion : `/audit-pr`

**Deux niveaux de revue.** Pendant le développement, `reviewer` (Haiku) relit vite chaque diff. **Avant toute fusion**, `auditor` (Opus) fait une revue complète de la PR.

**Ce que couvre la revue complète :**
- **la PR entière**, et pas seulement le dernier diff : correction, cas limites, gestion des erreurs ;
- **la sécurité** : entrées, auth, secrets, dépendances ajoutées ;
- **les migrations de base**, et leur compatibilité avec la version précédente (doc 07 §6) ;
- **le respect des conventions** du projet et de `ARCHITECTURE.md` ;
- **les tests** : présents, pertinents, verts ;
- **l'issue liée** : les critères d'acceptation sont-ils remplis ?

**Le résultat** est publié en commentaire sur la PR : verdict (`approuvée` ou `changements demandés`), constats classés par gravité, et le SHA du commit relu. Un marqueur invisible (`<!-- auditor: sha=<sha> verdict=approve -->`) permet aux scripts de le lire.

**La règle est bloquante, pas déclarative.** `git-guard` refuse tout `gh pr merge`. Une PR se fusionne par `.harness/tools/merge-pr.ps1`, qui refuse tant que le dernier commit de la PR n'a pas de verdict `approve` de `auditor`, puis fusionne ce commit et lui seul. Un commit poussé après la revue invalide l'approbation : il faut relancer `/audit-pr`. Retoucher la description de la PR ne l'invalide pas.

**Le circuit d'une feature :** `/feature` → `/review` (autant de fois que nécessaire) → `/ship` (PR) → **`/audit-pr`** → corrections éventuelles et nouvel `/audit-pr` → fusion par `git-ops`.

**Les PR fusionnées par toi**, celles de `homelab` en particulier, passent aussi par `/audit-pr` avant que je te demande de fusionner.

### Skills racine (`services/`)

| Skill | Ce qu'il fait |
|---|---|
| `/project-idea` | Noter une idée de projet en une phrase, ou lui créer sa page (§9 bis) |
| `/start-project` | Démarrer un projet de bout en bout (§9), éventuellement à partir d'une idée de `project-ideas` |
| `/evolve <besoin>` | Faire évoluer l'écosystème pour un besoin nouveau (§16) |
| `/doctor` | Lancer `harness-doctor.ps1` et expliquer les écarts (§18) |
| `/help-harness` | Expliquer le fonctionnement du système : harness, hooks, modules, versions, mises à jour. Pour un doctor en échec, c'est `/doctor` |
| `/integrate <dépôt>` | Mettre un site existant aux normes (§13) |
| `/homelab <question>` | Répondre sur l'infra, le réseau, la roadmap et les problèmes du homelab, à partir de `homelab/docs` et, à partir de la phase 11, de l'état réel (`kubectl`, `argocd`) |
| `/audit-all` | Lancer `audit.ps1` et en faire la synthèse |

---

## 8. Mises à jour

### 8.1 Dépendances
**Renovate** met à jour les paquets **npm et NuGet** et les **images de base** (`Dockerfile`, compose) de `libs`, des templates et des apps, **chaque lundi**. Il tourne dans les GitHub Actions de chaque dépôt (`packages.yml`, posé par le harness), avec le `GITHUB_TOKEN` du workflow : aucun jeton stocké, aucun service tiers n'a accès au dépôt. Il se lance aussi à la main.
- **Trois sortes de PR** : une pour les correctifs, les mineures npm et NuGet et les dépendances de dev, une pour les autres versions mineures (paquets en `0.x`, images, Node et SDK .NET), une par version majeure. Ces PR n'ont pas d'issue : leur message de fusion porte le numéro de la PR.
- **Un délai de trois jours** après la parution d'une version, sauf pour les paquets de `libs`.
- **Les contrôles du dépôt tournent sur chaque PR** (`checks.yml`), et leur résultat s'affiche dessus, au statut `checks`.
- **La première se fusionne seule** quand ses contrôles sont verts, sans revue : le workflow pose alors lui-même le statut `auditor`, avec la mention de cette dispense. Les autres passent par la revue `auditor`.
- **Un réglage par dépôt, à faire à la main** : « Allow GitHub Actions to create and approve pull requests », dans ses réglages Actions. Sans lui, le workflow échoue dès qu'il a une PR à ouvrir.

`homelab` a son propre Renovate, qui suit les charts, les images et les versions du cluster, sans jamais fusionner. Les actions GitHub ne sont pas suivies : elles sont épinglées dans les workflows du harness, et se montent à la main.

### 8.2 Un correctif à répercuter sur tous les projets
- **Le bug est dans `libs`** : correctif, puis publication. Renovate ouvre la PR dans chaque projet qui l'utilise, au passage du lundi ou à la demande.
- **Le bug est dans un fichier venu d'un template** : circuit du §8.3.
- **Le bug est dans une lib tierce** : `audit.ps1 -Package <nom>` liste les dépôts concernés ; avec `-IssueTitle`, il ouvre une issue `bug` dans chacun.

### 8.3 Un bloc structurel modifié pendant le dev d'une app
1. `structural-watch` signale la modification.
2. `/upstream` calcule le diff et ouvre une PR sur le template ou le harness.
3. Fusion et tag, puis `template-sync.ps1` propage la nouvelle version : une PR par app en retard, dans un *worktree* à part, avec les mêmes arrêts que `harness-sync.ps1` (§8.4).

### 8.4 Le harness
Les deux mécanismes à la fois :
- **en push** : `harness-sync.ps1` lance `copier update` et ouvre une PR `chore/harness-vX.Y.Z` par dépôt, liée à son issue (label `harness-update`, commun aux deux propagations). Les contrôles du dépôt (`checks.yml`) partent seuls sur la PR ; le script les lance si le harness installé date d'avant la v0.9.0. Il travaille dans un *worktree* (`services/.worktrees/<dépôt>`), sans toucher au dossier de travail. Un conflit réel, un fichier du harness modifié à la main et commité, ou un doctor en échec arrête ce dépôt seulement, sans PR. Rien n'est fusionné ;
- **en pull** : un job CI `harness-check` signale le retard, sans faire échouer le build.

---

## 9. Démarrer un projet : `/start-project`

Le projet est **défini avant d'être créé**. Les brouillons vivent dans `services/drafts/<app>/`, que la liste blanche ignore, et sont repris dans le dépôt à l'étape 5.

| Étape | Qui | Résultat |
|---|---|---|
| 1. Description approfondie | `architect` (opus), en dialogue avec toi | Objectif, utilisateurs, périmètre, ce qui est hors périmètre, données, volumétrie, contraintes → `SPEC.md` |
| 2. Choix de l'architecture | `architect`, à partir du catalogue | **2 ou 3 propositions** (templates, options, libs, thème), avec leurs compromis et une recommandation → `ARCHITECTURE.md`. Si aucun template ne couvre le besoin : **`/evolve`** (§16) avant d'aller plus loin |
| 3. Roadmap | `architect`, puis ta validation | `ROADMAP.md` découpé en versions (v0, v1…), chacune en features de la taille d'une PR |
| 4. Définition de l'infra | `architect`, à partir du catalogue, et de `homelab/docs/07-plateforme-k3s-gitops.md` pour le stockage, les sauvegardes et le CPU, que le catalogue ne donne pas, puis ta validation | **Propositions** : cluster (selon `rules.md`), exposition, mode d'auth, base, stockage, sauvegardes, *requests*/*limits*, secrets nécessaires, **impact sur le budget RAM** du cluster → `docs/INFRA.md` |
| 5. Socle | `new-project.ps1` | Dépôt GitHub sur `main` seul, templates selon l'archi retenue, `codegraph init`, labels, ajout au Project, entrée dans `repos.yaml`, brouillons repris dans le dépôt, puis retirés de `drafts/` une fois poussés : `SPEC.md` et `INFRA.md` dans `docs/`, `ARCHITECTURE.md` et `ROADMAP.md` à la racine, `AGENTS.md` dans la section « Spécificités de ce projet » de celui du dépôt |
| 6. Issues | `publish-roadmap.ps1`, lancé par `new-project.ps1` | Une issue par feature, un milestone par version, ajout au Project en « Idée », **`(#n)` écrit dans `ROADMAP.md`** |
| 7. PR infra | `git-ops` | Dans `homelab`, tout ce que décrit `INFRA.md` : `config.yaml` de l'app, accès et groupes dans Authelia, numéro et origine de la base, secrets SOPS à remplir, et la ligne de l'app dans le tableau « Apps » de `docs/adressage.md` (§3) |
| 8. v0 | CI + toi | Squelette tagué `v0.1.0`, image sur GHCR, PR de version dans `homelab`. **Tu fusionnes, ArgoCD déploie** |

⚠️ Tant que la phase 11 de la roadmap ne l'a pas livrée, l'étape 8 s'arrête à la PR ouverte dans `homelab`.

---

## 9 bis. Idées de projets : `project-ideas`

Un dépôt volontairement simple, pour **noter une idée en une phrase** et la développer plus tard.

```
project-ideas/
├── README.md         ← mode d'emploi
├── IDEAS.md          ← LA liste centrale : une ligne par idée
├── _template.md      ← modèle de page
└── ideas/
    └── 0007-quiz-party.md    ← page d'une idée, créée quand elle mûrit
```

**`IDEAS.md`**

| # | Idée | Statut | Ajoutée | Page | Projet |
|---|---|---|---|---|---|
| 7 | Quiz multijoueur pour les soirées | `décrite` | 2026-10-12 | [page](ideas/0007-quiz-party.md) | |
| 8 | Suivi des factures du foyer | `brute` | 2026-10-12 | | |

**Les statuts :**
- `brute` : juste une phrase ;
- `décrite` : elle a sa page ;
- `retenue` : prête pour `/start-project` ;
- `lancée` : le dépôt existe, avec un lien vers lui ;
- `en pause` ;
- `abandonnée` : on garde la ligne pour se souvenir pourquoi.

**La page d'une idée** suit `_template.md` : le problème, l'idée, pour qui, ce qu'elle ferait (3 à 5 points), l'archi pressentie, les questions ouvertes, des notes libres.

**Trois façons de noter une idée :**
- depuis `services/` : `/project-idea "une phrase"`, qui ajoute une ligne `brute`, la commite et la pousse ;
- **sans Claude** : `scripts/idea.ps1 "une phrase"`, même résultat ;
- **depuis le téléphone** : modifier `IDEAS.md` dans l'interface web de GitHub.

**Ensuite :**
- `/project-idea page 7` crée la page de l'idée n° 7 après quelques questions, et la passe en `décrite` ;
- `/start-project 7` part de cette page pour l'étape 1 (§9). L'idée passe en `lancée`, avec le lien vers le nouveau dépôt.

Les commits vont **directement sur `main`**, sans PR : `git-guard` l'autorise pour ce dépôt (`kind: ideas`).

---

## 10. Signaler un bug, demander une feature : `feedback`

```
App (n'importe laquelle)                 feedback (API .NET, cluster)              GitHub
<FeedbackButton/> de @marblestudio/ui  ──POST──▶    · retrouve le dépôt via l'app source  ──▶  issue bug | feature
erreurs JS non gérées       ──POST──▶    · déduplique (empreinte de l'erreur)       + label `from-users`
middleware .NET / Python    ──POST──▶    · limite le débit                          + ajout au Project
                                         · retire les données personnelles          (ou commentaire sur
                                                                                     l'issue existante)
```

- **Le widget** est livré dans `@marblestudio/ui` et activé par défaut par `template-react`. Il comprend un formulaire « Signaler un bug / Proposer une idée » avec capture de l'URL, du navigateur, de la version de l'app et, en option, d'une capture d'écran.
- **La remontée automatique des erreurs** est livrée par `libs` : *error boundary* React, middleware .NET et Python. L'empreinte de l'erreur évite de créer une issue par occurrence.
- **Côté GitHub**, l'issue est créée par une **GitHub App** dédiée, limitée au droit `issues:write`. Aucun jeton personnel.
- **Ouvert à tous**, pour le moment, avec un **anti-spam** à trois niveaux :
  - **Cloudflare Turnstile** : gratuit, sans casse-tête visuel, et la zone DNS est déjà chez Cloudflare ;
  - **une limite de débit** par IP et par app ;
  - **un champ piège** invisible, que seuls les robots remplissent.
- **Les issues ne reçoivent qu'une version expurgée** du signalement : sans email, sans IP, sans données saisies. Le contenu brut reste dans la base de `feedback`. Les dépôts d'apps sont privés, mais une issue se lit plus largement qu'une base : on n'y met que le nécessaire.

---

## 11. Thèmes et *playground*

| Thème | Pour | Design |
|---|---|---|
| `tech` | Outils techniques, admin, dashboards | Brutalisme analogique : angles coupés à 45°, aucun arrondi ni ombre, libellés en mono et en majuscules, grille en fond |
| `app` | Applications classiques | Doux et éditorial : grands arrondis, boutons en pilule, grands titres serrés, panneaux imbriqués, sections contrastées alternées (leurs couleurs viennent de la palette, en clair comme en sombre) |
| `spare` | Réserve, pour un 3ᵉ usage à venir | Classique et sobre : arrondis modérés, ombres légères, typographie standard, proche du style par défaut de shadcn/ui |
| (par jeu) | Chaque jeu a son thème, dans son dépôt | Celui du jeu |

**Un thème est un design complet**, pas une palette : forme (angles, bordures, ombres), typographie, densité, fond. `tech` et `app` sont radicalement différents l'un de l'autre ; `spare` reste classique. Chacun a **plusieurs palettes**, en clair et en sombre.

- **Les composants restent ceux de shadcn/ui**, presque tels quels, dans le paquet npm `@marblestudio/ui`. On peut donc continuer à en prendre dans les dépôts et les registres de shadcn.
- **Le design d'un thème est une feuille CSS** qui habille ces composants par les attributs `data-slot` que shadcn leur donne. Ajouter un thème, c'est ajouter une feuille, sans toucher aux composants.
- **Le socle est Tailwind v4**, avec les variables CSS de shadcn et des couleurs en oklch.
- **Les palettes d'un thème sont des jeux de variables**, choisis par l'attribut `data-palette`. Le mode sombre passe par la classe `dark`. Chaque paire texte/fond garde un contraste d'au moins 4,5:1, vérifié par un test.
- Les composants qui manquent à shadcn (jauges, valeurs chiffrées, contrôles propres à un design) s'ajoutent au paquet, et chaque thème les habille.
- Les polices sont livrées avec le paquet, jamais chargées depuis un service tiers.

**Le thème d'une app est fixé à sa création** (`theme:` dans `repos.yaml`) : elle n'importe que lui, et Renovate le tient à jour. **La palette et le mode se changent dans l'app**, par un sélecteur que fournit `@marblestudio/ui` et que `template-react` place dans l'en-tête de l'app (reporté, voir la roadmap, phase 5). Le choix est gardé dans le navigateur. À la première visite, l'app prend la palette par défaut de son thème et le mode du système (`prefers-color-scheme`).

**Le *playground*** (`libs/node/playground`, une app Vite) affiche **tous les composants** dans tous leurs états, et passe **d'un thème, d'une palette ou d'un mode à l'autre** en direct. Il n'édite pas les thèmes : un design se modifie dans `libs`, par une PR. Avant cette PR, le design est relu dans le *playground* avec le skill `impeccable` (critique et audit de l'interface).

C'est une **page maison**, pas Storybook. Elle est hébergée sur **GitHub Pages**, puisque `libs` est public. Elle fonctionne donc avant que le cluster existe.

---

## 12. Portail de l'écosystème : `cockpit`

Le projet prévu `services-map` (et `/map-infra`) a été supprimé et remplacé par `cockpit`, déployé sur le cluster au niveau d'exposition `prive` (React + .NET, thème `app`, dépôt privé). Il remplace Homepage pour l'accès aux apps ; la page locale générée par `scripts/build-site.ps1` reste utilisée sur le poste pour la documentation, les services prévus et le schéma/adressage hors cluster.

- **Annuaire** : point d'entrée vers toutes les apps (URL, exposition, versions déclarée et publiée, version du harness, retours, ports locaux, mémoire allouée et commande `./scripts/launch.ps1`) et vers les interfaces web de la plateforme, lu via l'API GitHub (GitHub App) depuis `repos.yaml`, les dépôts des apps et `homelab`.
- **Pilotage et état** : vue globale décisionnelle, PR, issues, roadmap et état de `services`, CI & Renovate, versions/CVE et suivi d'état du homelab (complété au fil des accès réseau configurés côté `homelab`).

---

## 13. Intégrer un site existant : `/integrate`

Objectif : mettre aux normes un site développé à côté, **sans tout refaire**.

| Étape | Qui | Résultat |
|---|---|---|
| 1. Import | script | Dépôt rapatrié ou référencé, ajouté à `repos.yaml`, `codegraph init` |
| 2. Analyse complète | `auditor` (opus), **en lecture seule** | Stack et versions, archi équivalente, écarts avec les templates et le harness : structure, CI, Dockerfile, `/healthz` et `/ready`, config au démarrage, auth, base et migrations, thème, lint, tests |
| 3. Rapport | `auditor` | `docs/INTEGRATION.md` en trois parties : **ce qui s'intègre mal** (avec la gravité et l'effort), **ce qui peut se garder tel quel**, **ce qui peut enrichir l'écosystème** (composants vers `libs`, motifs vers les templates, règles vers le harness) |
| 4. Plan | toi + `architect` | Issues étiquetées `integration`, ordonnées en petites PR |
| 5. Application progressive | `dev` + `git-ops` | **Le harness d'abord** (non invasif), puis la CI et le déploiement, puis les briques structurelles une par une. **Jamais de réécriture du code métier** |

---

## 14. Scripts racine (`services/scripts/`, PowerShell 7)

| Script | Rôle |
|---|---|
| `setup-workstation.ps1` | Idempotent, et suit `STARTUP.md`. Profil `dev` : outils de développement, sans accès à l'infra. Profil `admin` : en plus `sops`, `age`, `kubectl`, `tofu`, les outils du lint d'infra (`tflint`, `kubeconform`, `yamllint`, et `ansible-lint` dans WSL à côté d'Ansible), et une clé age **propre au poste** |
| `add-workstation-key.ps1` | Ajoute la clé publique d'un poste dans `homelab/.sops.yaml`, puis lance `sops updatekeys`. Il y a ainsi plusieurs clés, une par poste |
| `secret-new.ps1` / `secret-set.ps1` | Écrivent un secret de dev dans `homelab/secrets/dev/<app>.sops.yaml`, valeur générée ou saisie masquée (§17). La valeur ne passe que par l'entrée standard de `sops` : ni fichier en clair, ni affichage, ni ligne de commande. Une clé existante ne se remplace qu'avec `-Force`. Le résultat se commite dans `homelab` par une PR |
| `pull-all.ps1` | Clone les dépôts manquants et fait un `pull --ff-only` partout. Signale les dépôts modifiés ou en avance |
| `github-setup.ps1` | Idempotent. Pose les labels communs sur chaque dépôt actif et le ruleset de `main` (PR, statuts `checks` et `auditor`) sur `harness`, les templates et `libs`, et crée le GitHub Project unique avec ses colonnes (§7) |
| `new-project.ps1` | Étape 5 de `/start-project` (le socle, §9). Refuse une archi absente de la liste (§3). Attribue le bloc de ports suivant (§3). Lance aussi **`codegraph init`** |
| `publish-roadmap.ps1` | Étape 6 de `/start-project` : un milestone par version de `ROADMAP.md` (« ## v0.1 — Nom »), une issue par ligne « 1. **Titre** », et son numéro écrit après le titre. Se relance sans doublon, pour les versions ajoutées ensuite (`-Version`) |
| `launch.ps1 <app>` | Délègue au `scripts/launch.ps1` de l'app : Postgres (Docker), `dotnet watch`, `uv run`, `vite`. Avec auth, l'API connecte un utilisateur fictif en local |
| `harness-doctor.ps1` | Diagnostic complet du poste, de la racine (ports locaux compris) et de chaque dépôt, avec autotests des hooks (§18) |
| `build-catalog.ps1` | Régénère le catalogue de l'architecte (§5), sans réseau. `pull-all.ps1` le relance |
| `harness-status.ps1` | Tableau des versions (harness et templates) de chaque dépôt, comparées aux derniers tags (`-Late` : les retards seulement) |
| `harness-sync.ps1` | Propage une version du harness (§8.4) : une branche, une issue et une PR par dépôt en retard, sans fusionner. `-Name` force un dépôt dont la copie locale paraît à jour. `-WhatIf` montre les dépôts concernés |
| `template-sync.ps1` | Propage les templates (§8.3) : une branche, une issue et une PR par app dont une brique est en retard, contrôles de l'app lancés sur la PR, sans fusionner. `-Name` et `-WhatIf` comme `harness-sync.ps1`. Le harness passe par `harness-sync.ps1` |
| `release-lib.ps1` | Tague un paquet de `libs` (`ui-v1.2.0`…), déclaré dans `libs/release.json`, à la version de son manifeste et sur `origin/main` seulement. La CI le publie sur son registre : npm, nuget.org, ou GHCR pour une image (`migrator`) |
| `audit.ps1` | État de chaque dépôt sur sa branche par défaut : `main` seul ou non, versions en retard, CI, commits non publiés, PR ouvertes ou sans issue, messages de commit. `-Package <nom>` liste les dépôts qui déclarent un paquet npm ou NuGet ; `-IssueTitle` y ouvre une issue `bug`. La version déployée s'y ajoutera avec la première app exposée. Les CVE ne sont pas vérifiées |

**Les actions sur l'infra** (`tofu apply`, `ansible-playbook`, `kubectl apply`, `helm upgrade`, `argocd app sync`…) ne passent pas par des scripts racine. Le module `infra` du harness, installé dans `homelab` avant H1, les encadre par sa règle `infra-guard`. Chaque action est refusée avec un code. Elle passe une seule fois, relancée à l'identique, quand l'utilisateur a écrit `ok infra <code>` seul dans un message du chat. La règle exige aussi le cluster nommé (`--context` pour `kubectl`, `--kube-context` pour `helm`) et un plan OpenTofu enregistré. C'est une garde au mieux : l'agent tourne sous le compte de l'utilisateur.

**Publication de `libs`**, dès la phase 6 : par *trusted publishing* (OIDC depuis GitHub Actions) sur npm et nuget.org, puis sur PyPI avec le premier paquet Python (roadmap, « En réserve »). Aucun jeton longue durée n'est stocké. La portée npm `@marblestudio` est réservée par l'organisation npm du même nom ; le préfixe NuGet `MarbleStudio`, facultatif, ne l'est pas. GitHub Packages est écarté : ses registres npm et NuGet exigent un jeton même pour lire un paquet public, et sa portée npm serait celle du compte, `marblestudio` appartenant sur GitHub à une organisation tierce.

---

## 15. Outils existants

| Outil | Place |
|---|---|
| **codegraph** | Conservé, initialisé sur **chaque** projet. `.codegraph/` est ignoré par Git. Les subagents qui lisent du code ont accès à `mcp__codegraph__*`. Le hook global n'est pas dupliqué |
| **ponytail** | Intégré **partout** : déclaré dans le `settings.json` du harness, qui impose le mode `full` (`PONYTAIL_DEFAULT_MODE`). Ses règles ne vont qu'aux subagents qui conçoivent, écrivent ou relisent du code : `dev`, `reviewer`, `auditor`, `architect`, `db-ops` (`PONYTAIL_SUBAGENT_MATCHER`). `linter`, dont les corrections sont mécaniques, ne les reçoit pas. `reviewer` et `auditor` signalent la sur-ingénierie |
| **impeccable** | Reste global. Ses agents en `inherit` passent sur Opus |
| **unity-mcp** | Hors harness : les jeux sont des projets web React |

---

## 16. Un écosystème qui évolue : `/evolve`

Objectif : un besoin nouveau (une techno, une dépendance, un service de plateforme) s'ajoute **une fois, au centre**, et profite ensuite à tous les projets. On ne bricole pas dans un seul projet.

### Le circuit

1. **Détection.** Pendant `/start-project` ou `/spec`, l'architecte compare le besoin au catalogue. Si le besoin n'est pas couvert (Redis, stockage S3, tâches planifiées, envoi d'emails, nouveau langage…), il le signale au lieu de le contourner. `/retro` et `/integrate` remontent aussi ce genre de manque.
2. **Décision.** `/evolve <besoin>` rédige un **ADR** dans `services/docs/adr/` : le besoin, les options, la recommandation, les dépôts touchés. Tu valides.
3. **Réalisation.** Une issue `harness-update` ou `infra` par dépôt concerné, puis une PR dans chacun : un module dans `harness`, une option dans un template, une option dans le chart générique de `homelab`, un paquet dans `libs`.
4. **Diffusion.** Les releases suivent, le catalogue est régénéré, et les projets récupèrent l'évolution par `harness-sync` ou `template-sync`.

### Ce qui rend le système durable

| Principe | Mise en œuvre |
|---|---|
| **Le cœur ne bouge pas, on ajoute des modules** | Chaque techno ou capacité est un module : `.harness/modules/<nom>/`, avec ses conventions agent, ses vérifications de hook, ses scripts, ses étapes de CI et un `module.json` qui déclare ses commandes de format, typecheck, test et lancement. Les dispatchers de hooks et les scripts **découvrent** les modules. Ajouter une techno ne demande aucune modification du cœur |
| **Des migrations automatiques entre versions** | Les `_migrations` de Copier lancent un script PowerShell lors d'un `copier update` qui franchit une version donnée (renommage de fichier, nouvelle clé de config…). Une version majeure est toujours accompagnée de sa migration et d'une note dans le CHANGELOG |
| **Chaque release du harness est testée sur toutes les archis** | La CI de `harness` génère **chaque combinaison** (React seul, .NET + React + BDD, Python + React, jeu multi…) dans un dossier temporaire, la compile, la teste et passe les autotests de hooks. Une release qui casse une archi ne sort pas |
| **Semver strict** | Patch : correctif. Minor : nouveau module ou nouvelle option, sans rupture. Major : rupture, avec migration. `harness-status` affiche l'écart de chaque projet |
| **Les agents sont découplés de l'outil** | Règles, décisions et travaux vivent dans les dépôts, jamais dans la seule mémoire d'un outil ([ADR 0004](adr/0004-independant-de-l-outil.md)). La couche propre à Claude Code (`.claude/`) reste mince. **Limite** : les hooks et les sous-agents (§5 et §6) ne jouent que dans Claude Code. Ailleurs, il reste le hook Git `pre-commit`, la CI des dépôts qui en ont une, et la protection de `main` sur `harness`, les templates et `libs` |
| **Version minimale de Claude Code déclarée** | Le harness déclare la version de Claude Code sous laquelle ses hooks ont été testés. Le doctor vérifie la version installée |
| **Rien n'est figé dans la tête de l'architecte** | Le catalogue est régénéré depuis les dépôts : les nouveaux modules sont connus dès leur release |

---

## 17. Secrets : jamais lus, jamais poussés

Défense en profondeur. Aucune couche ne suffit seule, mais ensemble elles couvrent les erreurs de l'agent **et les tiennes**.

| Couche | Ce qu'elle empêche | Remarque |
|---|---|---|
| **1. Pas de secret en clair sur le disque** | Il n'y a rien à lire. Les secrets de dev locaux sont chiffrés dans **`homelab/secrets/dev/<app>.sops.yaml`** (hors des dépôts d'apps, pour les garder sans secret). `launch.ps1` les injecte en variables d'environnement **du seul processus lancé** (`sops exec-env`). Pas de `.env`, pas de `dotnet user-secrets` | La protection la plus forte : un fichier qui n'existe pas ne fuit pas. Contrepartie : seul un poste `admin` lance une app qui a besoin de secrets |
| **2. Permissions Claude (`deny`)** | `Read` sur `.env` et ses variantes (sauf `.env.example`), `*.pem`, `*.key`, `*.pfx`, `secrets.json`, `*.dec.yaml`, `~/.ssh`, `~/.git-credentials`, `%APPDATA%\Microsoft\UserSecrets\`, et les clés age | Bloquant, natif et sans latence. S'applique aussi à `Grep` et `Glob`, mais pas à une lecture passée par le shell |
| **3. Hook `secret-guard`** | La lecture de ces chemins par une commande shell (`cat`, `type`, `Get-Content`, `gc`…), `sops -d` vers la sortie standard, l'affichage des variables d'environnement, et les jetons collés dans un prompt | Au mieux de ses moyens : une commande détournée peut passer. D'où les couches 1 et 4 |
| **4. Hook Git `pre-commit` + gitleaks** | Tout commit contenant un secret, **qu'il vienne de l'agent ou de toi**. Installé par `core.hooksPath=.harness/githooks` | `git-guard` interdit `--no-verify` à l'agent |
| **5. `git-guard` à l'indexation** | `git add -A` et `git add .` sont refusés à l'agent. `git-ops` ajoute les fichiers un par un, et le hook vérifie leur nom avant le commit | |
| **6. `.gitignore` du harness** | `.env*`, `*.pem`, `*.key`, `*.pfx`, `secrets.json`, `*.local.json`… | Protégé par `config-protection` : l'agent ne peut pas le modifier |
| **7. CI gitleaks + *push protection* GitHub** | Le dernier filet, côté serveur. La *push protection* est gratuite et active par défaut sur les dépôts publics | ⚠️ Non disponible gratuitement sur `homelab` et les apps, privés : seule la couche 4 y arrête un secret avant le push. La CI gitleaks (phase 10) ne peut que le signaler après coup |

**Gérer les secrets au quotidien :**
- **toi** : `sops homelab/secrets/<app>.sops.yaml` ouvre le fichier déchiffré dans ton éditeur et le rechiffre à la fermeture. Tout est versionné dans Git ;
- **un agent ne voit jamais un secret**, mais peut en créer : `scripts/secret-new.ps1 -App <app> -Key <clé> -Generate` génère une valeur aléatoire et l'écrit chiffrée **sans jamais l'afficher** (mot de passe interne, clé entre services) ;
- **un secret venu de l'extérieur** (jeton GitHub, client Google) : `scripts/secret-set.ps1 -App <app> -Key <clé>` te demande la valeur en saisie masquée, deux fois. L'agent te dit quoi lancer.

Ces deux scripts écrivent les **secrets de dev** dans `homelab/secrets/dev/<app>.sops.yaml`. La clé est le nom de la variable d'environnement que l'app lit (`ConnectionStrings__Default`). Au lancement, le `scripts/launch.ps1` de l'app, posé par le harness, passe sa commande par `sops exec-env` : les valeurs n'arrivent que dans l'environnement du processus. Le fichier modifié se commite dans `homelab` par une PR. Un poste `dev`, sans `sops` ni `homelab`, lance l'app sans secret.

**Pas de coffre-fort hébergé** (Vault, OpenBao, Infisical) : pour un seul humain et un cluster à un nœud, ce serait une panne possible de plus pour peu de gain. À reconsidérer par `/evolve` s'il y a un jour plusieurs personnes avec des droits différents, ou un besoin de rotation automatique (OpenBao).

**Le point de vigilance est la clé age** : sans elle, tous les secrets sont perdus. Une copie de secours hors ligne est obligatoire (`STARTUP.md` §8).

**Le doctor teste ces couches** (§18) : il présente un faux secret de test aux hooks et à gitleaks, et vérifie qu'il est bien bloqué.

---

## 18. Le doctor : `harness-doctor.ps1`

Une seule commande répond à « est-ce que tout est en place et fonctionne ? ». Elle produit un tableau `OK / WARN / FAIL`, avec un code de sortie utilisable en CI. `-Fix` applique les réparations sans risque, `-Deep` lance les autotests.

| Niveau | Vérifications |
|---|---|
| **Poste** | Outils présents et à la version minimale : `pwsh` 7, `git`, `gh`, `uv`, `copier`, `sops`, `age`, `gitleaks`, `codegraph`, `docker`, `dotnet`, `node`, `pnpm`, `kubectl`, `tofu`, les outils du lint d'infra (`tflint`, `kubeconform`, `yamllint`, `ansible-lint` dans WSL) et Claude Code. Authentification `gh` avec les bons droits (`repo`, `project`), en SSH. **CLI `claude` connecté** (sa connexion est distincte de l'app desktop et peut expirer). Clé age présente et déclarée dans `homelab/.sops.yaml` |
| **Racine `services`** | La liste blanche du `.gitignore` est intacte et aucun sous-dépôt n'est suivi. `repos.yaml` est cohérent avec GitHub : dépôts existants, visibilité attendue. Tous les dépôts sont clonés, propres et à jour. Les ports locaux de `repos.yaml` sont bien formés, sans doublon, et chaque front démarre sur le sien (§3). Le catalogue est récent. Les scripts racine sont à la dernière version du harness (`kind: root`) |
| **Chaque dépôt** | Version du harness et des templates comparée aux derniers tags. Fichiers du harness intacts (`manifest.json`). Hooks branchés dans `settings.json`, `core.hooksPath` en place. **Plugins de `enabledPlugins` réellement installés** (`claude plugin install --scope project`). `claudeMdExcludes` présent. Section « Spécificités de ce projet » d'`AGENTS.md` remplie. Index codegraph présent et récent. Motifs de secrets présents dans `.gitignore`. Workflows CI pointant sur la même version du harness. Renovate configuré. Labels présents, dépôt relié au Project |
| **Autotests (`-Deep`)** | Une suite **Pester** livrée avec le harness envoie des entrées JSON simulées à chaque dispatcher et vérifie la décision : `general-purpose` refusé, commit depuis la session principale refusé, lecture de `.env` refusée, `--no-verify` refusé, faux secret bloqué par gitleaks… Les scripts sont lancés en `-WhatIf` |

**Pourquoi un doctor maison.** Aucun outil existant ne connaît notre harness : nos hooks, nos modules, nos versions. Seul **`claude doctor`**, intégré à Claude Code, le complète : il vérifie l'installation de Claude Code elle-même, et notre doctor l'appelle au niveau « poste ».

**Quand il tourne :**
- **à l'ouverture d'une session** (hook `SessionStart`) : version rapide, une fois par jour, résultat mis en cache ;
- **dans la CI de chaque projet** : niveau « dépôt » ;
- **dans la CI de `harness`** : en `-Deep`, sur chaque archi générée (§16) ;
- **à la demande** : `/doctor` explique les écarts et propose les corrections.

---

## 19. Points ouverts

1. ❓ **Sites à intégrer** : lesquels, sur quelles stacks, hébergés où aujourd'hui, et déjà sur GitHub ? Ce n'est pas bloquant avant l'étape 7 de l'ordre de construction.
2. ~~Conventions techniques par stack~~ : décidées en phase 3, voir §21.

---

## 20. Ordre de construction

Voir [`ROADMAP.md`](ROADMAP.md) : 12 phases, chacune avec ses livrables, ses tests et son critère de sortie.

---

## 21. Conventions de code (phase 3)

**La source de vérité est le harness**, pas ce document : `.harness/conventions/conventions.md` (commun) et `.harness/modules/<stack>/conventions.md` ([dépôt `harness`](https://github.com/etienneamiche/harness)). Ce qui suit résume les décisions qui touchent le reste de l'écosystème.

| Sujet | Décision |
|---|---|
| Langues | Code et Git (commits, CHANGELOG) en anglais ; docs, issues, PR et interfaces en français. i18n dès le départ |
| Modules du harness | `react`, `dotnet`, `python`, `game` : un projet reçoit ceux de ses stacks. `infra` est réservé au dépôt d'infrastructure, `homelab` |
| Front | Options `api` (`openapi` · `none`), `auth` (`none` · `forward-auth` · `oidc`), `google`, `realtime`. Le front n'appelle jamais une API tierce : il passe par son backend |
| Backend .NET | Minimal APIs en tranches verticales (`Features/<Sujet>/<Action>/`), garde-fou par un test d'architecture NetArchTest (ADR 0001). **Database-first** : schéma en SQL, migrations **DbUp** (`NNNN.<issue>.<slug>.sql`), code EF généré par l'agent `db-ops` |
| Migrations en prod | Une image de migration par app, lancée dans le cluster par un Job ArgoCD (hook `Sync`), après la base et avant l'app. La CI n'accède jamais à la base |
| Python | Petits modules uniquement (traitements longs, services internes). Pas de Postgres : au-delà, c'est un backend .NET |
| Utilisateurs et droits | `ICurrentUser` ; rôles = groupes Authelia `<app>-<rôle>`, traduits en permissions par l'app ; impersonation par l'en-tête `X-Impersonate-User`, avec audit, et « Naviguer en tant que » dans le front |
| Configuration | `appsettings.json` + `appsettings.Local.json` (sans secret) dans le dépôt de l'app ; **la config de prod vit dans `homelab`** (variables d'environnement), jamais dans le dépôt de l'app |
| Jeux | Tour par tour et temps réel léger ; serveur qui fait autorité ; sauvegardes de partie versionnées. Action temps réel et client lourd : en réserve |
| Tests | Unitaires, intégration contre le Postgres local (pas de Testcontainers), composants (Testing Library + MSW), Playwright + axe sur les parcours critiques. Couverture sans seuil bloquant |

**Briques communes de `libs`** : `MarbleStudio.Hosting` (.NET) branche logs, OpenTelemetry, Problem Details, sondes, validation, authentification et `ICurrentUser` ; `MarbleStudio.Migrator` est l'exécutable de migration DbUp. À venir : les clients des API internes (`MarbleStudio.<Service>.Client`). En réserve (voir la roadmap) : `marblestudio-hosting`, l'équivalent Python de Hosting.

**À ajouter au chart générique de `homelab`** : l'exposition `internal` (aucune route, NetworkPolicy limitée à l'app appelante) et un volume persistant optionnel.
