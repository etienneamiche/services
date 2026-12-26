---
name: evolve
description: Fait évoluer l'écosystème services pour un besoin qu'il ne couvre pas encore — une techno, une dépendance commune, un service de plateforme (Redis, stockage de fichiers, tâches planifiées, envoi d'e-mails, nouveau langage) — par une décision écrite (ADR avec options et recommandation d'architect), puis une issue par dépôt à modifier. Compare d'abord au catalogue et s'arrête si le besoin est déjà couvert. À utiliser dès qu'un projet demande quelque chose que ni les templates, ni libs, ni la plateforme ne savent faire — « /evolve stockage de fichiers », « il me faudrait Redis », « comment ajouter l'envoi d'e-mails à mes apps ? », « on n'a rien pour les tâches planifiées » —, ou quand architect, /spec, /retro ou /integrate signale un manque. Pas pour une fonctionnalité d'une seule app (/idea), un défaut du harness (issue harness-update), ni démarrer un projet (/start-project).
argument-hint: "<besoin>"
---

# /evolve

Un besoin nouveau s'ajoute **une fois, au centre**, et profite ensuite à tous les projets : un module du harness, une option d'un template, un paquet de `libs`, une option du chart ou une brique de la plateforme. Un contournement dans un seul projet se paie à chaque projet suivant.

`/evolve` mène à une **décision écrite** et à des **issues prêtes**. Il ne code rien. `architect` conçoit, l'**utilisateur** décide, `git-ops` écrit sur Git et GitHub, et la session orchestre.

**Mode essai** : si l'utilisateur demande un essai ou « sans publier », l'ADR et les brouillons d'issues vont dans `Join-Path ([IO.Path]::GetTempPath()) "evolve-<slug>"`, et rien d'autre ne change. Les choix se font comme d'habitude, dans la conversation.

## 1. Cadrer le besoin

- **Le besoin, pas la solution.** « Il me faut Redis » cache un besoin : un cache partagé, une file d'attente, un verrou. Demander ce que l'app doit faire, avec quelle charge, et ce qui se passe si la donnée est perdue. Poser seulement les questions qui manquent, en un seul message numéroté, puis attendre la réponse.
- **Qui le demande** : le projet et l'issue d'où vient le besoin, et ceux qui en profiteraient. Un seul projet suffit. Si aucun n'en a besoin aujourd'hui, le dire et proposer d'attendre : c'est du travail sans usage.
- **Le besoin est peut-être déjà noté ou décidé.** Lire `docs/adr/` et la section « En réserve » de `docs/ROADMAP.md`, puis chercher les issues ouvertes (propriétaire : `owner` de `repos.yaml`) :
  - `gh issue list -R <propriétaire>/services --state open --label feature --search 'Manque de l''écosystème in:title'` : la file que remplit `/retro`. Chercher aussi par le sujet (`--search '<mots-clés>'`), pour une issue titrée autrement. Une issue du même sujet est **l'issue d'origine** : garder son numéro ;
  - `gh issue list -R <propriétaire>/harness --state open --label harness-update` et `gh issue list -R <propriétaire>/homelab --state open --label infra` : le changement y est peut-être déjà prévu.

  Une décision prise ne se rouvre pas sans fait nouveau.

## 2. Comparer au catalogue

Deux fichiers :
- `docs/catalog/CAPABILITIES.md`, **généré**. Absent, incomplet ou ancien : `pwsh -NoProfile -File scripts/build-catalog.ps1` le refait, avec `catalog.json`, d'après les clones. Proposer `scripts/pull-all.ps1` s'ils datent.
- `docs/catalog/rules.md`, **écrit à la main et versionné**. Absent : le clone de `services` n'est pas à jour. Sans lui, continuer est possible, mais dire dans l'ADR et dans le compte rendu que les règles d'affectation et la marge de mémoire n'ont pas été vérifiées.

