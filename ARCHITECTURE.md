# Architecture — services

Ce fichier dit où se trouve quoi dans le dépôt racine. Le système entier (dépôts, agents, skills, cycle de vie d'un projet) est décrit dans [`docs/cadrage.md`](docs/cadrage.md).

## Vue d'ensemble

```
services/                 ← ce dépôt, public
├── repos.yaml            ← les dépôts de l'écosystème : type, visibilité, archi, ports
├── scripts/              ← commandes transverses, une par fichier
│   └── lib/              ← leur logique, en modules testés
├── docs/                 ← cadrage, roadmap, ADR, règles du catalogue
├── .harness/, .claude/   ← le harness racine, installé par Copier
├── drafts/               ← brouillons de /start-project et /integrate, ignorés
└── homelab/, harness/, libs/, template-*/, project-ideas/, <apps>/
                          ← les autres dépôts, clonés ici, ignorés
```

## Composants

| Composant | Rôle |
|---|---|
| `scripts/lib/Services.psm1` | Lecture de `repos.yaml`, archis acceptées, ports, versions, mise à jour des projets |
| `scripts/lib/Catalog.psm1` | Le catalogue de l'architecte, lu dans les dépôts clonés |
| `scripts/lib/Roadmap.psm1` | La roadmap d'un projet, ses versions et ses issues |
| `scripts/*.ps1` | Les commandes : le tableau du cadrage (§14) dit ce que fait chacune |
| Skills de la racine | `/start-project`, `/evolve`, `/integrate`, `/audit-all`, `/homelab`, `/project-idea` : fournis par le harness (`kind: root`) |

## Données

- **`repos.yaml`** est écrit par `new-project.ps1`, et à la main pour le reste.
- **Fichiers générés, jamais versionnés** : `docs/catalog/CAPABILITIES.md` et `catalog.json` (`build-catalog.ps1`), `site/` (`build-site.ps1`). `pull-all.ps1` les refait.
- **GitHub** est lu et écrit par `gh`, avec le compte de l'utilisateur. Aucun jeton n'est enregistré ici.

## Décisions

Les décisions importantes sont consignées dans [`docs/adr/`](docs/adr/), une par fichier.
