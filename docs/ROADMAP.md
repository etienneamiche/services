# Roadmap — construction de l'écosystème `services`

*Créée le 2026-10-11. Référence : [`cadrage.md`](cadrage.md).*

## Règles de conduite

- **Une phase à la fois.** On ne commence une phase que lorsque le **critère de sortie** de la précédente est atteint.
- **Chaque phase se termine de la même façon :**
  1. passage du doctor (dès qu'il existe, en phase 2) ;
  2. une courte rétro : ce qui a coincé, ce qui change dans le cadrage ;
  3. mise à jour de `cadrage.md` ;
  4. ta validation.
- **On teste sur du jetable avant le réel.** Un dépôt `harness-sandbox` sert de terrain d'essai jusqu'à la phase 5.
- **La CI/CD vient à la fin** (phase 10). Avant, tout se vérifie en local, par scripts et par Pester. Seule exception : la CI minimale de la phase 6, qui publie les paquets de `libs` et les images d'une app, pour l'app de test qui clôt H1, et qui propose chaque semaine les mises à jour des paquets.
- **Les dépendances à la plateforme k3s** (déploiement, `feedback`, `services-map`) sont regroupées en phase 11. Elles attendent **H1**, la plateforme du homelab (voir « Piste homelab » plus bas).
- **Un dépôt qui devient actif reçoit ses réglages.** Quand un dépôt passe en `status: active` dans `repos.yaml`, on relance `scripts/github-setup.ps1` : labels, Project et, pour `harness`, les templates et `libs`, le ruleset de `main`. Sans cette relance, `main` reste sans protection, et rien ne le signale.
- **Le harness est gelé pendant les phases 5 et 6** ([harness#86](https://github.com/etienneamiche/harness/issues/86), qui note ses décisions). Il ne change que pour trois raisons :
  - un livrable que la roadmap lui confie pendant ces phases, par exemple le module `react`, les fichiers communs des apps (`scripts/launch.ps1` et ses secrets de dev, le workflow de la CI minimale) ;
  - une garde qui laisse passer une erreur ou bloque à tort ;
  - un manque qui bloque le travail sur une vraie app ou sur la piste homelab (le module `infra` pour H1, par exemple).

  Le reste (confort, nouveaux skills, refontes, coûts, dont les pistes reportées de harness#86) se note dans une issue `harness-update` du dépôt `harness`, sans être corrigé sur-le-champ. Ces issues se trient à la sortie de la phase 6 ([#68](https://github.com/etienneamiche/services/issues/68)) ; le gel tient jusqu'à ce tri.
- **La page d'état suit les sources.** `scripts/build-site.ps1` génère `site/index.html`, non versionné, à chaque `pull-all.ps1`, à partir de la roadmap, des dépôts, des skills, des scripts et de la doc. Une évolution qui ajoute une commande de terminal, un livrable de la phase en cours ou une étape de déploiement met à jour `docs/site.yaml`, comme la doc. Ce que le script signale « à compléter » se corrige dans les sources.

| Phase | Thème | Dépend de |
|---|---|---|
| 0 ✅ | Poste, racine, `STARTUP.md` | — |
| 1 ✅ | Spike : valider les hypothèses Claude Code | 0 |
| 2 ✅ | Harness cœur, hooks, doctor | 1 |
| 3 ✅ | Conventions de code | 2 |
| 4 ✅ | Process de travail : issues, Project, skills | 2, 3 |
| 5 ✅ | `template-react`, `libs/ui`, thèmes, *playground* | 4 |
| 6 ✅ | `template-dotnet`, secrets de dev | 5 |
| 8 ✅ | Mises à jour et propagation | 6 |
| 9 ✅ | Harness racine, architecte, `/start-project`, `/evolve`, `/integrate` | 8 |
| 10 ✅ | CI/CD | 9 |
| 11 | Ce qui dépend de la plateforme k3s | 10 + H1 |
| 12 | Révision du harness à l'usage | 11 |
| 13 | Jeu multijoueur : `template-game-multi` | 12 |

> **Décision du 2026-12-18.** Le jeu multijoueur, d'abord prévu en phase 7, passe en dernier : il attend un système éprouvé et une première app exposée. Après la phase 6 vient donc la phase 8, et les autres numéros ne changent pas.

> **Révision du 2026-12-02.** Les dépôts et les images des apps deviennent **privés** (cadrage §1 et §2). La phase 6 livre une **CI minimale**, avancée de la phase 10, pour que l'app de test de H1 soit une vraie app générée : `libs` publie ses paquets sur npm et nuget.org, avancés eux aussi de la phase 10, et chaque app pousse ses images sur GHCR. La phase 10 ajoute des **runners auto-hébergés** sur le cluster. Le backend reste en **.NET** ; Rust est en réserve. Python y passe le 2026-12-07, faute d'usage (« En réserve »).

---

## Phase 0 — Poste, racine et `STARTUP.md` ✅

**Objectif.** Pouvoir reconstruire l'environnement de travail sur n'importe quel poste Windows, pour toi ou pour un autre dev.

**Livrables**
- **`STARTUP.md`** à la racine de `services`, de zéro jusqu'au premier `doctor` vert :
  1. prérequis manuels : Windows 11, `winget`, un compte GitHub ;
  2. installation de `git` et de `pwsh` 7 (deux commandes `winget`) ;
  3. `git clone` de `services` ;
  4. `scripts/setup-workstation.ps1` ;
  5. connexion à `gh`, à faire toi-même (`gh auth login`) ;
  6. `pull-all.ps1` ;
  7. pour l'accès aux secrets : clé age du poste, puis `add-workstation-key.ps1`, lancé **depuis un poste qui a déjà accès** ;
  8. vérification finale.
- **`scripts/setup-workstation.ps1`**, **idempotent** (on peut le relancer sans risque), avec deux profils :
  - `-Role dev` : outils de développement (`gh`, `uv`, `copier`, `gitleaks`, `codegraph`, `node`, `pnpm`, `dotnet`, `docker`, `git-cliff`, Claude Code), **sans accès à l'infra** ;
  - `-Role admin` : `dev` + `sops`, `age`, `kubectl`, `tofu`, Ansible (dans WSL Ubuntu, installé par `uv` sans `sudo`), génération de la clé age du poste.
- `services` initialisé en dépôt Git, avec le `.gitignore` en liste blanche.
- `repos.yaml` : `services` et `homelab` actifs, les autres dépôts en `planned`.
- `scripts/pull-all.ps1`.
- Dépôt **`homelab`** (privé) créé, `homelab-doc/` déplacé dans `homelab/docs/`.

**Tests et critère de sortie**
- `setup-workstation.ps1` lancé deux fois de suite : la seconde exécution ne change rien et ne casse rien.
- `setup-workstation.ps1 -Check -Role admin` ne contient plus aucun `FAIL` sur le poste principal.
- Après un commit dans `services`, `git status` ne montre aucun fichier des sous-dépôts.
- `pull-all.ps1` clone `homelab` dans un dossier vide et signale correctement un dépôt modifié.

**Décisions :** Ansible tourne dans WSL Ubuntu. Le profil `admin` est réservé au propriétaire, qui seul accède à `homelab` et aux secrets.

---

## Phase 1 — Spike : valider les hypothèses Claude Code ✅

**Objectif.** Vérifier, avant d'écrire le harness, tout ce que le cadrage suppose sur Claude Code.

**Livrables**
- Un hook de journalisation qui écrit le JSON brut de chaque événement.
- [`docs/spike-claude-code.md`](spike-claude-code.md), avec une réponse vérifiée à chaque question :
  1. L'entrée des hooks contient-elle `agent_type` dans un subagent ? (C'est la base de `git-guard`.)
  2. Que voit-on du paramètre `model` lors d'un appel à l'outil `Agent` ?
  3. `CLAUDE_CODE_SUBAGENT_MODEL` écrase-t-il le modèle déclaré par un agent, ou `inherit` ?
  4. Une session ouverte dans `services/<app>/` charge-t-elle aussi le `CLAUDE.md` parent ? Comment l'éviter ?
  5. Un `@import` dans `AGENTS.md` fonctionne-t-il, et sur plusieurs niveaux ?
  6. Les plugins déclarés dans le `settings.json` du projet (ponytail, LSP) s'installent-ils d'eux-mêmes ?
  7. Quelle est la **latence d'un hook `pwsh`** ? Faut-il un dispatcher unique, ou garder un processus résident ?
  8. Les hooks de ponytail, le hook global de codegraph et les nôtres cohabitent-ils sans conflit ?

**Critère de sortie.** Les 8 questions ont une réponse vérifiée, et le cadrage est corrigé en conséquence.

---

## Phase 2 — Harness cœur, hooks et doctor ✅

**Objectif.** Un harness installable, sans techno, dont chaque garde est testée.

**Livrables**
- Dépôt `harness` (template Copier) : `copier.yml`, le cœur, le **système de modules** (`module.json`), `manifest.json`.
- `AGENTS.md` et `CLAUDE.md` du projet, avec l'import de `.harness/conventions/core.md`.
- Les subagents : `dev`, `architect` et `auditor` (Opus) ; `explorer`, `linter`, `git-ops`, `reviewer` et `cartographer` (Haiku).
- Les dispatchers PowerShell et toutes les règles de hooks (cadrage §6), avec les profils `minimal / standard / strict`.
- La protection des secrets (cadrage §17) : permissions `deny`, `secret-guard`, hook Git `pre-commit` + gitleaks, `.gitignore`.
- **La suite Pester** des autotests de hooks.
- **`harness-doctor.ps1`**, niveaux poste, racine et dépôt, plus `-Deep`.
- Dépôt `harness-sandbox`, généré par Copier.

**Tests et critère de sortie**
- Pester entièrement vert.
- **Un scénario manuel joué dans `harness-sandbox`**, chaque ligne vérifiée :

  | Essai | Résultat attendu |
  |---|---|
  | Commit depuis la session principale | Refusé |
  | Appel d'un subagent `general-purpose` | Refusé |
  | `git worktree add` | Refusé |
  | Lecture de `.env` par `Read`, puis par `Get-Content` | Refusée dans les deux cas |
  | Modification de `.eslintrc` | Bloquée |
  | Commit d'un faux secret | Bloqué par gitleaks |
  | `--no-verify` | Refusé |
- Le doctor est vert sur le poste, la racine et le sandbox.
- Release `harness` **v0.1.0**.

**Bilan (2026-10-14)**
- **`harness` v0.1.1 publié** ([dépôt](https://github.com/etienneamiche/harness)) et installé dans `harness-sandbox` : doctor à 0 échec, 0 avertissement.
- **Autotests Pester** : 88 tests verts (83 pour `kind=root`, où les 5 tests propres au gitflow sont ignorés). `tools/test.ps1` génère chaque type de projet, lance le doctor `-Deep` et fait le premier commit.
- **Scénario manuel** joué par une vraie session Claude headless : les 7 essais du tableau sont refusés comme prévu, et le commit légitime de `git-ops` passe.
- **Doctor racine** (`scripts/harness-doctor.ps1`) : poste, racine et dépôts au vert. **`add-workstation-key.ps1`** testé avec un vrai chiffrement SOPS : ajout, déchiffrement, retrait avec rotation de la clé de données, refus de retirer la dernière clé.
- **Problèmes trouvés et corrigés en route** :
  - le premier commit était refusé par gitleaks, qui prenait les empreintes du manifeste pour des clés : d'où la v0.1.1 ;
  - un faux positif de `git-guard` sur `git commit -F -` avec heredoc ;
  - le motif `path_regex` de sops ne reconnaissait pas les chemins Windows ;
  - au retrait d'une clé, `sops rotate` seul gardait l'accès du poste retiré ;
  - la latence (~390 ms par hook) a conduit à ne plus brancher les hooks sur `Read`.

---

## Phase 3 — Conventions de code ✅

**Objectif.** Fixer les pratiques communes et celles de chaque stack, avant d'écrire les templates. C'est la question reportée lors du cadrage.

**Déroulé.** Une session de travail par thème. Chaque décision est notée comme un ADR, puis traduite en `conventions.md` du module et en config d'outillage.

| Session | Sujets |
|---|---|
| **Commun** | Nommage, structure d'un monorepo, taille d'une PR, messages de commit, doc (`ARCHITECTURE.md`, ADR), stratégie de test (pyramide, seuils), logs et observabilité, gestion des erreurs, i18n, accessibilité |
| **React** | Vite, organisation des dossiers, routage, état, récupération des données, formulaires et validation, lint et format (ESLint + Prettier, ou Biome), tests (Vitest, Testing Library, Playwright), usage de shadcn et de `@marblestudio/ui` |
| **.NET** | Style d'architecture (Minimal API, vertical slices…), EF Core et migrations, validation, gestion des erreurs (ProblemDetails), logs, analyseurs et `.editorconfig`, tests (xUnit, Testcontainers), `Directory.Build.props` |
| **Python** | Framework (FastAPI ?), uv, ruff, typage (pyright), pytest, structure |
| **Jeu multi** | Boucle de jeu, protocole de messages, autorité du serveur, tests |

**Critère de sortie.** Les modules `core`, `react`, `dotnet` et `python` du harness contiennent leurs conventions et leurs configs de lint et de format. Release **v0.2.0**.

**Bilan (2026-10-14)**
- **5 sessions tenues** (commun, React, .NET, Python, jeu multi). Les décisions sont dans le harness (`conventions.md` et `.harness/modules/<stack>/`) ; le cadrage §21 en résume la portée.
- **Système de modules** livré : `react`, `dotnet`, `python` et `game`. Les conventions des modules choisis sont importées par `core.md` ; une session Claude a confirmé qu'elle les charge.
- **Ajouts imprévus au départ** :
  - le subagent `db-ops` (Haiku) pour le database-first ;
  - deux skills adaptés de dotnet/skills ;
  - le module `game` ;
  - les plugins LSP par module.
- **Décisions qui débordent du harness** :
  - la config de prod vit dans `homelab` ;
  - les secrets de dev locaux aussi, dans `homelab/secrets/dev/` ;
  - pas de coffre-fort hébergé ;
  - le Job de migration DbUp remplace le bundle EF du doc 07 ;
  - l'exposition `internal` et le volume persistant s'ajoutent au chart.
- **[PR harness #1](https://github.com/etienneamiche/harness/pull/1)** fusionnée et **v0.2.0 taguée**, après **six passages de revue `auditor`** (16 constats importants corrigés au total, dont un contournement de la revue obligatoire). Le principal changement de conception est que **toute fusion passe par `.harness/tools/merge-pr.ps1`**, qui ne fusionne que le commit revu. Les autotests sont passés de 89 à 131. Quatre contournements mineurs restent ouverts dans [harness#2](https://github.com/etienneamiche/harness/issues/2).
- **Premier `copier update` réel** : `harness-sandbox` est passé de v0.1.1 à v0.2.0 (doctor entièrement vert), via la PR [harness-sandbox#1](https://github.com/etienneamiche/harness-sandbox/pull/1), gardée pour le premier essai de `/audit-pr` en phase 4. Deux enseignements sont notés dans [harness#3](https://github.com/etienneamiche/harness/issues/3) : `--answers-file` est obligatoire, et le manifeste se régénère au lieu de se fusionner.
- **Leçon** : une PR de plus de 2 000 lignes a demandé six revues. La règle des 400 lignes n'était pas qu'une préférence de style.
- **Ce qui reste non vérifié** : `biome.json` et `analyzers.globalconfig` n'ont pas encore tourné sur du vrai code. Ils le seront avec les templates (phases 5 et 6).

---

## Phase 4 — Process de travail : issues, Project et skills ✅

**Objectif.** Le circuit complet d'une idée jusqu'à la PR, **sans CI**.

**Livrables**
- Le GitHub Project unique, ses colonnes, les labels (`feature`, `bug`, `harness-update`, `infra`, `integration`, `from-users`), les modèles d'issue et de PR.
- Les skills, dans cet ordre : `/audit-pr`, `/ship`, `/review` et `/lint`, `/feature` (qui enchaîne les précédents), `/idea` et `/spec`, puis `/release` (en local), `/retro` et `/doctor`.
- Le skill **`/help-harness`**, dans les projets et à la racine : l'expert du système (harness, hooks, modules, versions, mises à jour). C'est `/doctor` qui explique un doctor en échec.
- Le skill racine **`/homelab`** (cadrage §7) : il connaît l'infra, le réseau, la roadmap et les problèmes du homelab, à partir de `homelab/docs/`. La lecture de l'état réel arrive en phase 11.
- **Méthode** : chaque skill est construit avec `/anthropic-skills:skill-creator`. Pour `/audit-pr`, `/ship` et `/feature`, la boucle est complète : 2 ou 3 cas exécutés avec et sans le skill, comparaison chiffrée, visionneuse de revue et mesure du déclenchement. Pour les autres, une boucle allégée suffit. Les évaluations tournent en mode essai, sans rien publier, et l'espace de travail reste dans `harness/.test/`. Un skill = une issue = une PR sur `harness`.
- Le format des commits `type(scope): … (#n)`, et git-cliff pour le changelog.
- **PR obligatoire sur `harness`, les templates et `libs`** : *ruleset* GitHub sur `main` (gratuit, dépôts publics), et `/audit-pr` avant chaque fusion.
- **Le dépôt `project-ideas`** (cadrage §9 bis) : `IDEAS.md`, `_template.md`, `scripts/idea.ps1`, et le skill racine `/project-idea` (noter une idée, créer sa page).

**Tests et critère de sortie.** Dans `harness-sandbox`, **trois issues fictives** passent de `Idée` à `Fait`. On vérifie que :
- chaque commit et chaque PR sont faits par `git-ops` (Haiku) ;
- le code est écrit par `dev` (Opus) ;
- la revue du diff est faite par `reviewer` (Haiku), et l'exploration du code par `explorer` (Haiku) ;
- **chaque PR reçoit une revue complète de `auditor` (Opus) avant sa fusion**. Une fusion tentée sans elle, ou après un nouveau commit, est refusée : `git-guard` refuse `gh pr merge`, et `merge-pr.ps1` exige la revue sur le dernier commit ;
- le board suit l'avancement.

Pour `project-ideas` : une idée notée par `/project-idea`, une autre par `idea.ps1`, une troisième depuis l'interface web de GitHub. Les trois apparaissent dans `IDEAS.md`, et l'une d'elles reçoit sa page. Le harness racine n'arrivant qu'en phase 9, `/project-idea` se lance depuis un projet `kind: root` généré, qui contient un clone de `project-ideas`.

Release **v0.3.0**.

**Bilan (2026-11-11)**
- **Livrés dans `harness`** : 13 skills (`/audit-pr`, `/ship`, `/review`, `/lint`, `/feature`, `/idea`, `/spec`, `/release`, `/retro`, `/doctor`, `/help-harness`, et à la racine `/homelab` et `/project-idea`), les modèles d'issue et de PR, `board.ps1`. Chaque skill a eu son banc dans `harness/.test/` et sa revue `auditor` avant fusion. Le ruleset `main : PR obligatoire` protège `harness` ([services#14](https://github.com/etienneamiche/services/pull/14)).
- **`project-ideas`** : trois idées notées, par `idea.ps1`, par `/project-idea` et depuis l'interface web, et l'une d'elles a reçu sa page.
- **Trois issues fictives** de `harness-sandbox` (#16 minuteur, #17 journal, #18 résumé de la semaine) sont allées de `Idée` à `Fait` par de vrais passages `claude -p`. Les transcripts confirment les modèles : `git-ops`, `reviewer` et `explorer` en Haiku, `dev` et `auditor` en Opus. Toutes les écritures Git et GitHub sont passées par `git-ops`. `auditor` a rendu 5 verdicts sur les 3 PR, dont un `changes` qui a bloqué la PR #20 jusqu'à sa correction. `gh pr merge` a été refusé par `git-guard`, et `merge-pr.ps1` a refusé une fusion sans revue puis une fusion après un nouveau commit.
- **[v0.3.0](https://github.com/etienneamiche/harness/releases/tag/v0.3.0) publiée le 2026-11-12**, avec sa première release GitHub. `/release` vise les projets générés : le dépôt `harness` n'a ni `cliff.toml` ni `git-ops`, et ses étapes ont été suivies à la main. Le premier passage d'`auditor` a demandé un ajout au CHANGELOG et trouvé `/audit-pr` en retard sur le squash des releases hors gitflow ([harness#68](https://github.com/etienneamiche/harness/pull/68)). La PR de release a été fusionnée sans second passage, par choix. `harness-sandbox` est en v0.3.0 ([harness-sandbox#23](https://github.com/etienneamiche/harness-sandbox/pull/23)).
- **Corrigés en route** : `git-guard` laissait passer les interdits confiés à un autre shell (`bash -c`, `pwsh -Command`, tube vers un shell), corrigé après six passages de revue ([harness#61](https://github.com/etienneamiche/harness/pull/61)) ; `destructive-guard` ne retenait que la première commande confirmée d'une session ([harness#64](https://github.com/etienneamiche/harness/pull/64)).
- **Réserves** :
  - le board suit l'avancement jusqu'à `En revue`, mais la colonne `Fait` a été posée par `board.ps1`, car les automatismes du Project sont désactivés ;
  - `linter` n'a jamais servi : aucun lint n'existe pour PowerShell, la langue de tous les scripts ;
  - tout a tourné en `claude -p` sous Windows, avec des validations écrites d'avance : une session interactive n'a pas été essayée.
- **Leçons** :
  - pour une règle de hook, comparer l'ancienne et la nouvelle version sur des dizaines de milliers de commandes assemblées avant de pousser : c'est cette comparaison, et non des essais à la main, qui a trouvé les régressions de `git-guard` ;
  - découper un long passage en plusieurs prompts limite la perte quand une limite d'usage le coupe ;
  - `auditor`, sans l'outil Write, écrit son commentaire dans une commande shell, que les hooks peuvent refuser : deux verdicts ont dû être publiés par la session principale ([harness#57](https://github.com/etienneamiche/harness/issues/57)).

---

## Phase 5 — React, `libs/ui`, thèmes et *playground* ✅

**Objectif.** Le premier vrai projet, de la création au lancement en local.

**Livrables**
- `template-react` et le module `react` du harness.
- Le monorepo `libs`, avec `@marblestudio/ui` : les composants communs, le bouton de signalement (désactivé tant que `feedback` n'existe pas), et les thèmes `tech`, `app` et `spare`, trois designs, chacun avec ses palettes : `tech` et `app` radicalement différents, `spare` classique (cadrage §11).
- Le *playground* de thèmes, lancé en local (il passera sur GitHub Pages en phase 10). Chaque design y est relu avec le skill `impeccable` avant sa PR.
- `new-project.ps1`, dans sa version sans étape d'infra, avec `codegraph init`.
- `launch.ps1`, à la racine et dans le projet.
- `setup-workstation.ps1` : Node 24 au moins (la LTS de winget) et pnpm 10 au moins, installé par winget : Node 25 et suivants ne livrent plus corepack. Chaque projet fixe sa version de pnpm par `packageManager`.
- Options de `template-react` : `api` (`openapi` · `none`), `auth` (`none` · `forward-auth` · `oidc`), `google`, `realtime`.

**Tests et critère de sortie**
- Un projet « React seul » est généré, lancé et passe le doctor. **Biome tourne avec la config du module `react`** et la valide sur du vrai code.
- Une feature y est développée selon le circuit de la phase 4.
- On change de thème, de palette et de mode dans le *playground*. Le projet généré prend le thème choisi à sa création.
- Le sélecteur de palette et de mode, fourni par `@marblestudio/ui` pour l'en-tête des apps (cadrage §11), est **reporté** pour clore la phase sans attendre ce composant : il ne fait pas partie du critère de sortie, et sa phase reste à fixer ([#34](https://github.com/etienneamiche/services/issues/34) en garde le suivi).
- Le projet généré est **`demo-stack`**, dépôt privé : il deviendra l'app de test de H1 en phase 6.

**Bilan (2026-12-06)**
- **`libs`** ([libs#2](https://github.com/etienneamiche/libs/pull/2) à [libs#15](https://github.com/etienneamiche/libs/pull/15)) : l'espace pnpm `node/` et `@marblestudio/ui`, avec les composants shadcn communs, le `FeedbackButton` indisponible tant que `feedback` n'existe pas, les formulaires (`Form` sur react-hook-form, `Select`, `Checkbox`, `RadioGroup`, `Switch`) et trois designs : `tech` (angles coupés, mono en majuscules, six palettes), `app` (doux et éditorial, quatre palettes) et `spare` (le shadcn standard, qui importe une palette par `pnpm import:palette`). Un test vérifie les contrastes de chaque palette. Le *playground* change de thème, de palette et de mode en local. Chaque design a été relu avec le skill `impeccable` avant sa PR.
- **`template-react` [v0.1.0](https://github.com/etienneamiche/template-react/releases/tag/v0.1.0)** : le socle « React seul » (TanStack Router, i18n, `/config.js` validé par zod, react-hook-form + zod, Vitest, Playwright et axe), la question `theme`, et les questions cachées `has_backend`, `api` et `auth`, qui refusent ce qui arrive en phase 6. `@marblestudio/ui` s'installe en copie locale injectée jusqu'à sa publication : un lien chargeait le React de `libs` et cassait les hooks dans Vitest.
- **Harness [v0.6.0](https://github.com/etienneamiche/harness/releases/tag/v0.6.0)** : le module `react` contrôle `frontend/` et `node/` à chaque fin de tour (Biome, `typecheck`), et pose `scripts/launch.ps1`, construit depuis les modules. Installé dans `libs` et `template-react`.
- **Dans `services`** : `setup-workstation.ps1` installe Node 24+ et pnpm 10+ ([services#27](https://github.com/etienneamiche/services/pull/27)) ; `new-project.ps1` et `launch.ps1` ([services#32](https://github.com/etienneamiche/services/pull/32)).
- **Critère de sortie** : `demo-stack` a été généré par `new-project.ps1` (dépôt privé, `develop` par défaut, labels, Project, `repos.yaml`), passe le doctor avec ses autotests, et `launch.ps1 demo-stack` le sert avec le thème `app`. La page `/demo` (prévue d'abord : la version dans le pied de page) y a été développée en session interactive, de `/idea` à la fusion par `git-ops` après une revue `auditor` ([demo-stack#2](https://github.com/etienneamiche/demo-stack/pull/2)).
- **Réserves** :
  - `/review` n'a pas tourné pendant la feature de `demo-stack` : `/feature` devait le lancer avant de rendre la main, et la session qui l'a menée n'est plus là pour dire pourquoi ;
  - le projet généré n'a ni `scripts/test.ps1` ni `scripts/lint.ps1`, que les conventions annoncent : `/ship` a donné les commandes `pnpm` à la place. Ces fichiers communs arrivent avec ceux de la phase 6 ;
  - le premier commit de `/ship` a été refusé par `git-guard` : `git-ops` avait créé le fichier du message dans la même commande que le commit, et le hook, qui lit ce fichier avant l'exécution, l'a trouvé vide. Le commit est passé en deux appels ;
  - le sélecteur de palette et de mode est reporté ([#34](https://github.com/etienneamiche/services/issues/34)) ;
  - `template-react` n'a que `api: none` et `auth: none` : `api: openapi`, `auth` (`forward-auth`, `oidc`) et `google` passent en phase 6, avec le premier backend ; `realtime` (SignalR) passe en phase 13, avec le serveur du jeu multijoueur.
- **Leçons** :
  - Claude Code a désormais un `/ship` intégré, qui masque celui du harness. `"skillOverrides": { "ship-local": "off" }` dans `~/.claude/settings.json` le désactive, sans toucher à `/steward` ; un nouveau poste doit le recevoir ;
  - Biome 2.6 formate aussi le YAML, et Copier écrit entre guillemets simples un `_commit` fait de chiffres : le fichier de réponses de Copier est exclu du format ([template-react#4](https://github.com/etienneamiche/template-react/pull/4)) ;
  - une condition `-Skip` de Pester se calcule à la découverte des tests, jamais depuis une variable posée dans `BeforeAll` : sinon les tests disparaissent sans erreur ([harness#93](https://github.com/etienneamiche/harness/pull/93)).

---

## Phase 6 — .NET et secrets de dev ✅

**Livrables**
- `template-dotnet` : minimal APIs en tranches verticales (ADR 0001), test d'architecture NetArchTest.
- Les options `postgres` (Docker en local, migrations DbUp par le migrateur commun de `libs` (ADR 0002), `scripts/db.ps1` pour `db-ops`) et `auth`, avec un utilisateur fictif en local.
- Les options de `template-react` qui demandent un backend : `api: openapi` (client Orval et TanStack Query, généré depuis la spécification OpenAPI du back), `auth` (`forward-auth`, `oidc`) et `google`.
- **Dans `libs`** : `MarbleStudio.Hosting` (logs, OpenTelemetry, Problem Details, sondes, validation, authentification, `ICurrentUser`, permissions, impersonation, `ServiceResult<T>`), et l'**exécutable de migration DbUp** (image commune). **Publiés par la CI de `libs`**, avancée de la phase 10 : les paquets sur **npm et nuget.org** en *trusted publishing* (cadrage §14), l'image de migration sur GHCR, rendue publique. Ces registres se lisent sans jeton : ni la CI des apps ni le profil `dev` n'ont besoin d'un secret pour les installer. `release-lib.ps1` (cadrage §14) tague un paquet, et la CI le publie. La portée npm `@marblestudio` se réserve avant la première publication, et le préfixe NuGet `MarbleStudio` se demande à nuget.org, qui peut le refuser. Si le *trusted publishing* d'un registre exige un paquet qui existe déjà, sa première version se publie à la main.
- **Les secrets de dev** : `homelab/secrets/dev/<app>.sops.yaml`, injectés par `launch.ps1` via `sops exec-env`. Les scripts `secret-new.ps1` (valeur générée, jamais affichée, utilisable par un agent) et `secret-set.ps1` (saisie masquée par toi).
- `setup-workstation.ps1` : SDK .NET 11 et outil `csharp-ls` (pour le plugin `csharp-lsp`). La phase cible .NET 11 : une version STS, supportée aussi longtemps que .NET 10 LTS.
- `new-project.ps1` : les archis de la phase 6, avec `-Auth` et `-Google`, et l'option `-Add <brique>`, qui ajoute une brique à un projet existant (cadrage §3). `update-project.ps1` met à jour les briques d'un projet ; template-react et template-dotnet v0.4.0 enregistrent leurs réponses de liaison.
- **Une CI minimale des apps**, avancée de la phase 10. Comme tout fichier commun à la racine d'une app, son workflow vient du harness (cadrage §3). À chaque tag, il construit les images de l'app (front, back, migration) et les pousse, privées, sur GHCR. Il installe les paquets de `libs` depuis npm et nuget.org, sans jeton, et pousse avec le `GITHUB_TOKEN` du workflow (`permissions` : `contents: read` et `packages: write`). Ni tests, ni PR dans `homelab` : ils restent en phase 10. Livrée par le harness v0.7.0 et les Dockerfiles de template-react et template-dotnet v0.6.0.
- **La mise à jour des paquets npm et NuGet**, avancée elle aussi de la phase 10 : chaque lundi, Renovate ouvre ses PR dans `libs`, les templates et les apps, et les contrôles du dépôt tournent sur chacune (cadrage §8.1). Livrée par le harness v0.7.1.
- **Les conventions du module `dotnet` du harness selon l'ADR 0001** : des minimal APIs en tranches verticales, comme `template-dotnet`. Livrées par le harness v0.7.2.

**Tests et critère de sortie.**
- Les combinaisons « .NET seul », « .NET + BDD », « .NET + React », « .NET + React + BDD » et « … + auth » sont générées, lancées et passent le doctor. Les fronts avec backend sont générés avec `api: openapi`, et leur client, généré depuis la spécification OpenAPI du back, appelle l'API en local.
- `google` est généré et compile avec `auth: oidc` ; la connexion Google réelle attend la phase 11, où elle passe dans le back : Authelia, le SSO du homelab, ne la propose pas.
- **`analyzers.globalconfig` tourne sur du vrai code.**
- **Aucun fichier de secret en clair** n'apparaît sur le disque pendant leur exécution.
- Un agent crée un secret par `secret-new.ps1` sans que sa valeur apparaisse dans la conversation.
- Un tag de chaque paquet de `libs` le publie sur son registre par la CI, et l'image de migration sur GHCR se tire sans jeton.
- **L'app de test de H1** (React + .NET + Postgres, dépôt privé) est générée par les templates : `demo-stack`, créée en « React seul » en phase 5, reçoit le back et la base par `new-project.ps1 -Add`, et un tag pousse ses images privées sur GHCR, construites avec les paquets de `libs` publiés sur npm et nuget.org.

**Bilan (2026-12-18)**
- **`libs`** : `MarbleStudio.Hosting` [0.4.1](https://github.com/etienneamiche/libs/pull/36) (logs, OpenTelemetry, Problem Details, sondes, validation, `ServiceResult<T>`, authentification `forward-auth`, `oidc` et `local`, permissions, impersonation) et le migrateur commun 0.1.0, dont l'image se tire sans jeton. `@marblestudio/ui` [0.1.1](https://github.com/etienneamiche/libs/pull/43) est la première version de `ui` publiée par la CI. Les trois paquets partent maintenant d'un tag, sans jeton stocké ; npm attend en plus l'approbation du mainteneur.
- **`template-dotnet` [v0.6.1](https://github.com/etienneamiche/template-dotnet/releases/tag/v0.6.1)** et **`template-react` [v0.6.1](https://github.com/etienneamiche/template-react/releases/tag/v0.6.1)** : les options `postgres`, `auth`, `api: openapi` et `google`, et les Dockerfiles de leurs images.
- **Harness, de v0.6.1 à [v0.7.2](https://github.com/etienneamiche/harness/releases/tag/v0.7.2)** : le lancement groupé du front, du back et de la base, les secrets de dev par `sops exec-env`, `scripts/db.ps1`, la publication des paquets de `libs`, les images des apps à chaque tag, les mises à jour de paquets chaque lundi, et les conventions `dotnet` réécrites selon l'ADR 0001.
- **Dans `services`** : `secret-new.ps1` et `secret-set.ps1` ([services#49](https://github.com/etienneamiche/services/pull/49)), les archis de la phase, en dix combinaisons essayées en réel ([services#65](https://github.com/etienneamiche/services/pull/65)), `new-project.ps1 -Add` et `update-project.ps1`.
- **Critère de sortie** : `demo-stack` a reçu le back et la base par `-Add`, et son tag v0.1.0 a poussé ses trois images privées sur GHCR. `analyzers.globalconfig` tourne sur du vrai code : `template-dotnet` le branche sur chaque projet, avertissements traités en erreurs, et le back de `demo-stack` se construit sans aucun ; la réserve de la phase 3 est levée. Un secret créé par `secret-new.ps1` puis injecté par `launch.ps1` n'a été ni affiché, ni écrit en clair sur le disque (essai dans une racine jetable, [services#49](https://github.com/etienneamiche/services/pull/49)). Le doctor de l'écosystème ne relève aucun échec dans les dépôts. Ses avertissements : le harness en retard d'une version ou plus (`homelab`, `project-ideas`, `harness-sandbox`, `libs` et les deux templates) et l'index codegraph absent de cinq d'entre eux.
- **Réserves** :
  - les secrets de dev ont été essayés de bout en bout dans une racine jetable, jamais avec un vrai secret de `homelab` ;
  - la vraie connexion par le SSO (Authentik était prévu, c'est Authelia depuis le 2026-12-24) et par Google attend la phase 11 ;
  - le passage du lundi de Renovate n'a pas encore tourné sur son horaire (premier le 2026-12-21) : ses PR ont été éprouvées par des lancements à la main ;
  - GHCR refuse le premier envoi d'un nouveau paquet : il a fallu relancer trois fois les images de `demo-stack`. Depuis la v0.8.0 du harness, le workflow retente deux fois ;
  - pnpm 12 attend, dans `libs` et `template-react` ensemble ;
  - les conventions annoncent `scripts/test.ps1`, `lint.ps1` et `build.ps1`, que le harness ne livre pas. Tranché en phase 8 (harness v0.8.0) : ils sont propres au projet, et facultatifs, sauf `scripts/test.ps1` dans un template, où `checks.yml` l'exige ;
  - `age` manque sur le poste principal. Le doctor s'arrêtait net sur ce cas au lieu de le signaler : c'est corrigé.
- **Leçons** :
  - un test vert sous Windows ne prouve rien sous Linux : Hosting 0.4.0 n'a jamais été publiée, à cause d'un avertissement que l'hôte n'écrit que sous Linux ;
  - en gitflow, le bouton de fusion de GitHub squashe par défaut, et `develop` perd alors le tag de la release. Les PR de release et de report passent par `merge-pr.ps1 -Strategy merge` ;
  - la suite complète du harness (40 minutes) ne se lance que si un hook, une règle ou une question de Copier change ; les corrections de texte se groupent, avec un seul audit de suivi ;
  - Copier rend une question cachée (`when: false`) avec sa valeur par défaut dans les deux versions de sa fusion : une réponse de liaison doit être enregistrée.

---

## Phase 8 — Mises à jour et propagation ✅

**Livrables**
- `harness-status.ps1`, `harness-sync.ps1` et `template-sync.ps1`.
- Les `_migrations` de Copier.
- `/upstream` et le hook `structural-watch`.
- `audit.ps1`.

**Tests et critère de sortie**
- On publie une version de harness contenant une migration (renommage d'un fichier) et on la propage à **trois projets** : les PR sont correctes et la migration s'est appliquée.
- Un bloc structurel modifié dans un projet remonte jusqu'au template par `/upstream`, puis redescend dans les autres projets.

**Bilan (2026-12-22)**
- **Harness [v0.8.0](https://github.com/etienneamiche/harness/releases/tag/v0.8.0)** : `/upstream`, la première migration de Copier (`.harness/agents/` devient `.harness/conventions/`), et une mise à jour de projet fiable de bout en bout.
- **Dans `services`** : `harness-status.ps1` et `harness-sync.ps1` ([services#74](https://github.com/etienneamiche/services/pull/74)), `template-sync.ps1` ([services#77](https://github.com/etienneamiche/services/pull/77)) et `audit.ps1` ([services#78](https://github.com/etienneamiche/services/pull/78)).
- **Critère de sortie, propagation** : la v0.8.0 a été proposée à sept dépôts par `harness-sync.ps1`. La migration s'est appliquée dans chacun, et `auditor` a approuvé les sept PR. Une seule s'est arrêtée en route, dans `project-ideas`, sur deux conflits finis à la main : la mise en forme des réglages de Claude Code, et le manifeste du harness.
- **Critère de sortie, `/upstream`** : les source maps cachées du front sont nées dans `demo-stack` ([demo-stack#21](https://github.com/etienneamiche/demo-stack/pull/21)), sont remontées dans le template ([template-react#28](https://github.com/etienneamiche/template-react/pull/28), v0.7.0), puis redescendues. Dans `demo-stack`, la mise à jour ([demo-stack#23](https://github.com/etienneamiche/demo-stack/pull/23)) ne touche plus à aucun des deux fichiers remontés, seulement au numéro de version et à une phrase de doc : l'écart a disparu. Une seconde app, créée en v0.6.1, a reçu le changement sans conflit.
- **Réserves** :
  - `demo-stack` est la seule vraie app : la redescente vers une autre a été essayée sur une app jetable ;
  - `template-sync.ps1 -Name` annonce aussi les briques déjà à jour, et le script laisse des liens de `node_modules` derrière lui sous Windows ([services#82](https://github.com/etienneamiche/services/issues/82)) ;
  - garder les source maps dans les images est un compromis qui attend son ADR ([services#83](https://github.com/etienneamiche/services/issues/83)) ;
  - un dépôt sans front ni back reçoit des workflows inutiles, et son contrôle échoue ([harness#161](https://github.com/etienneamiche/harness/issues/161)).
- **Leçons** :
  - un changement qui remonte se vérifie sur l'image, pas seulement sur le build : avec le seul réglage de Vite, le code source du front était téléchargeable ;
  - une relecture lancée par `claude -p` peut finir sans verdict (limite d'usage, veille du poste) : seul le commentaire publié sur la PR fait foi.

---

## Phase 9 — Harness racine, architecte et démarrage de projet ✅

**Livrables**
- Le harness racine (`kind: root`), avec les skills `/doctor` et `/audit-all`.
- `build-catalog.ps1`, le catalogue, `rules.md` et les premiers ADR.
- L'agent `architect` et `/start-project`, étapes 1 à 6 (l'étape 7 attend la phase 11). `/start-project <n>` part de la page d'une idée de `project-ideas`, et la passe en `lancée`.
- `/evolve`.
- `/integrate`, essayé sur **un de tes sites existants** (cadrage §19).

**Tests et critère de sortie**
- Un vrai projet est démarré par `/start-project`. On obtient : les propositions d'architecture et d'infra, la roadmap, et les issues avec leurs liens dans `ROADMAP.md`.
- Un besoin non couvert déclenche bien `/evolve`.
- Un site existant reçoit son rapport `INTEGRATION.md`.

**Bilan (2026-12-26)**
- **Harness [v0.9.0](https://github.com/etienneamiche/harness/releases/tag/v0.9.0)**, installé aussi à la racine : `/start-project`, `/evolve`, `/integrate`, `/audit-all` et `/doctor`. Dans `services` : le catalogue ([services#90](https://github.com/etienneamiche/services/pull/90)) et les issues ouvertes depuis la roadmap ([services#92](https://github.com/etienneamiche/services/pull/92)).
- **`/start-project`** : `cockpit`, le tableau de bord des PR, est né de l'idée 8. Son dépôt a ses docs, sa roadmap et 7 issues liées ; ses tests passent dès la création.
- **`/evolve`** : une app privée avec un back ne pouvait pas passer par Authelia. Le besoin a donné une PR sur le chart commun, dans `homelab`.
- **Réserves** :
  - `/integrate` n'a été essayé que sur un petit site factice, écrit pour l'occasion. Ce critère de sortie est levé pour ne pas retarder la suite : le rapport d'un vrai site attend que tu en choisisses un ([services#102](https://github.com/etienneamiche/services/issues/102)) ;
  - les trois skills ont été suivis pas à pas dans une session déjà ouverte, sans être lancés par leur commande (même issue).
- **Leçon** : quand la décision est déjà écrite quelque part, un nouvel ADR ne fait que la répéter. `/evolve` passe alors directement à l'issue.

---

## Phase 10 — CI/CD ✅

**Livrables**
- Les workflows réutilisables dans `harness` : build, tests, lint, gitleaks, `harness-check` et doctor au niveau dépôt.
- **La protection côté GitHub**, seule vraie garantie face à un contournement délibéré des hooks (mot cité, alias, `curl` avec un jeton : recommandation de la revue `auditor` de la PR harness #1). Un *ruleset* sur `main` de chaque dépôt public (gratuit), `harness`, les templates, `libs` et `feedback`, et sur `develop` pour `feedback`, en gitflow. Il impose :
  - la PR ;
  - la CI verte ;
  - **un contrôle de statut « auditor »**, que la revue `/audit-pr` publie sur le commit revu.

  `homelab` et les apps, privés, gardent leur limite connue, faute de protection de branche gratuite : seuls le harness et la revue `auditor` les protègent.
- Le gitflow des apps, avec les images publiées, privées, sur GHCR. La CI complète des apps (build, tests, lint, gitleaks) remplace la CI minimale de la phase 6.
- Le *playground* sur GitHub Pages. La publication de `libs` sur npm et nuget.org est déjà en place depuis la phase 6.
- **La CI de `harness`** : génération de chaque archi, build, tests et Pester en `-Deep`.
- Renovate, en place depuis la phase 6 pour npm et NuGet, s'étend aux images de base, aux actions GitHub et aux charts, et fusionne seul les correctifs et les dépendances de dev quand la CI est verte.
- **Des runners GitHub Actions auto-hébergés** sur le cluster k3s de la maison, si les 2 000 minutes mensuelles des dépôts privés ne suffisent plus. Leur facturation sur GitHub Free est à revérifier avant de les installer.
- `/release` complet : la PR de version dans `homelab`.

**Critère de sortie**
- Une release d'app produit son image et ouvre sa PR dans `homelab`.
- Une PR Renovate passe et est fusionnée automatiquement.
- La CI de `harness` refuse une release qui casse une archi.

**Bilan (2026-12-26)**
- **La CI** : `checks.yml` tourne sur chaque PR (build, tests, lint, gitleaks, doctor). Celle de `harness` génère et teste chaque archi, sur Linux et, pour deux scénarios, sur Windows. Le contrôle exigé sur `main` dépend de tous ces essais : une archi cassée bloque la fusion. Ce refus n'a pas été provoqué exprès.
- **La protection de `main`** : `harness`, `libs` et les deux templates exigent la PR, la CI verte et le statut `auditor` (`scripts/github-setup.ps1`). Sans revue, GitHub refuse la fusion : constaté sur deux PR.
- **Release d'une app** : la v0.2.2 de `demo-stack` a publié ses trois images, puis `open-version-pr.ps1`, le dernier pas de `/release`, a ouvert la PR de version dans `homelab`. Le skill a été suivi pas à pas.
- **Renovate** : une PR de correctifs s'est fusionnée seule ([libs#52](https://github.com/etienneamiche/libs/pull/52)). Ses contrôles avaient dû être lancés à la main ; la [v0.9.1](https://github.com/etienneamiche/harness/releases/tag/v0.9.1) corrige ce défaut.
- **Le *playground*** est [en ligne](https://etienneamiche.github.io/libs/).
- **Écarts avec le plan** :
  - pas de GitVersion, prévu au départ : git-cliff calcule déjà la version depuis les commits, et `/release` la fait valider ;
  - pas de runners auto-hébergés : le quota gratuit n'a encore bloqué aucun dépôt ;
  - les actions GitHub ne sont pas suivies par Renovate ; les charts le sont par celui de `homelab`.
- **Leçon** : un contrôle « déjà fait » se juge à son résultat, pas à son existence. GitHub crée pour les PR de Renovate un passage qu'il ne lance pas.

---

## Phase 11 — Ce qui dépend de la plateforme k3s

*Attend que H1, la plateforme du homelab, soit terminée.*

**Livrables**
- `/start-project` étapes 7 et 8 : PR d'infra et v0 déployée.
- La connexion Google d'une app publique, gérée par son back : dans `MarbleStudio.Hosting`, puis dans les deux templates, où elle remplace l'option `google` actuelle, sans effet avec Authelia.
- Le service `feedback` (Turnstile, limite de débit, contenu expurgé, GitHub App).
- `services-map` et `/map-infra`. `services-map` remplace la page d'état locale (`scripts/build-site.ps1`). D'ici là, cette page reste sur le poste, car elle contient les adresses du homelab. Dès H1, elle peut être servie sur le réseau privé, par Tailscale sur `edge-01`, jamais publiquement.
- `/homelab` lit l'état réel de l'infra (`kubectl`, `argocd`), en lecture seule. `infra-guard` n'est installé que dans `homelab` (le module `infra` est réservé aux dépôts de type `infra`) : une session ouverte à la racine de `services` n'a pas cette garde. Cette phase choisit entre une règle de lecture seule à la racine et une lecture lancée depuis `homelab`.

**Critère de sortie**
- Un projet démarré par `/start-project` tourne sur le cluster.
- Un signalement envoyé depuis cette app crée une issue expurgée sur son dépôt.
- Une app privée générée avec `auth` connecte un utilisateur par Authelia, et une app publique par Google, dans son back.

---

## Phase 12 — Révision du harness à l'usage

*Attend la fin de la phase 11 : le harness a alors servi sur une app exposée, avec la CI/CD complète. On corrige des défauts constatés, pas supposés. D'ici là, chaque gêne se note dans une issue `harness-update` du dépôt `harness`.*

**Livrables**
- **Le relevé des défauts réels**, tiré de `/retro`, des verdicts d'audit et des issues `harness-update` : demandes d'accord inutiles, audits trop longs, règles ignorées, constats répétés. L'utilisateur choisit ceux à corriger ; rien d'autre ne change.
- **L'allègement des prompts** (agents, skills, conventions) avant tout ajout : doublons et consignes devenues inutiles.
- **La mise à jour pour le modèle du moment**, dans le dépôt `harness`, avec le skill `/claude-api` et le guide de prompting de ce modèle : « Corrige uniquement le comportement que je confirme. » Pour Opus 5.6, c'est [cette page](https://platform.claude.com/docs/fr/build-with-claude/prompt-engineering/prompting-claude-opus-5-6) ; elle vise surtout les applications qui appellent l'API, et ses textes ne s'ajoutent pas tels quels à Claude Code. Le modèle et l'effort de chaque agent sont revus.
- **Une comparaison avant et après** sur les mêmes tâches (une PR à auditer, une petite feature) : qualité, durée, coût. Puis une version du harness, propagée à tous les dépôts.

**Critère de sortie**
- Chaque défaut retenu ne se reproduit plus sur sa tâche d'essai.
- Aucun garde-fou n'est affaibli : les tests des hooks et des règles passent, et une tâche où l'agent doit s'arrêter le fait encore.

---

## Phase 13 — Jeu multijoueur

*Attend que le système soit éprouvé et qu'une première app soit exposée : fin de la phase 11 et de H1.*

**Livrables.** `template-game-multi`, selon le module `game` :
- serveur SignalR qui fait autorité, avec les règles en fonctions pures (`Apply`) ;
- salles avec une file par salle, des codes courts et la reconnexion ;
- joueurs invités, et connexion par Google en option, dans le back ;
- sauvegardes de partie versionnées (option `postgres`) ;
- client React avec rendu DOM + CSS, et contrats générés depuis le C#.

Dans `template-react` : l'option `realtime` (`signalr`), un client SignalR typé, pour les apps comme pour le jeu.

**Critère de sortie.**
- Deux navigateurs jouent ensemble en local.
- Une partie survit à un redémarrage du serveur grâce à sa sauvegarde.
- Le projet passe le doctor.

---

## Piste homelab

L'infra a sa propre roadmap, dans `homelab/docs/03-roadmap.md` (dépôt privé). Ses détails n'ont pas leur place ici (cadrage §2) : cette section ne porte que ses phases, notées **H0 à H5** pour ne pas les confondre avec celles de `services`, et leurs dépendances avec elles.

| Phase | Thème | Dépend de | État |
|---|---|---|---|
| H0 | Hyperviseur `pve-01` | — | ✅ Trois points reportés : les relevés de réception (avant la fin du droit de retour), la première sauvegarde réelle (avec le premier invité, en H1) et le test du runbook sur `pve-99` |
| H1 | Plateforme : un cluster k3s, le VPS en relais, GitOps, une app privée et une app de test publique | H0, phase 4, module `infra` installé dans `homelab` ; phase 6 pour l'app de test | En cours : étapes 1 à 11 sur 11. Reste l'essai de reconstruction, reporté |
| H2 | Données et médias | H1 | — |
| H3 | Réseau, sécurité et supervision | H2 | — |
| H4 | IA locale | H1 | — |
| H5 | Domotique | H3 | — |

Le compteur d'étapes de la phase en cours se tient dans `homelab/docs/03-roadmap.md` : ses étapes sont la première liste numérotée de la section de la phase, et une étape faite commence par ✅. La page d'état le lit, et signale un écart avec celui de ce tableau. Elle compte une machine comme construite quand le titre en gras d'une étape faite la nomme entre accents graves.

**Où en est H1.** Ses 11 étapes sont faites, app de test publique comprise. Il reste un critère de sortie : dérouler une fois la reconstruction de bout en bout. L'app de test reste en ligne jusqu'à cet essai, puis elle est supprimée.

**Dans `homelab` :**
- le harness, de type `infra`, est installé, comme dans les autres dépôts. `homelab` est privé et sans protection de branche gratuite : `git-guard` y protège `main`, chaque PR reçoit une revue `auditor`, et **aucun agent ne fusionne** (`merge-pr.ps1` refuse les PR de `homelab`). C'est toi qui fusionnes, à la main ;
- le **module `infra`** du harness (depuis v0.4.0), installé dans `homelab` par `copier update` : conventions pour Ansible, OpenTofu, les manifestes Kubernetes et SOPS, lint d'Ansible, d'OpenTofu et des manifestes, et la règle `infra-guard`, qui demande l'accord de l'utilisateur, par un code tapé dans le chat, avant une action (`tofu apply`, `ansible-playbook`, `kubectl apply` et `delete`, `helm upgrade`, `argocd app sync`). C'est une garde au mieux, que des détours déclarés contournent (alias, action hors des programmes d'infra par `ssh`, `scp` ou `rsync`).

**Ce que H1 ne livre pas**, parce que `services` le livre : les templates d'application et la CI minimale des apps et de `libs` (phases 5 et 6), la CI complète des apps et les mises à jour automatiques des images et des charts (phase 10), le déploiement d'une app créée par `/start-project` et `services-map` (phase 11). H1 se valide avec deux apps : une app existante, privée, sur le VPN, et l'app de test publique (front, back et base), générée par les templates, puis supprimée : son déploiement, sa base, sa route publique, ses images sur GHCR, son dépôt `demo-stack` et son entrée dans `repos.yaml`.

---

## En réserve

Des sujets écartés volontairement, à reprendre plus tard par `/evolve`.

| Sujet | Décidé le | Pourquoi plus tard |
|---|---|---|
| **Jeu d'action en temps réel, avec un client lourd** : seule la partie serveur serait dans l'écosystème (boucle à fréquence fixe, prédiction côté client) | 2026-10-14 | Complexité sans commune mesure avec les jeux au tour par tour et le temps réel léger |
| **Coffre-fort de secrets hébergé** (OpenBao) | 2026-10-14 | Inutile pour un seul humain ; à reprendre s'il y a plusieurs personnes ou un besoin de rotation automatique |
| **Relais Redis pour SignalR** (plusieurs instances d'une app) | 2026-10-14 | Une instance suffit tant que la charge le permet |
| **Rust comme langage de backend** (axum), à côté de .NET | 2026-12-02 | Gain de mémoire modeste face à .NET en Native AOT, et pas d'équivalent officiel de SignalR. À essayer sur une app isolée, une fois les templates .NET stables |
| **Python** : `template-python` (module léger, option `jobs`), l'archi « Python + React (jobs) », `marblestudio-hosting` dans `libs` et sa publication sur PyPI. Le module `python` du harness (phase 3) reste tel quel | 2026-12-07 | Aucune app n'en a l'usage. À reprendre dans la phase qui suit celle en cours dès qu'une app en a besoin |
