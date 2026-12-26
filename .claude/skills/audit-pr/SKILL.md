---
name: audit-pr
description: Revue d'une PR avant sa fusion (complète, de doc ou de suivi selon la PR), confiée au subagent auditor, qui publie son verdict (approve ou changes) en commentaire sur la PR. À utiliser dès qu'il est question de fusionner une PR ou de la valider — « audite la PR », « revue avant fusion », « on peut merger ? », « la PR est prête » —, quand merge-pr.ps1 refuse faute de revue ou parce que la PR a reçu des commits depuis, après des corrections faites suite à une revue auditor, et aussi pour une revue à blanc ou un essai sans publier. Aucune PR ne se fusionne sans ce skill.
argument-hint: "[n° de PR] [essai] [complète]"
model: sonnet
---

# /audit-pr

Une PR ne se fusionne que par `.harness/tools/merge-pr.ps1`, et ce script exige un verdict `approve` de `auditor` posé sur **le dernier commit** de la PR. Ce skill produit ce verdict : la session principale prépare le terrain, `auditor` (Opus) fait la revue et publie le commentaire, puis la session principale rend compte et propose la suite.

Ce skill tourne en Sonnet (`model: sonnet`) : la préparation ne fait que lire l'état de la PR et transmettre, et la revue elle-même reste en Opus, dans `auditor`.

La session principale ne fait pas la revue elle-même et n'écrit jamais le marqueur `<!-- auditor: … -->` : le hook `git-guard` le refuse à tout autre agent qu'`auditor`, parce qu'un agent qui l'écrirait s'auto-approuverait.

## 1. Identifier la PR

- Numéro donné en argument, sinon la PR de la branche courante : `gh pr view --json number`. Sans PR trouvée, demander le numéro.
- Lire l'état utile en un appel :
  `gh pr view <n> --json number,url,state,isDraft,title,headRefName,baseRefName,headRefOid,closingIssuesReferences,comments`
- Une PR fermée ou fusionnée ne s'audite pas : le dire et s'arrêter.
- Une PR en brouillon (`isDraft`) s'audite quand même. Le compte rendu rappelle qu'elle doit passer en « prête » avant la fusion (`gh pr ready <n>`, par `git-ops`).

**Mode essai** : si l'utilisateur demande un essai, une revue « à blanc » ou « sans publier », `auditor` écrit le commentaire dans un fichier et ne publie rien. Le verdict n'a alors aucune valeur pour `merge-pr.ps1` : le dire dans le compte rendu.

## 2. Passage et portée de la revue

Chercher dans les `comments` lus à l'étape 1 les marqueurs de revue (`auditor: sha=<sha> verdict=<v>`, dans un commentaire HTML) écrits par le compte courant (`gh api user --jq .login`). Les marqueurs d'un autre compte ne comptent pas : les dépôts sont publics. Les lire dans ce JSON, sans relancer de commande : **ne jamais écrire l'ouverture du commentaire HTML suivie de `auditor:` dans une commande `gh`**, même en lecture (un filtre `--jq`, par exemple) : `git-guard` la refuse hors `auditor`. Pour filtrer, chercher `auditor: sha=`.

- **Aucun marqueur** : premier passage, sur la PR entière.
- **Un marqueur sur le SHA de tête** : la revue est déjà à jour. Rappeler son verdict, et ne relancer que si l'utilisateur le demande, par exemple après une correction faite hors du code (issue liée, description de la PR). On relance alors un passage de suivi, sur le même SHA.
- **Un marqueur sur un SHA plus ancien** : passage de suivi. On transmet à `auditor` le SHA déjà revu et le texte de la dernière revue.

Le numéro de passage est le nombre de marqueurs du compte courant, plus un.

La **portée** dit ce qu'`auditor` lit et exécute (le guide de revue la détaille, section *Portée*). Le coût d'une revue complète ne dépend pas de la taille de la PR : la portée la proportionne au risque.

- **suivi** : dès qu'une revue précédente existe. `auditor` vérifie chaque constat de cette revue et cherche les régressions dans le diff depuis le commit revu, sans refaire la revue entière. Il repasse de lui-même en revue complète si ce diff dépasse les corrections demandées.
  Exception : si aucune revue précédente n'était complète et que le diff depuis le commit revu contient un fichier hors du périmètre doc ci-dessous, la portée est **complète** : aucune revue n'a encore lu de code. La portée d'une revue se lit dans le titre de son commentaire ; un titre sans portée vient d'une revue complète, antérieure aux portées. Les fichiers se listent sans dépendre de la copie locale, pas encore à jour à cette étape : `gh api repos/<owner>/<repo>/compare/<sha revu>...<headRefOid> --jq '.files[].filename'`.
