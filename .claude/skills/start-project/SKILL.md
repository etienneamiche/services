---
name: start-project
description: Démarre un nouveau projet de bout en bout dans l'écosystème services — spécification, architecture en 2 ou 3 propositions tirées du catalogue, roadmap en versions et en features, infra (exposition, auth, base, mémoire), puis création du dépôt par new-project.ps1 et une issue par feature. Part d'une idée de project-ideas (son numéro) ou d'une description, fait valider chaque document, et reprend un démarrage interrompu depuis drafts/. À utiliser dès qu'on veut lancer, créer ou commencer une app — « /start-project 7 », « /start-project un suivi de factures », « on lance l'idée 4 », « crée le projet wiki », « où en est le démarrage du wiki ? ». Pas pour noter une idée à garder pour plus tard (/project-idea), une fonctionnalité d'un projet existant (/idea), y ajouter un front ou un back (new-project.ps1 -Add), ni reprendre un site développé ailleurs (/integrate).
argument-hint: "<n° d'idée | description | nom d'un brouillon>"
---

# /start-project

Un projet est **défini avant d'être créé** : tant que rien n'existe, changer d'avis ne coûte rien. Quatre documents se valident l'un après l'autre dans `drafts/<app>/`, puis un script crée le dépôt et ses issues.

`architect` conçoit et n'écrit rien. La session pose les questions, relit, écrit les brouillons. L'**utilisateur** valide. Les scripts créent.

| Étape | Document | Validé par |
|---|---|---|
| 1. Spécification | `SPEC.md` | l'utilisateur |
| 2. Architecture | `ARCHITECTURE.md` | l'utilisateur, parmi 2 ou 3 propositions |
| 3. Roadmap | `ROADMAP.md` | l'utilisateur |
| 4. Infra | `INFRA.md` | l'utilisateur |
| 5 et 6. Dépôt et issues | `AGENTS.md` (spécificités) | l'accord sur l'ensemble |

**Mode essai** : si l'utilisateur demande un essai ou « sans publier », les brouillons s'écrivent comme d'habitude, et l'étape 5 se lance avec `-Local` : ni dépôt GitHub, ni issue, ni `repos.yaml`. L'idée garde son statut.

**L'utilisateur délègue les choix** (« choisis pour moi ») : suivre la recommandation à chaque étape sans attendre, et lister dans le compte rendu chaque choix fait à sa place. La création du dépôt demande quand même un accord explicite, donné d'avance ou à l'étape 5.

**Rien ne part sur GitHub sans accord** : ni dépôt, ni issue, ni PR, ni statut d'idée. `services` et `harness` sont publics : une issue, une PR ou un commit n'y cite rien de `SPEC.md`, d'`INFRA.md`, ni d'un dépôt privé.

## 0. Préparer

