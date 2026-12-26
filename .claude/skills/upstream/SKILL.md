---
name: upstream
description: Remonte vers son template, ou vers le harness, un changement fait dans un projet sur un fichier qui en vient — montre l'écart avec la version installée, trie ce qui vaut pour tous les projets, le fait valider, le porte dans la source, vérifie le rendu, puis ouvre l'issue et la PR par git-ops. À utiliser quand structural-watch signale un bloc structurel, ou dès que l'utilisateur veut partager une amélioration avec ses autres projets (« /upstream », « remonte ça dans le template », « ça servirait à toutes les apps », « qu'est-ce que ce projet a changé par rapport au template ? »). Pas pour recevoir une nouvelle version du template (template-sync.ps1, dans services), ni pour un manque sans code à proposer (/retro).
argument-hint: "[fichier ou brique] [essai]"
---

# /upstream

Un correctif fait dans une app sur un fichier venu d'un template ne sert qu'à elle, et chaque mise à jour du template risque un conflit au même endroit. `/upstream` le porte dans la source : tous les projets le reçoivent à la version suivante, et l'écart disparaît.

Chacun son rôle : la session principale compare et trie, l'**utilisateur** valide, **`dev`** porte le changement dans la source, **`git-ops`** ouvre l'issue et la PR. `/upstream` ne modifie jamais le projet.

**Mode essai** : si l'utilisateur demande un essai ou « sans publier », tout se fait jusqu'à l'étape 4 comprise, puis le diff de la source, l'issue et la PR prévues vont dans le fichier qu'il indique, ou dans `Join-Path ([IO.Path]::GetTempPath()) "upstream-<date>.md"`. Rien ne part sur GitHub.

## 1. Voir l'écart

```
pwsh -NoProfile -File .harness/tools/upstream-diff.ps1 [-Brick <harness|react|dotnet>] [-Names]
```

L'outil rend chaque source à la version installée, avec les réponses du projet, et compare. Ce qui reste est ce que le projet a changé : ni le retard de version, ni les options n'y paraissent. Il distingue les **blocs structurels**, et les fichiers **au projet**, que la source ne met jamais à jour. Il ne voit pas les fichiers ajoutés par le projet : si le changement s'appuie sur l'un d'eux, le lire à part.

Si l'utilisateur a nommé un fichier, se limiter à lui. « Aucun fichier suivi modifié » partout : le dire et s'arrêter.

## 2. Trier

Une modification remonte si elle vaudrait telle quelle pour un projet qui n'a rien à voir avec celui-ci. Pour chacune :

- **À remonter** : un défaut corrigé, une configuration améliorée, un manque du template.
- **Propre au projet, à laisser** : textes, routes, règles métier, noms, tests d'une page de l'app. L'écart est normal.
- **Mélange** : ne retenir que la part générale, et le dire.

Avant de proposer, vérifier que la source n'a pas déjà ce changement dans une version plus récente (étape 3, sur sa branche par défaut), ni une issue ouverte sur le même sujet (`gh issue list -R <source> --state open --search "<mots-clés>"`). Si la version suivante l'apporte déjà, proposer la mise à jour du projet à la place.

Montrer un seul message, numéroté : le fichier, le changement en une phrase, pourquoi il vaut pour tous, la source visée. Puis ce qui est laissé, une ligne chacun. **Attendre la réponse de l'utilisateur.** Rien à remonter est un résultat normal.

**Un seul sujet par passage** : une PR = une issue. Plusieurs sujets validés se traitent l'un après l'autre.

## 3. Porter dans la source

La source est `_src_path` dans le fichier de réponses de la brique (`gh:<propriétaire>/<dépôt>`). Travailler dans un clone neuf, hors du projet, pour ne pas déranger un clone voisin :

```
git clone https://github.com/<propriétaire>/<dépôt>.git <dossier temporaire>/upstream-<date et heure>/<dépôt>
```

