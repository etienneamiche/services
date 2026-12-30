# 0004. Des dépôts qui ne dépendent pas d'un outil d'agent

## Contexte

L'écosystème est construit avec Claude Code, et le cadrage en faisait le seul outil. Or un outil d'agent peut changer : abonnement épuisé, produit meilleur, produit arrêté. Antigravity et OpenCode sont les deux candidats cités aujourd'hui.

Trois choses seraient perdues en changeant d'outil :

- **les règles et décisions gardées dans la mémoire locale de Claude**, qu'aucun autre outil ne lit. Une décision sur les branches n'existait que là : un nouveau projet a été créé dans l'ancien circuit ;
- **les conventions communes**, qu'`AGENTS.md` importe par `@fichier`. Pour Antigravity, cette ligne n'est qu'un lien ; la documentation d'OpenCode ne la décrit pas ;
- **les garde-fous et les sous-agents**, branchés par les fichiers propres à Claude Code.

## Options envisagées

1. **Rester sur Claude Code seul.** Rien à faire, mais tout est à refaire le jour où l'outil change.
2. **Porter tout, tout de suite, dans chaque outil**, garde-fous et sous-agents compris. Trois configurations à maintenir et à tester, pour des outils qui ne sont pas encore utilisés.
3. **Garder le savoir dans les dépôts, sous une forme neutre, avec une couche mince par outil.** Les règles et les skills sont rendus lisibles partout ([harness#207](https://github.com/etienneamiche/harness/issues/207)). Les garde-fous se portent quand un outil est vraiment essayé.

## Décision

**Option 3.** Les dépôts sont la seule source de vérité.

- **Rien de durable ne vit dans la mémoire d'un outil.** Chaque chose a sa place :

| Quoi | Où |
|---|---|
| Règle commune à tous les projets | Les conventions du harness |
| Règle propre à un dépôt | Son `AGENTS.md` |
| Décision structurante | Un ADR |
| Travail décidé ou à faire | Une issue ou la roadmap |
| État d'une app ou de l'infra | Les docs de son dépôt |

  La mémoire d'un outil peut garder un renvoi, ou un détail du poste, jamais la seule copie d'une règle.
- **Le contenu est neutre** : Markdown, scripts PowerShell, hook Git `pre-commit`, CI. Ce qui ne marche que dans un outil est annoncé comme tel.
- **Claude Code reste l'outil de référence**, le seul dont les garde-fous sont testés.

## Conséquences

- **Dans un autre outil, les garde-fous ne jouent pas encore.** Restent le hook Git `pre-commit` contre les fuites de secrets, la CI des dépôts qui en ont une, et la protection de `main` sur `harness`, les templates et `libs`. Le reste n'est qu'une règle écrite, que l'agent peut enfreindre.
- **Avant de travailler vraiment dans un autre outil**, une issue porte ses garde-fous et l'essaie sur `harness-sandbox`.
- **Une règle demandée par l'utilisateur entre dans un dépôt dès qu'elle est donnée**, par une issue et une PR, même quand la suite est reportée.