1. **Reprendre ou commencer.** `drafts/<app>/` existe : lire ses documents, dire où le démarrage s'est arrêté, et reprendre au premier qui manque. Ne jamais réécrire un brouillon validé sans le demander.

   **Pas de brouillon, mais le dossier `<app>/` existe et son dépôt est sur GitHub** (`gh repo view <propriétaire>/<app>`) : la création s'est peut-être arrêtée après l'envoi, ses brouillons déjà rangés dans le dépôt. Ne pas relancer `new-project.ps1`. Lire `SPEC.md` et `ROADMAP.md` du projet, dire ce qui est fait et ce qui manque (rien, si tout y est : le dire et s'arrêter), puis reprendre dans cet ordre :
   - l'entrée de `repos.yaml`, sans laquelle les autres scripts refusent le projet : absente, elle se reconstitue **depuis le projet**, dans la forme des autres entrées. L'archi, l'auth, le thème et les ports se lisent dans les `.copier-answers.*.yml` de `frontend/` et de `backend/`, et le port de la base dans `backend/compose.yaml` ; un port ne se choisit jamais. La faire valider, puis contrôler avec `scripts/harness-doctor.ps1`, qui compare les ports ;
   - les labels et le Project : `scripts/github-setup.ps1`, qui ne refait que ce qui manque. Avant les issues, qui ont besoin du label `feature` ;
   - les issues : `scripts/publish-roadmap.ps1 -Name <app>`, qui ne double rien, puis `ROADMAP.md`, où il vient d'écrire leurs numéros, par une PR du projet vers `develop` ;
   - la publication de `repos.yaml`, puis le statut de l'idée (étape 5).

   Un dossier sans dépôt sur GitHub est un essai local (`-Local`) ou un reste : le dire, et demander quoi en faire. Une entrée de `repos.yaml` sans dossier est un projet pas encore cloné : proposer `scripts/pull-all.ps1`.
2. **La source.**
   - Un numéro : la ligne de `project-ideas/IDEAS.md` et sa page. Sans page, proposer `/project-idea page <n>` d'abord. Une idée `lancée` a déjà son dépôt : le dire et s'arrêter. Une idée `abandonnée` ou `en pause` : demander confirmation.
   - Une description : chercher une idée proche dans `IDEAS.md`, et proposer d'en partir.
3. **Le nom** : minuscules, chiffres et tirets, court. Il devient celui du dépôt, de la base et du domaine : le faire confirmer. Pour un projet qui commence, il ne doit être ni dans `repos.yaml`, ni dans le dossier (point 1).
4. **Le catalogue** : `pwsh -NoProfile -File scripts/build-catalog.ps1` refait `docs/catalog/CAPABILITIES.md`, après avoir proposé `scripts/pull-all.ps1` si les clones datent. S'il sort en code 1, le catalogue est incomplet : citer ses avertissements, l'archi et l'infra en dépendent. `docs/catalog/rules.md` est écrit à la main et versionné : absent, le clone de `services` n'est pas à jour. Proposer de mettre le clone à jour. On peut aussi continuer sans ce fichier, en écrivant dans le compte rendu que les règles d'affectation et la marge de mémoire n'ont pas été vérifiées.
5. **L'état des dépôts.** `architect` a les outils d'écriture, et doit seulement répondre. Noter l'état de la racine **et de chaque clone**, que Git ne montre pas depuis la racine, par l'outil PowerShell, et le comparer après chaque appel :

   ```
   @('.') + (Get-ChildItem -Directory | Where-Object { Test-Path (Join-Path $_ '.git') }).Name | ForEach-Object { "== $_"; git --no-optional-locks -C $_ status --porcelain --untracked-files=all }
   ```

   À la racine, un fichier hors de la liste blanche du `.gitignore` n'apparaît pas, `drafts/` compris : une comparaison sans écart ne prouve pas tout. `drafts/` se contrôle à la lecture : la session seule y écrit.

## 1. La spécification

Poser **seulement les questions que la source laisse ouvertes**, numérotées, dans un seul message, chacune avec une réponse proposée ; puis attendre. Couvrir : l'objectif, qui s'en sert et depuis où, ce que fait la première version, ce qui est hors périmètre, les données (d'où elles viennent, leur volume, ce qui se passe si on les perd), les services tiers, les contraintes.

Rédiger ensuite `SPEC.md` : objectif, utilisateurs et usages, périmètre par version, hors périmètre, données et volumétrie, contraintes et sécurité, questions ouvertes. **Le quoi, pas le comment** : aucune techno, sauf une contrainte de l'utilisateur. Un service tiers, une API ou un quota dont tout dépend se vérifie sur le web. **Faire valider `SPEC.md`** avant de passer à l'architecture.

## 2. L'architecture

Appeler le subagent `architect`, **sans paramètre `model`** :

```
Propose l'architecture de <app>. Lis drafts/<app>/SPEC.md, docs/catalog/CAPABILITIES.md, docs/catalog/rules.md et docs/adr/.
Rends 2 ou 3 propositions vraiment différentes, dont la plus petite qui répond au besoin. Pour chacune : archi (une de celles
du catalogue), options des templates, auth, thème, paquets de libs, composants et flux, modèle de données, avantages,
inconvénients, coût d'entretien. Puis ta recommandation, et ce que le catalogue ne couvre pas, avec la version du projet qui
en a besoin. Vérifie que le chart commun sait déployer l'archi, l'auth et l'exposition visées. N'écris aucun fichier, dans aucun dépôt.
```

- **Un besoin non couvert** : le dire tout de suite, et proposer `/evolve <besoin>`. S'il bloque la première version, `/evolve` passe avant la suite. Sinon, la roadmap place ce qui en dépend dans une version suivante, et l'écrit. Ne jamais le contourner dans le projet.
- Présenter les propositions côte à côte, avec la recommandation, puis **attendre le choix**.
- Écrire `ARCHITECTURE.md` : vue d'ensemble (schéma en texte), composants et dossiers, données, flux, sécurité, choix retenus et écartés avec leur raison. Ce fichier devient celui du dépôt : il décrit **ce projet**, sans renvoyer aux brouillons. **Le faire valider** : le choix d'une proposition ne vaut pas accord sur le document.

## 3. La roadmap

Faire découper la spécification par `architect`, qui rend le texte sans l'écrire : des versions qui servent chacune à quelque chose, puis des features **de la taille d'une PR**, tests compris, dans l'ordre où elles se construisent. La première version est la plus petite qu'on utiliserait vraiment. Une page ou une route d'exemple livrée par les templates se retire dans la première feature.

Le format est lu par un script, qui en fait des issues :

```
## `v0.1` — <nom de la version>

*Objectif : <ce qu'on peut faire une fois la version livrée>.*

1. **<Titre de la feature, qui sera celui de l'issue>**
   - <ce qu'elle livre>
   - <ce qu'elle livre>
2. **<…>**

## Horizon

- <ce qui viendra plus tard, sans issue>
```

Une ligne numérotée est une feature, et son titre est en gras : sans gras, le script la refuse. Les numéros se suivent d'une version à l'autre. Une version lointaine reste dans « Horizon », sans ligne numérotée : ses issues s'ouvriront par `scripts/publish-roadmap.ps1` quand elle sera détaillée.

Contrôler que chaque point du périmètre de `SPEC.md` a sa feature, et que rien ne s'y ajoute. Faire valider.

## 4. L'infra

Appeler `architect`, toujours sans fichier écrit : il lit les brouillons, le catalogue, `rules.md` et, pour le stockage, les sauvegardes et le CPU, `homelab/docs/07-plateforme-k3s-gitops.md`. Il propose, avec la raison de chaque choix :
- le cluster, l'exposition et le domaine ;
- le mode d'auth et les groupes ;
- la base, sa taille et sa sauvegarde ;
- les ressources réservées et plafonnées, et **la mémoire qui resterait libre**, comparée à la marge de `rules.md` ;
- les secrets nécessaires : leur nom et leur rôle, **jamais une valeur** ;
- les flux sortants.

Faire valider, puis écrire `INFRA.md`. Il part dans le dépôt du projet, qui est **privé** : n'en citer aucun détail dans un dépôt public.

## 5. Créer le dépôt et ses issues

Relire les quatre documents ensemble : un choix d'infra ou un `/evolve` a pu contredire la spécification ou la roadmap.

Rédiger ensuite `drafts/<app>/AGENTS.md` : seulement les lignes de la section « Spécificités de ce projet », sans titre, que `new-project.ps1` place dans l'`AGENTS.md` du projet. Trois à six puces tirées de `SPEC.md`, d'`ARCHITECTURE.md` et d'`INFRA.md` : domaine, contraintes, pièges, ce qui s'écarte des conventions. Ne recopier ni ces documents, ni les conventions. L'utilisateur les valide avec l'ensemble : les montrer avec l'essai à blanc.

Puis lancer l'essai à blanc, qui ne crée rien, et montrer sa sortie :

```
pwsh -NoProfile -File scripts/new-project.ps1 -Name <app> -Description "<une phrase>" -Theme <thème> [-Frontend none] [-Backend dotnet] [-Postgres] [-Auth <mode>] [-Google] -WhatIf
```

Demander l'accord en disant ce qui va se passer : un dépôt GitHub privé, `<n>` issues et `<n>` versions, puis une issue et une PR dans `services` pour `repos.yaml`, et l'idée qui passe en `lancée`. Après l'accord seulement, relancer sans `-WhatIf`, en arrière-plan : la création prend plusieurs minutes. Le script range les brouillons dans le dépôt, ouvre les issues et écrit leur numéro dans `ROADMAP.md`.

- **Il s'arrête en route** : rapporter l'étape et le message, et suivre ce qu'il conseille. Ne rien supprimer sans accord. Les issues seules se reprennent par `scripts/publish-roadmap.ps1 -Name <app>`, sans doublon.
- **Contrôler** : les issues et leurs versions (`gh issue list -R <propriétaire>/<app> --limit 100 --json number,title,milestone --jq '.[] | "\(.number) [\(.milestone.title // "aucune")] \(.title)"'`), les numéros dans `ROADMAP.md` sur `develop`, et l'état des contrôles du dépôt.

Ensuite :
1. **`repos.yaml`** a reçu l'entrée du projet : la publier par le circuit de `services` (issue, `/ship`, `/audit-pr`). `services` est public : l'entrée ne contient que le nom, l'archi et les ports.
2. **L'idée passe en `lancée`** : dans `project-ideas/IDEAS.md`, la cellule « Statut » devient `` `lancée` `` et la cellule « Projet » reçoit le lien vers le dépôt. D'abord, `git -C project-ideas status -sb -- IDEAS.md` : le clone est sur `main` et `IDEAS.md` n'a pas de modification locale. Sinon, le dire et s'arrêter là : une modification en cours appartient à l'utilisateur, et le commit l'emporterait. Récupérer ensuite les modifications distantes (`git -C project-ideas pull --ff-only`) et ne toucher que cette ligne. Une idée qui en englobe d'autres : seule la sienne change. Puis, par `git-ops`, sans paramètre `model` :

   ```
   /start-project : commite et pousse sur main dans project-ideas.
   1. git -C project-ideas add -- IDEAS.md
   2. git -C project-ideas commit -m "docs(ideas): mark idea <n> as launched" -- IDEAS.md
   3. git -C project-ideas push
   Rends le hash du commit. Si une étape échoue ou si un hook la refuse, arrête-toi et rapporte le message exact.
   ```

   Push refusé, parce qu'une idée a été notée entre-temps : `git-ops` récupère (`git -C project-ideas pull --rebase`), repousse et rend le nouveau hash. Sur un conflit, il s'arrête, et le skill le rapporte sans le résoudre seul.

## 6. Rendre compte

```
**/start-project** : <app> — <créé : URL du dépôt | brouillons prêts | arrêté à l'étape …>

Archi : <archi>, auth <mode>, thème <thème>
Roadmap : <n> versions, <n> features, issues #<a> à #<b>
Infra prévue : <cluster, exposition, ~n Mio, reste ~n Mio>
Choix faits à ta place : <… | aucun>
Non vérifié : <catalogue incomplet, rules.md absent… | rien>
En attente d'un /evolve : <besoin, et la version qui en dépend | rien>
Reste à faire : <…>
```

Puis dire la suite : `/spec` sur la première issue, depuis le dossier du projet. **Le déploiement n'est pas fait** : l'entrée de l'app dans `homelab` se fait à la main d'après `INFRA.md`, quand une première version est publiée.