Le clone n'a pas l'identité Git du projet si celle-ci dépend du dossier : lire `git config user.name` et `git config user.email` dans le projet, et les donner à `git-ops` (étape 5) sans les afficher ailleurs.

Confier le portage à **`dev`**, sans paramètre `model`, avec le diff retenu et ces règles :
- partir de la **branche par défaut**, plus récente que la version installée : reporter l'intention, pas le diff à l'aveugle ;
- le fichier rendu et sa source n'ont pas toujours le même nom : la source est sous le dossier `_subdirectory` de `copier.yml`, avec ou sans le suffixe `.jinja`, parfois sous un dossier conditionnel (`{% if … %}nom{% endif %}`). Garder les expressions Jinja, et les variantes que le projet n'utilise pas ;
- **aucun nom, port, domaine ni donnée du projet** : la source est souvent publique ;
- suivre l'`AGENTS.md` de la source, et adapter ses tests.

Si `config-protection` refuse le fichier (configuration de lint, règle du harness), ne pas chercher d'autre moyen : un agent ne change pas les règles qui l'encadrent. Passer à l'étape 5 avec une issue seule, qui contient le diff proposé, et le dire.

## 4. Vérifier

```
pwsh -NoProfile -File .harness/tools/upstream-diff.ps1 -Brick <brique> -Source <clone>
```

Le même projet est comparé à la source modifiée. Le changement remonté ne doit **plus apparaître** dans l'écart. Ce qui apparaît en plus vient des versions parues depuis celle du projet. Lancer aussi les tests de la source (`scripts/test.ps1` d'un template, `tools/test.ps1` du harness), s'ils tournent sur ce poste ; sinon, l'écrire dans la PR.

Montrer à l'utilisateur le diff de la source. **Attendre son accord** avant de publier : l'issue et la PR sont visibles de tous si le dépôt est public.

## 5. Faire ouvrir l'issue et la PR

Rédiger hors du dépôt le corps de l'issue et celui de la PR, en français, sans donnée du projet. Puis appeler `git-ops`, **sans paramètre `model`** :

```
/upstream vers <propriétaire>/<dépôt>, validé par l'utilisateur. Tout se passe dans le clone <clone>, jamais dans le projet.
1. gh issue create -R <propriétaire>/<dépôt> --title "<titre>" --body-file '<fichier>' --label <harness-update pour le harness, feature sinon>
2. Dans le clone : identité Git du projet (user.name et user.email, en configuration locale), les hooks Git de la source s'il y en a (git config core.hooksPath .harness/githooks, si ce dossier existe), puis la branche feature/<n>-<slug> (ou fix/…).
3. Ajouter ces fichiers un par un, et aucun autre : <liste>. Commiter avec : <type(scope): … (#<n>)>.
4. Pousser la branche.
5. gh pr create -R <propriétaire>/<dépôt> --base <branche par défaut> --head <branche> --title "<titre>" --body-file '<fichier, avec Closes #<n>>'
Si une étape échoue ou si un hook la refuse, t'arrêter et rapporter le message exact.
Rends l'URL de l'issue et celle de la PR.
```

La PR passe ensuite par `/audit-pr`, dans le dépôt de la source. `/upstream` ne fusionne pas et ne publie pas de version.

## 6. Rendre compte

```
**/upstream** — <brique> <version installée>

Remonté : <changement> → <URL de la PR> (issue <URL>)
Laissé au projet : <k> (<raisons en quelques mots>)
Clone de travail : <dossier>, à supprimer quand la PR sera fusionnée
Suite : revue et fusion dans <dépôt>, nouvelle version, puis template-sync.ps1 ou harness-sync.ps1 dans services.
```

Ne pas supprimer le clone temporaire, et le citer dans le compte rendu : une suppression récursive passe par `destructive-guard`, et l'utilisateur en décide. Le projet garde son changement : la mise à jour suivante trouvera le même contenu des deux côtés, et l'écart disparaîtra.
