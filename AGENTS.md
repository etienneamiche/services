# services

Dépôt racine de l'écosystème : ses règles, ses décisions, et les scripts qui agissent sur tous les autres dépôts, clonés à l'intérieur.

## Spécificités de ce projet

- **Les sous-dossiers `homelab/`, `harness/`, `libs/`, `template-*`, `project-ideas/` et les apps sont d'autres dépôts**, clonés ici et invisibles de Git (liste blanche du `.gitignore`). Chacun a ses règles, sa branche et ses PR : pour y travailler, ouvrir la session dans son dossier, ou viser le dépôt explicitement (`git -C <dossier>`, `gh -R <propriétaire>/<dépôt>`).
- **`services` est public, `homelab` et les apps sont privés.** Aucune adresse, aucun nom d'hôte, aucun détail d'infra n'entre dans un fichier versionné ici, une issue ou une PR. `docs/catalog/CAPABILITIES.md`, `catalog.json` et `site/` en contiennent : ils sont générés et ignorés.
- **Un nouveau fichier à la racine reste ignoré** tant qu'il n'est pas ajouté à la liste blanche.
- **`repos.yaml` est la source de vérité** des dépôts : les scripts le lisent. Les ports y sont attribués par `scripts/new-project.ps1`, jamais choisis à la main.
- **`docs/cadrage.md` décrit le système tel qu'il est**, et `docs/ROADMAP.md` ce qui reste à faire. Un changement qui contredit le cadrage le corrige dans la même PR. Une décision qui engage l'écosystème devient un ADR dans `docs/adr/`.
- **Les scripts** sont en PowerShell 7 : la logique dans `scripts/lib/`, avec ses tests Pester, et `-WhatIf` pour tout script qui écrit ailleurs qu'ici. Un nouveau script va aussi dans le tableau du cadrage (§14) et dans `docs/site.yaml`.
- **Tests** : `Invoke-Pester scripts/lib/<Module>.Tests.ps1`. La suite de `Services` est longue : ne la lancer que si son module change.
- **`main` seul, dans tous les dépôts** ([ADR 0003](docs/adr/0003-main-seul.md)) : une issue et une PR par changement, jamais de `develop`.
- **Aucune règle ni décision ne reste dans la seule mémoire d'un outil** ([ADR 0004](docs/adr/0004-independant-de-l-outil.md)) : elle va dans un `AGENTS.md`, les conventions du harness, un ADR, une issue ou la roadmap, dès qu'elle est donnée.

## Conventions communes

Ce fichier appartient au projet. Les règles communes à tous les projets sont importées ci-dessous et gérées par le harness : ne pas les recopier ici.

@.harness/conventions/core.md
