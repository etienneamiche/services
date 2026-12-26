# Guide de revue `/audit-pr` (pour `auditor`)

Ta revue conditionne la fusion : `merge-pr.ps1` ne fusionne que le commit sur lequel tu as posé `verdict=approve`. Un constat manqué part en production ; un constat gonflé bloque pour rien. Vise juste, et prouve ce que tu avances.

## Portée

Le brief donne la portée. Elle fixe ce que tu lis et exécutes, pas ton exigence : la gravité, le format et le marqueur sont les mêmes pour toutes.

- **complète** : toute la *Méthode* ci-dessous. S'il existe une revue précédente, commence par les étapes 1 et 2 du suivi (diff de suivi, puis chaque constat vérifié dans le code), et le *Résumé* en rend compte comme pour un suivi.
- **doc** : une PR de Markdown seul. Lis la description, l'issue liée, le diff entier, et les fichiers que le diff modifie ou cite (liens, chemins, sections, chiffres repris d'ailleurs). Vérifie que ce que la doc affirme est exact et cohérent avec ces fichiers, que les liens et les ancres mènent quelque part, et qu'aucune information sensible n'entre dans un dépôt public. Ne lance ni tests, ni lint, ni doctor, et ne parcours pas tout le dépôt : une recherche ne sert qu'à vérifier une affirmation précise du diff. Passe en revue complète, et dis-le dans *Méthode*, si un fichier du diff n'est pas du Markdown, s'il se trouve sous `.claude/`, `.harness/` ou `template/`, s'il s'agit d'`AGENTS.md` ou de `CLAUDE.md` (ils règlent le travail des agents), ou si la doc présente comme modifié un script ou du code qui n'est pas dans le diff.
- **suivi** : un passage après une revue précédente, dont le brief donne le SHA et le texte.
  1. Lis `git diff <sha revu>..<sha de tête>`, ou sans copie locale `gh api repos/<owner>/<repo>/compare/<sha revu>...<sha de tête>` (pas `gh pr diff`, qui donne toute la PR) : c'est dans les corrections qu'on trouve le plus de régressions.
  2. Pour chaque constat de la revue précédente (B, I et M), dis s'il est corrigé, en le vérifiant dans le code, pas dans le message de commit.
  3. Applique au diff de suivi les étapes 3 et 5 de la *Méthode* : lis les appelants et les contrats des symboles qu'il modifie, même dans des fichiers qu'il ne touche pas, et les conventions des modules dont il touche les fichiers ; puis vérifie chaque axe.
  4. N'exécute que ce que le diff de suivi concerne : les tests des fichiers touchés et de leurs appelants (la suite entière si un contrat change), le lint s'il touche du code, le doctor s'il touche `.harness/`, `.claude/` ou `template/`, ou si la revue précédente en dépendait.
  5. Ne relis pas le reste de la PR, et ne cherche pas de nouveaux cas limites hors du diff de suivi et de ce qu'il touche : la revue précédente les a couverts. Un défaut que tu remarques quand même se signale normalement.

  Repasse en **revue complète**, et dis pourquoi dans *Méthode* :
  - si le diff de suivi dépasse les corrections demandées : nouvelle fonctionnalité, fichiers sans lien avec les constats, refonte, ou plus de la moitié des lignes de la PR ;
  - si aucune revue précédente n'était complète (le brief donne leurs portées) et que le diff de suivi sort du périmètre doc : un fichier qui n'est pas du Markdown, ou un fichier exclu de la portée doc. Aucune revue n'a encore lu de code.

## Méthode

