# 0003. `main` seul dans tous les dépôts

## Contexte

Le cadrage donnait un gitflow aux apps : `develop`, `release/*`, `hotfix/*`, et `main` pour la production. Les briques communes (`harness`, templates, `libs`) vivaient déjà sur `main` seul.

Une seule personne développe ces apps, avec des agents. Dans ce cadre, le gitflow coûte à chaque version une PR de release et une PR de report, sans rien protéger de plus : la version déployée est un tag choisi par une PR dans `homelab`, pas l'état d'une branche. Deux circuits obligent aussi chaque skill et chaque script à gérer les deux.

Une première app est passée à `main` seul et a publié sa version 1.0.0 ainsi.

## Options envisagées

1. **Garder le gitflow pour les apps.** `develop` accumule le travail entre deux versions. Mais personne d'autre n'attend une branche stable, et le coût revient à chaque version.
2. **Laisser le choix à chaque app.** Chaque dépôt prend le circuit qui lui convient. Mais les apps ne sont plus créées ni maintenues de la même manière.
3. **`main` seul partout.** Un seul circuit, celui des briques communes.

## Décision

**Option 3.** Tous les dépôts vivent sur `main` seul.

- **Une branche courte par issue**, créée depuis `main` : `feature/<n>-<slug>` ou `fix/<n>-<slug>`.
- **Une PR par issue, fusionnée en squash** dans `main`, après `/audit-pr`.
- **Une version est un tag `vX.Y.Z` sur `main`**, préparé par une PR courte, `release/x.y.z`, qui ne change que le CHANGELOG. Le numéro de version est celui du tag.
- **Un correctif urgent** est un `fix/<n>-<slug>` depuis `main`, suivi d'une version corrective.
- **`new-project.ps1` crée le dépôt sur `main` seul**, et `audit.ps1` signale un dépôt qui a une autre branche par défaut, ou encore une branche `develop`.

## Conséquences

- **`main` contient du travail pas encore publié.** Ce n'est pas un problème pour la production, qui suit un tag.
- **Un correctif urgent embarque ce que `main` contient déjà.** `main` doit donc rester publiable : une feature inachevée n'y entre pas à moitié.
- **Un dépôt qui a encore `develop`** y passe par une PR de `develop` vers `main`, en commit de fusion pour garder l'historique. `main` devient ensuite la branche par défaut, et `develop` est supprimée.
