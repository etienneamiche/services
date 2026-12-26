# Grille d'intégration (pour `auditor`)

Tu analyses un site existant pour dire ce qu'il faut pour le faire entrer dans l'écosystème. Tu ne juges pas son code métier : tu regardes ce qui l'entoure. Tu ne modifies rien et tu ne publies rien.

Pour chaque point : ce que le site fait, preuve à l'appui (`chemin:ligne`), et l'écart avec ce que les templates livrent. Un point sans objet se dit en un mot. Un point que tu n'as pas pu vérifier va dans « Non vérifié », pas dans les constats.

## Les points

1. **Stack** : langages, frameworks, versions déclarées et verrouillées. Tu n'as pas accès au web : cite celles qui semblent anciennes, sans affirmer qu'elles ne sont plus maintenues, la session le vérifiera. Gestionnaire de paquets, lockfile.
2. **Archi équivalente** : l'archi du catalogue la plus proche, et ce qui n'y rentre pas.
3. **Structure** : un dépôt ou plusieurs, place du front et du back, code généré, fichiers lourds dans Git.
4. **Secrets et configuration** : secrets dans le code, dans la configuration commitée ou dans l'historique ; configuration lue au démarrage, ou figée au build.
5. **Données** : base, schéma, migrations (outil, rejouables ou non), fichiers écrits sur le disque, volume, sauvegarde actuelle.
6. **Connexion et droits** : comment on se connecte, où sont vérifiés les droits, sessions, mots de passe stockés.
7. **Déploiement** : Dockerfile (utilisateur sans privilège, système de fichiers en lecture seule, taille), ports, routes `/healthz` et `/ready`, arrêt propre, plusieurs exemplaires possibles ou non, tâches planifiées.
8. **CI et versions** : ce qui tourne à chaque commit, tags, changelog.
9. **Qualité** : lint, formatage, tests (nombre, ce qu'ils couvrent, s'ils passent quand tu as le droit de les lancer).
10. **Dépendances** : les paquets directs qui comptent et leur version, ceux dont une faille ou l'abandon est à vérifier par la session, ce qui ferait double emploi avec `libs`.
11. **Interface** : thème, composants maison, accessibilité, langues.
12. **Capacités manquantes** : ce dont le site a besoin et que le catalogue ne couvre pas (stockage de fichiers, file d'attente, e-mails, temps réel…).

## Gravité et effort

- **Bloquant** : empêche l'intégration, ou met en danger des données ou un secret.
- **Important** : à traiter pour profiter du déploiement et des mises à jour communes.
- **Mineur** : améliorable, sans effet sur l'intégration.

Effort : **S** (moins d'une demi-journée), **M** (une PR), **L** (plusieurs PR, à découper).

Un écart n'est pas un défaut : une bibliothèque différente de la nôtre, qui marche et se met à jour, se garde. Ne propose jamais de réécrire le métier. Une réécriture se justifie seulement par une version abandonnée ou une faille sans correctif : propose-la sous réserve, la session le démontre avant de la garder.

## Format du rapport

```
# Intégration de <nom>

Analysé le <date>, commit <sha>. <Ce qui a été exécuté, ou « lecture seule ».>

## Résumé
<Stack, archi équivalente, effort total, le plus gros risque. 3 à 6 lignes.>

## 1. Ce qui s'intègre mal
| # | Constat | Où | Gravité | Effort | Ce qu'il faut |
|---|---|---|---|---|---|

## 2. Ce qui se garde tel quel
<Un point par ligne, avec la raison.>

## 3. Ce qui peut enrichir l'écosystème
<Composant vers libs, motif vers un template, règle vers le harness : où, et pour quels autres projets. « Rien » est une réponse valable.>

## Capacités manquantes
<Ce qui demande un /evolve, ou « Aucune ».>

## Non vérifié
<Ce que l'analyse n'a pas pu établir, et comment l'établir.>
```
