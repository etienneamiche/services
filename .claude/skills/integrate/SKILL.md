---
name: integrate
description: Met aux normes de l'écosystème services un site ou une app développé à côté, sans le réécrire — analyse complète en lecture seule par auditor, rapport INTEGRATION.md (ce qui s'intègre mal avec gravité et effort, ce qui se garde, ce qui peut enrichir libs, les templates ou le harness), puis plan d'issues integration ordonnées, le harness d'abord et jamais le code métier. À utiliser dès qu'un projet existant doit rejoindre l'écosystème — « /integrate ../mon-site », « /integrate etienne/vieux-blog », « reprends ce site dans services », « que faudrait-il pour déployer cette app sur le homelab ? », « ce projet est-il compatible avec nos templates ? ». Pas pour créer un projet neuf (/start-project), auditer une PR (/audit-pr), ni faire l'état des dépôts déjà intégrés (/audit-all).
argument-hint: "<dossier local | propriétaire/dépôt>"
---

# /integrate

Un site développé à côté rejoint l'écosystème **par petites étapes**, en continuant de marcher à chacune. On met aux normes ce qui l'entoure : le harness, la CI, l'image, la configuration, la connexion. **Le code métier n'est jamais réécrit.**

Le skill s'arrête au plan. L'application se fait ensuite, une issue à la fois, par `/feature` dans le dépôt du site.

**Rien n'est modifié dans le site pendant l'analyse.** `auditor` lit et ne corrige pas.

**Mode essai** : si l'utilisateur demande un essai ou « sans publier », le rapport et les brouillons d'issues restent dans `drafts/integrate-<nom>/`. Ni `repos.yaml`, ni GitHub ne changent.

## 1. Désigner le site

- **La source** : un dossier local, ou un dépôt GitHub. Un dépôt GitHub se clone à la racine, `gh repo clone <propriétaire>/<dépôt>`, après accord. Un dossier local reste où il est, et s'analyse sur place.
- **Un site déjà dans `repos.yaml`** avec le harness est intégré : proposer `/doctor` ou `/audit-all`, et s'arrêter.
- **Le code est-il à l'utilisateur ?** Un site d'un tiers, ou une licence qui l'interdit, ne s'intègre pas : le demander si le doute existe.
- **Du code inconnu ne s'exécute pas sans accord** : ni installation des paquets, ni build, ni tests. Une installation lance les scripts des dépendances. Demander avant, une fois, en citant les commandes.
- Noter l'état : `git -C <site> status --porcelain`, et le commit analysé. Un site sans Git se signale dès maintenant : c'est la première chose à corriger.

Poser ensuite, en un seul message, ce que le code ne dit pas : le site est-il en ligne, où, et pour qui ? Quelles données faut-il garder ? Peut-il être coupé pendant la bascule ? Qu'est-ce qui ne doit surtout pas changer ? Attendre la réponse.

## 2. Faire analyser par `auditor`

Appeler le subagent `auditor`, **sans paramètre `model`** :

```
Audit d'intégration, pas une revue de PR : ne publie rien, aucun marqueur de verdict, ne modifie aucun fichier.
Ton guide de revue (review-guide.md) ne s'applique pas ici : la grille ci-dessous le remplace.
Site : <chemin>, commit <sha>. Contexte donné par l'utilisateur : <…>.
Exécution : <rien | commandes autorisées par l'utilisateur>.
Suis la grille .claude/skills/integrate/references/grid.md, point par point. Compare aux capacités de
docs/catalog/CAPABILITIES.md, aux règles de docs/catalog/rules.md et aux templates clonés à la racine.
Un secret trouvé dans le code ou l'historique se signale par son fichier et sa ligne, jamais par sa valeur.
Rends le rapport au format de la grille, avec un chemin:ligne pour chaque constat, et ce que tu n'as pas pu vérifier.
```

Avant l'appel, refaire le catalogue : `pwsh -NoProfile -File scripts/build-catalog.ps1`, après avoir proposé `scripts/pull-all.ps1` si les clones datent. S'il sort en code 1, il est incomplet : citer ses avertissements.

Relire le rapport avant de le montrer :
- vérifier **sur le web** ce que `auditor` ne peut pas établir : fin de support des versions citées, avec sa date et sa source, failles connues et abandon des paquets signalés. Ce qui n'a pas pu l'être va dans « Non vérifié » ;
- ouvrir les fichiers cités par les constats bloquants et importants : un constat faux coûte une issue inutile ;
- rien ne propose de réécrire le métier, ni de changer de langage ou de framework sans raison forte ;
- l'état du site est le même qu'à l'étape 1 (`git -C <site> status --porcelain`).

