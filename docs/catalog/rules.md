# Règles d'affectation

Les règles que suit l'agent `architect` pour choisir l'archi, le cluster et l'exposition d'un projet. Elles s'écrivent à la main. Ce que l'écosystème sait faire et la mémoire libre sont dans `CAPABILITIES.md`, généré à côté par `scripts/build-catalog.ps1`.

Une règle se suit, ou s'écarte avec une raison écrite dans l'`ARCHITECTURE.md` du projet.

## Partir du catalogue

- **Le relire avant chaque proposition**, après `scripts/pull-all.ps1`. S'il commence par « Incomplet », dire ce qui manque.
- **Un besoin que le catalogue ne couvre pas ne se contourne pas** dans le projet : il passe par `/evolve` (cadrage §16).

## Archi

- **La plus petite qui répond au besoin.** Pas de back si le front suffit, pas de base si rien n'est à garder. Une brique s'ajoute plus tard par `new-project.ps1 -Add`, sauf la base : elle ne s'ajoute pas à un back existant. En cas de doute sur la base, la prévoir dès la création.
- **Une donnée à garder va dans Postgres**, la seule qui soit sauvegardée. Un cache qui se reconstruit reste en mémoire.
- **Un secret ou un appel à une API tierce demande un back.** Rien de secret n'arrive dans le front.
- **Une app est un seul dépôt**, avec une seule version (cadrage §2).

## Exposition et connexion

- **Privée par défaut.** Une app est publique si quelqu'un d'extérieur à la maison et au VPN doit l'utiliser.
- **Une app publique qui écrit des données sans connexion** le dit dans sa spécification, avec ce qui limite les abus.
- **Une app privée qui agit ou qui montre des données personnelles exige une connexion**, même si le réseau la protège déjà.
- **Authelia n'est pas joignable d'Internet** : `forward-auth` et `oidc` sont pour les apps privées.
- **Vérifier que le chart sait déployer le mode choisi**, avec cette archi : ses refus sont expliqués dans `homelab/docs/07-plateforme-k3s-gitops.md`, §6. Un mode que le template génère mais que le chart refuse passe par `/evolve`.

## Cluster

- **`home` par défaut.** Un cluster sur le VPS ne se justifie que par une app qui doit rester en ligne quand la maison est coupée. Il n'existe pas aujourd'hui : c'est un `/evolve`.
- **Garder au moins 2 Gio libres sur le cluster** une fois l'app comptée à ses plafonds. En dessous, proposer d'alléger l'app ou d'ajouter de la mémoire à l'hôte.
- **Réserver ce que l'app consomme, et la plafonner.** Partir des valeurs du chart, et ne les changer qu'après une mesure.
