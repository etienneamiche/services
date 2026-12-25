# 0002. Un migrateur commun, publié en image, pour toutes les apps

## Contexte

L'ADR 0001 place dans chaque back .NET un projet `MyApp.Migrations` : un exécutable DbUp qui applique les scripts de `backend/db/migrations/`. Chaque app recevrait donc le même code de template-dotnet. Il faudrait le maintenir dans chaque dépôt et le reporter à chaque correction, par une mise à jour de template.

L'option `postgres` de template-dotnet (étape 6 de la phase 6) est le premier besoin réel de migration. Aucune app n'a encore de base : rien n'est à migrer.

Le migrateur ne dépend pas du code de l'app : il lit des fichiers SQL et une chaîne de connexion. Les scripts restent du SQL écrit à la main, et le code EF se génère depuis la base migrée (scaffolding).

## Options envisagées

1. **Un projet `MyApp.Migrations` par app**, comme le prévoit l'ADR 0001. L'app a la main sur son migrateur. Mais le même code est copié dans chaque dépôt, la solution .NET compte un projet de plus, et une correction demande une mise à jour de template dans chaque app.
2. **Un outil .NET (`dotnet tool`) publié sur NuGet**, appelé par les scripts de l'app. Il n'est écrit qu'une fois, mais il demande le SDK .NET partout où l'on migre, y compris dans un futur job de déploiement, et une version de l'outil à épingler dans chaque dépôt.
3. **Un exécutable commun, publié en image de conteneur.** Il n'est écrit qu'une fois. La même image sert au poste local (Docker Compose) et plus tard au déploiement. Une app n'épingle qu'une version d'image.

## Décision

**Option 3.** `MarbleStudio.Migrator`, dans libs, est le seul migrateur de l'écosystème. Il est publié en image publique sur GHCR : `ghcr.io/etienneamiche/marblestudio-migrator:<version>`.

- **L'app ne garde que ses scripts SQL**, dans `backend/db/migrations/`, nommés `NNNN.<issue>.<slug>.sql`. Elle n'a pas de projet de migration.
- **En local**, le `backend/compose.yaml` posé par template-dotnet déclare deux services : la base Postgres et le migrateur, qui monte `db/migrations` sur `/migrations`. Le `scripts/db.ps1` du harness les pilote (`up`, `migrate`, `scaffold`, `update`, `reset`). Le lanceur migre la base avant de démarrer l'app.
- **Au déploiement**, l'image de migration de l'app part de l'image commune et y copie ses scripts. Elle est lancée comme le prévoit le cadrage (§21, ligne « Migrations en prod ») : un Job ArgoCD dans le cluster. *Mise à jour du 2026-12-25 : en hook `Sync`, après la base et avant l'app, et non `PreSync` comme prévu au départ ; au premier déploiement, la base n'existerait pas encore.*
- **La version de l'image est épinglée** dans le `compose.yaml` de l'app. Elle change par une mise à jour de template-dotnet.

## Conséquences

- **L'arborescence de l'ADR 0001 perd `MyApp.Migrations/`.** Le reste de l'ADR 0001 tient.
- **Le migrateur doit rester compatible** : une nouvelle version accepte les scripts et la table de journal (`public.schema_versions`) des versions précédentes. Un changement qui casse cette compatibilité demande une version majeure et une note de migration.
- **Docker devient nécessaire en local** pour une app avec base, comme pour sa base elle-même. `new-project.ps1` le vérifie avant de créer une app « .NET + BDD ».
- **libs publie une image en plus de ses paquets** : `release-lib.ps1` tague, et la CI de libs pousse l'image sur GHCR.