**Un secret exposé passe avant tout le reste** : le dire tout de suite, en demandant à l'utilisateur de le révoquer. L'effacer du code ne suffit pas, il reste dans l'historique.

## 3. Présenter le rapport

Écrire `drafts/integrate-<nom>/INTEGRATION.md`, puis en donner un résumé : la stack, l'archi équivalente, le nombre de constats par gravité, les trois plus coûteux. Donner un avis franc, avec sa raison :
- **intégrer** : l'effort est raisonnable ;
- **intégrer en partie** : le harness et la CI seulement, sans le déploiement commun ;
- **ne pas intégrer** : le site coûterait plus à mettre aux normes qu'il ne rapporte, ou `/start-project` serait plus simple.

Attendre la décision.

## 4. Construire le plan

Faire ordonner les constats par `architect`, en issues de la taille d'une PR, dans cet ordre :

1. **Mettre à l'abri** : secrets, dépôt Git, sauvegarde des données existantes, essayée.
2. **Le harness**, qui ne change pas le code : règles, hooks, `ARCHITECTURE.md`.
3. **La CI** : build, tests, lint, tels que le site les a déjà.
4. **Le déploiement** : image, `/healthz` et `/ready`, configuration au démarrage, `deploy/values.yaml`, réplique de la base, bascule.
5. **Les briques structurelles, une par une** : connexion, migrations, client de l'API, thème.
6. **Ce qui enrichit l'écosystème** : une issue dans `libs`, un template ou `harness`, chacune dans son dépôt.

Chaque issue laisse le site en état de marche, et dit comment revenir en arrière. Un besoin que le catalogue ne couvre pas passe par `/evolve`, et l'issue qui en dépend l'attend. Ce qui se garde tel quel n'a pas d'issue.

Montrer le plan entier (titres, corps, dépôts), et **attendre l'accord**. L'utilisateur peut n'en retenir qu'une partie.

## 5. Publier

Après l'accord :
1. **Le dépôt.** Le site a besoin d'un dépôt GitHub : s'il n'en a pas, l'utilisateur le crée (`gh repo create`, réservé à sa main), privé par défaut. Son entrée dans `repos.yaml` (`kind: app`, `visibility`, `status: active`, sans quoi les scripts l'ignorent, archi équivalente, ports du premier bloc de dix libre : `front` +0, `back` +1, `db` +2, que `scripts/harness-doctor.ps1` contrôle) passe par le circuit de `services` : issue, `/ship`, `/audit-pr`. `scripts/github-setup.ps1` pose ensuite les labels, dont `integration`, avant les issues. Il passe sur tous les dépôts actifs : montrer d'abord ce que donne `-WhatIf`.
2. **Le rapport** va dans `docs/INTEGRATION.md` du site, avec la première PR. Dans un dépôt public, en retirer d'abord les failles encore ouvertes et tout détail du homelab.
3. **Les issues**, par `git-ops`, dans l'ordre du plan :

   ```
   /integrate : crée les issues validées par l'utilisateur, dans l'ordre.
   Pour chacune :
   1. gh issue create -R <propriétaire>/<dépôt> --title "<titre>" --body-file '<fichier>' --label integration
   2. pwsh -NoProfile -File .harness/tools/board.ps1 -Issue <n> -Status 'Idée' -Repo <propriétaire>/<dépôt>
   Si une création échoue ou si un hook la refuse, arrête-toi. Si seul board.ps1 échoue, continue.
   Rends les numéros et les URL, avec le message exact de chaque échec.
   ```

## 6. Rendre compte

```
**/integrate** : <site> — <intégrer | en partie | ne pas intégrer>, <rapport seul | plan validé | issues créées>

Archi équivalente : <archi> ; constats : <n> bloquants, <n> importants, <n> mineurs
Rapport : <chemin>
Plan : <n> issues, dans l'ordre : <dépôt>#<n> <titre> …
Secret à révoquer : <fichier:ligne | aucun>
En attente d'un /evolve : <… | rien>
Non vérifié : <…>
```

Puis la suite : la première issue, par `/feature`, depuis le dossier du site.