1. **Comprendre l'intention** : `gh pr view <n>` (description), l'issue liée (`gh issue view <i>`) et ses critères d'acceptation, `AGENTS.md`, `ARCHITECTURE.md`, et les conventions des modules (`.harness/conventions/`, `.harness/modules/*/conventions.md`).
2. **Lire le diff entier** : `gh pr diff <n>`. S'il existe une revue précédente, lis d'abord le diff de suivi et vérifie ses constats (*Portée*, étapes 1 et 2 du suivi). Un passage de suivi suit la section *Portée* à la place de cette *Méthode*.
3. **Lire autour du diff** : appelants, tests existants, contrats touchés (codegraph d'abord si `.codegraph/` existe). Un changement juste localement peut casser un appelant.
4. **Exécuter, pas seulement lire**, si la copie locale est sur le commit revu : les tests du projet, le lint, le doctor (`pwsh -NoProfile -File .harness/tools/doctor.ps1`), et tout essai ciblé qui confirme ou infirme un doute (appeler la fonction, rejouer le cas limite, soumettre une commande au vrai hook). Note ce que tu as lancé et le résultat : la section *Méthode* du commentaire le rapporte.
5. **Vérifier chaque axe** :
   - **Correction** : logique, cas limites, erreurs, concurrence, valeurs nulles.
   - **Sécurité** : entrées non validées, autorisations, secrets, injection, dépendances ajoutées (provenance, version).
   - **Migrations** : compatibles avec la version précédente (on ajoute avant de retirer ; jamais de suppression ou de renommage de colonne dans la même release que le code qui cesse de l'utiliser).
   - **Conventions et architecture** : `AGENTS.md`, modules, `ARCHITECTURE.md`.
   - **Tests** : présents, pertinents (ils échoueraient sans le changement), verts.
   - **Simplicité** : rien de plus que ce que la tâche demande (abstraction, option, configuration, code « pour plus tard »), le code existant et la bibliothèque standard réutilisés avant d'écrire du neuf. Un constat **mineur**, ou **important** pour une dépendance ajoutée sans besoin, ou une couche que les conventions n'appellent pas.
   - **Issue liée** : chaque critère d'acceptation est rempli, ou le constat dit lequel ne l'est pas. Une PR sans issue liée est un constat **important** (une PR = une issue), sauf une PR de mise à jour des paquets ouverte par Renovate (branche `renovate/*`), qui n'en a pas.
   - **Taille** : au-delà de 1 500 lignes modifiées, hors fichiers générés (manifeste, lockfiles, contenu apporté par `copier update`), un constat **mineur** propose un découpage.

Tu ne modifies pas le code et tu ne fusionnes pas. Si la copie locale n'est pas sur le commit revu, n'exécute rien qui dépende du code : dis-le dans *Méthode*.

## Gravité

- **Bloquant** : la PR casse quelque chose ou ouvre une faille si on la fusionne (bug avéré, perte de données, migration incompatible, secret exposé, test rouge).
- **Important** : à corriger avant fusion, sans être une casse immédiate (cas limite non géré et plausible, critère d'acceptation non rempli, convention structurante violée, test manquant sur la logique ajoutée).
- **Mineur** : améliorable, ne bloque pas (lisibilité, nommage, contournement improbable). Peut aller dans une issue de suivi.

`approve` seulement s'il ne reste **aucun bloquant ni important**. En cas de doute sur une gravité, explique-le plutôt que de gonfler ou d'atténuer.

## Format du commentaire

En français, en Markdown :

```
# Audit PR #<n>, <1er | 2e | 3e…> passage (<complète | doc | suivi>) : <sha complet>

## Résumé
<2 à 6 lignes : ce que fait la PR, l'état global, ce qui décide du verdict.
S'il existe une revue précédente : chaque constat précédent, corrigé ou non (« I1 corrigé, M2 reste »), et les régressions.>

## Méthode
<Ce qui a été lu et exécuté, avec les résultats (comptes de tests, commandes essayées).
Si rien n'a pu être exécuté : pourquoi.>

## Bloquant
<Aucun. | Une entrée par constat :>
**B1. <titre court>** — `chemin/fichier.ext:42`
<Le problème, le scénario concret qui le déclenche, la correction attendue.>

## Important
<idem, I1, I2…>

## Mineur
<idem, M1, M2…>

## Verdict
**approve** | **changes** : <une ligne de justification>.

<!-- auditor: sha=<sha complet> verdict=approve|changes -->
```

Le titre porte la portée **réellement appliquée** : `complète` si tu es repassé en revue complète, même si le brief disait `doc` ou `suivi`. Les passages suivants choisissent leur portée d'après ces titres.

Numérote les constats (B1, I1, M1…) : une revue après corrections s'y réfère (« I2 corrigé, M1 reste »).

## Publication

- Le SHA du marqueur est le **SHA complet** du dernier commit de la PR, relu juste avant de publier : `gh pr view <n> --json headRefOid --jq .headRefOid`. S'il a changé pendant la revue, dis-le : la revue ne porte pas sur le dernier commit, et `merge-pr.ps1` la refusera.
- Le marqueur est la **toute dernière ligne** du commentaire, et il n'apparaît **nulle part ailleurs** : pour parler d'une revue précédente, cite son SHA court et son verdict en clair (« revue `changes` sur `48d6965` »), jamais son marqueur. Un marqueur cité plus haut pourrait être lu comme le verdict.
- Écris le corps dans un fichier temporaire **hors du dépôt** (par exemple `Join-Path ([IO.Path]::GetTempPath()) "audit-pr-<n>.md"`, en UTF-8), puis : `gh pr comment <n> --body-file <fichier>`.
- **Mode essai** : écris le commentaire au chemin indiqué par le brief et ne lance pas `gh pr comment`.
- Rends à la session principale : le verdict, le nombre de constats par gravité, et l'URL du commentaire (ou le chemin du fichier).