- **Déjà couvert** : dire par quoi (l'option, le paquet, la brique) et comment s'en servir, puis **s'arrêter**. Pas d'ADR pour ce qui existe. Proposer de fermer l'issue d'origine avec cette réponse.
- **Couvert à moitié** : une option existe dans un template, mais le chart la refuse, ou l'inverse. C'est un vrai besoin : le reste du circuit porte sur le maillon qui manque. Si la décision est déjà écrite (un ADR, le cadrage, ou la doc de la plateforme qui dit quand lever ce refus) et que sa condition est remplie, pas de nouvel ADR : citer ce texte, vérifier que la condition l'est vraiment, et passer à l'issue du dépôt concerné (étape 5, point 2).
- **Non couvert** : continuer.

## 3. Faire concevoir l'ADR par `architect`

`architect` a les outils d'écriture. Noter d'abord l'état de la racine **et de chaque clone**, que Git ne montre pas depuis la racine, par l'outil PowerShell :

```
@('.') + (Get-ChildItem -Directory | Where-Object { Test-Path (Join-Path $_ '.git') }).Name | ForEach-Object { "== $_"; git --no-optional-locks -C $_ status --porcelain --untracked-files=all }
```

Puis appeler le subagent `architect`, **sans paramètre `model`** :

```
Conçois l'évolution de l'écosystème pour ce besoin : <besoin, usage, charge, donnée perdue ou non>.
Demandé par : <projet, issue>. Autres projets concernés : <…>.
Pars de docs/catalog/CAPABILITIES.md, docs/catalog/rules.md, docs/cadrage.md (§3, §16) et docs/adr/. Lis aussi les dépôts
touchés, clonés à la racine : harness, template-*, libs, homelab (docs/07 pour la plateforme).
Vérifie sur le web l'état des solutions citées : maintenance, licence, version stable, image officielle.
Rends, sans écrire aucun fichier, ni ici ni dans un autre dépôt, le texte d'un ADR : Contexte ; Options envisagées (2 ou 3, dont « avec ce qu'on a
déjà » si c'est possible) ; Décision (ta recommandation) ; Conséquences (dépôts touchés, mémoire prise sur le cluster,
sauvegarde et restauration, secrets, poste local, coût d'entretien, retour en arrière).
Puis la liste ordonnée des changements, un par dépôt : ce qui change, ce dont il dépend, et ses critères d'acceptation.
Signale ce que tu n'as pas pu vérifier.
```

Relire ce qu'il rend :
- l'option « avec ce qu'on a déjà » a-t-elle été examinée sérieusement ? Postgres sait faire une file ou un verrou, et la mémoire du back un cache ;
- chaque techno ajoutée s'entretient, se sauvegarde et se met à jour. L'ADR dit par quoi ;
- la mémoire prise tient dans ce que le catalogue donne de libre, avec la marge de `rules.md` ;
- **`services` est public** : l'ADR ne contient ni adresse, ni nom d'hôte, ni détail d'infra. Ce qui en relève va dans un ADR de `homelab` (`homelab/docs/adr/`), que celui de `services` cite sans le recopier.

Vérifier aussi qu'`architect` n'a rien écrit : relancer la commande d'état, et comparer dépôt par dépôt. À la racine, un fichier hors de la liste blanche du `.gitignore` n'y paraît pas : une comparaison sans écart ne prouve pas tout. Un fichier apparu se signale à l'utilisateur, avant toute suite.

## 4. Faire décider

Présenter les options avec leurs compromis et la recommandation, puis **attendre la décision**. Montrer ensuite, en un seul message, ce qui sera écrit : l'ADR complet, et le titre et le corps de chaque issue. Rien ne part avant l'accord.

- **Reporté ou refusé** : ne pas écrire d'ADR. Proposer une ligne dans « En réserve » de la roadmap, avec la raison et ce qui ferait rouvrir la question. L'issue d'origine reçoit cette raison en commentaire, puis se ferme, par `git-ops` et après accord.
- **Accepté** : l'ADR prend le numéro suivant de `docs/adr/` (`NNNN-titre-court.md`), au format des précédents.

**Une issue par dépôt touché**, dans l'ordre des dépendances, sur le modèle `feature` (Besoin, Critères d'acceptation, Hors périmètre, Notes) :

| Le changement | Dépôt | Label |
|---|---|---|
| Une techno ou une capacité côté agent : conventions, contrôles, lancement | `harness` (un module) | `harness-update` |
| Une option de code généré | `template-*` | `feature` |
| Du code commun à plusieurs apps | `libs` (un paquet) | `feature` |
| Le déploiement, une brique ou une option du chart | `homelab` | `infra` |
| Les scripts racine, le cadrage | `services` | `feature` |

Les Notes citent l'ADR, les issues dont celle-ci dépend, et l'issue d'origine s'il y en a une. Une issue d'un dépôt public ne cite rien de privé.

## 5. Écrire et publier

1. **L'ADR d'abord.** Sa PR a besoin d'une issue sur `services` : l'issue d'origine, sinon une issue `feature` « ADR : <décision> », créée tout de suite avec le brief ci-dessous, pour elle seule. S'il y a des scripts racine à changer, ils ont leur propre issue. Écrire l'ADR sur une branche, et corriger dans la même PR ce qu'il contredit : cadrage, roadmap, `rules.md`. Puis `/ship`, `/audit-pr` et la fusion, qui ferme l'issue.
2. **Les autres issues une fois l'ADR fusionné** : elles le citent par son adresse sur `main`. Le même brief à `git-ops`, dans l'ordre, chaque corps validé étant dans un fichier hors du dépôt :

   ```
   /evolve : crée les issues validées par l'utilisateur, dans l'ordre.
   Pour chacune :
   1. gh issue create -R <propriétaire>/<dépôt> --title "<titre>" --body-file '<fichier>' --label <label>
   2. pwsh -NoProfile -File .harness/tools/board.ps1 -Issue <n> -Status 'Idée' -Repo <propriétaire>/<dépôt>
   Si une création échoue ou si un hook la refuse, arrête-toi. Si seul board.ps1 échoue, continue.
   Rends les numéros et les URL, avec le message exact de chaque échec.
   ```

   Le titre est entre guillemets doubles : un titre qui contient `$`, un backtick ou un guillemet double, droit ou typographique, se reformule sans eux. Un label absent du dépôt visé fait échouer la création : `scripts/github-setup.ps1` les pose tous.

   Une issue déjà créée ne se recrée pas : après un échec, reprendre à celle qui manque.

## 6. Rendre compte

```
**/evolve** : <besoin> — <couvert par … | décidé : <option>, ADR <NNNN> | reporté>

Dépôts à modifier, dans l'ordre :
1. <dépôt>#<n> <titre>
Issue d'origine : <services#<n>, <fermée par la PR de l'ADR | fermée avec la réponse | encore ouverte> | aucune>
Mémoire prise sur le cluster : <~n Mio, reste ~n | aucune>
Non vérifié : <… | rien>
```

Puis proposer la suite : `/spec` sur la première issue, depuis son dépôt. **Le besoin n'est disponible pour les projets qu'une fois chaque dépôt publié** : versions sorties, catalogue régénéré, puis `harness-sync.ps1` et `template-sync.ps1`. Le projet qui l'a demandé attend jusque-là, ou commence par ce qui n'en dépend pas.