- **doc** : premier passage d'une PR dont tous les fichiers sont du Markdown (`gh pr diff <n> --name-only`), hors `.claude/`, `.harness/` et `template/`, et hors `AGENTS.md` et `CLAUDE.md`, qui règlent le travail des agents. La revue porte sur le diff et les fichiers qu'il cite, sans tests ni doctor.
- **complète** : tous les autres premiers passages, et toute revue quand l'utilisateur la demande complète (argument `complète`).

## 3. Préparer la copie locale

`auditor` exécute les tests au lieu de se contenter de lire le diff : il lui faut le commit revu en local.

- `git status --porcelain` vide et branche courante = `headRefName` : `git pull --ff-only`, puis vérifier que `git rev-parse HEAD` vaut `headRefOid`. En cas d'écart (des commits locaux pas encore poussés, par exemple), ne pas revoir un code qui n'est pas celui de la PR : proposer de les pousser par `git-ops` puis de relancer, ou lancer la revue avec « copie locale : non disponible ».
- Copie propre sur une autre branche : `gh pr checkout <n>`, et noter la branche d'origine pour y revenir à la fin.
- Modifications non commitées : ne rien toucher. Demander à l'utilisateur, ou lancer la revue sans exécution locale, en le signalant (la revue le dira dans sa méthode).

## 4. Confier la revue à `auditor`

Appeler le subagent `auditor`, **sans paramètre `model`** (le hook `model-guard` le refuse : le modèle est imposé par l'agent). Lui transmettre un brief complet, car il ne voit pas cette conversation :

```
Revue /audit-pr de la PR #<n> (<url>), passage n° <k>.
- Commit à revoir : <headRefOid> (branche <head> → <base>). Copie locale : <à jour sur ce commit | non disponible, pourquoi>.
- Issue liée : #<i> (ses critères d'acceptation font partie de la revue) | aucune.
- Portée : complète | doc | suivi (et pourquoi, en une ligne).
- Revue précédente : aucune | sur <sha>, verdict <v>. Son texte : <le commentaire précédent>. Portées de toutes les revues précédentes : <complète, doc, suivi…>.
- Publication : gh pr comment <n> --body-file <fichier> | mode essai : écrire le commentaire dans <chemin>, ne rien publier.
Suis le guide .claude/skills/audit-pr/references/review-guide.md (portée, méthode, format, marqueur).
Rends-moi : le verdict, le nombre de constats par gravité, et l'URL du commentaire (ou le chemin du fichier en mode essai).
```

## 5. Rendre compte et proposer la suite

Sauf en mode essai, faire poser par `git-ops` le statut `auditor` du commit revu, que GitHub montre sur la PR et que la protection de `main` exige : `pwsh -NoProfile -File .harness/tools/merge-pr.ps1 -Pr <n> -StatusOnly`. Le script relit lui-même le verdict publié : le statut dit vrai, approuvé ou non. S'il échoue, le signaler sans arrêter : `merge-pr.ps1` le pose aussi au moment de fusionner.

Résumer en quelques lignes : verdict, constats bloquants et importants (un par ligne, avec `fichier:ligne`), lien vers le commentaire. Si une branche a été changée à l'étape 3, revenir sur la branche d'origine.

- **`changes`** : proposer de confier les corrections du code à `dev`, et celles de la PR elle-même (issue à lier, description) à `git-ops`, puis de relancer `/audit-pr` (le verdict ne vaut que pour le commit revu).
- **`approve`** : proposer la fusion, **sans la lancer avant l'accord de l'utilisateur** :
  - feature ou fix : squash, avec un `-Subject` en anglais, Conventional Commits, terminé par le numéro de l'issue liée (à défaut, celui de la PR) :
    `pwsh -NoProfile -File .harness/tools/merge-pr.ps1 -Pr <n> -Subject "feat(api): add PDF export for invoices (#42)"`
  - en gitflow (le dépôt a `develop`), branche `release/*` ou `hotfix/*`, et report de `main` dans `develop` : `-Strategy merge`, sans `-Subject`. Sans gitflow, une release se fusionne en squash, avec un `-Subject`, comme une feature.
  - Une fois l'accord donné, la fusion est confiée à `git-ops` (seul agent autorisé à lancer `merge-pr.ps1`).
  - **Dépôt `homelab`** : ne jamais proposer de fusion par un agent. Fusionner, c'est déployer : l'utilisateur le fait à la main.
- **Mode essai** : rappeler que rien n'a été publié et indiquer le fichier.
