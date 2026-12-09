# 0001. Minimal APIs en tranches verticales pour le back .NET

## Contexte

Les conventions du module `dotnet` du harness imposent une architecture en couches : `Controller → Service → Dal / Clients`, répartie sur cinq projets (`Api`, `Contracts`, `Services`, `Dal`, `Clients`), plus `Migrations`. Les références entre projets en sont le garde-fou.

Le code est écrit surtout par des agents. Ajouter une fonctionnalité touche alors cinq projets : contrôleur, DTO, interface et implémentation du service, accès aux données, validateur. L'agent doit lire et modifier des fichiers dispersés, et il en oublie souvent un. Les codes de retour, déclarés à la main par `[ProducesResponseType]`, s'écartent parfois du code, alors qu'ils alimentent OpenAPI, puis le client du front généré par Orval.

`template-dotnet` n'existe pas encore (étape 4 de la phase 6) : aucune app n'est à migrer.

## Options envisagées

1. **Garder les couches et les contrôleurs.** Le compilateur empêche les dépendances interdites. Mais chaque fonctionnalité reste dispersée, avec beaucoup de code de liaison (interfaces de service, contrôleurs qui ne font que relayer).
2. **Minimal APIs en tranches verticales, dans un projet unique.** Tout ce qui concerne une fonctionnalité est dans un seul dossier. Mais le code EF généré se retrouve mêlé au code écrit à la main, et le périmètre des types à générer pour le front devient flou.
3. **Minimal APIs en tranches verticales, avec un petit nombre de projets** : les fonctionnalités dans `Api`, et à part ce qui est généré ou livré séparément.
4. **Tranches avec MediatR, ou un équivalent maison.** Écarté : MediatR est devenu payant, et un médiateur ajoute un détour que l'agent doit suivre pour comprendre une route.

## Décision

**Option 3.** Le back d'une app utilise les minimal APIs, organisées par fonctionnalité.

```
backend/
├── db/migrations/              NNNN.<issue>.<slug>.sql (DbUp, inchangé)
├── src/
│   ├── MyApp.Api/
│   │   ├── Program.cs
│   │   ├── Features/<Sujet>/<Action>/
│   │   │   ├── <Action>Endpoint.cs    route, TypedResults
│   │   │   ├── <Action>Request.cs     requête et réponse (sealed record)
│   │   │   ├── <Action>Validator.cs   FluentValidation
│   │   │   ├── <Action>Handler.cs     traitement : méthode statique Handle, appelée par la route
│   │   │   └── <Action>.http          requêtes d'exemple, cas d'erreur compris
│   │   ├── Shared/             code commun à plusieurs fonctionnalités (clients d'API comprises)
│   │   └── Hubs/
│   ├── MyApp.Contracts/        interfaces des hubs SignalR et types partagés avec le front
│   ├── MyApp.Data/             DbContext et entités générés (Generated/), extensions partial
│   └── MyApp.Migrations/       exécutable DbUp
└── tests/
    ├── MyApp.Api.Tests/        intégration, par fonctionnalité, et test d'architecture
    └── MyApp.Unit.Tests/       logique pure des handlers, si elle le justifie
```

Règles :

- **Une fonctionnalité n'importe jamais l'intérieur d'une autre.** Ce qui est partagé monte dans `Shared/`, comme côté React.
- **Pas de médiateur.** La route appelle directement la méthode `Handle` de sa fonctionnalité.
- **Les routes renvoient des `TypedResults`** (`Results<Ok<T>, NotFound, ValidationProblem>`) : les codes de retour se déduisent du type de retour, et apparaissent dans OpenAPI sans déclaration à la main.
- **Un cas prévu reste un résultat explicite**, jamais une exception (`ServiceResult<T>` ou l'union de `TypedResults`).
- **Le code de `Data/Generated/` reste généré par le scaffolding**, jamais modifié à la main. Les entités EF ne sortent pas du handler : il renvoie des `record`.
- **Le garde-fou de l'architecture passe par NetArchTest**, sur les espaces de noms :
  - une fonctionnalité ne dépend d'aucune autre ;
  - seuls `Features/` et `Shared/` utilisent `MyApp.Data` ;
  - `Contracts` ne dépend de rien.
- **OpenAPI et Scalar** restent fournis par `MarbleStudio.Hosting` : le document sur `/openapi/v1.json`, l'interface Scalar sur `/scalar/`, dans les environnements `Local` et `Development` seulement, sans connexion. En production, ni l'un ni l'autre n'est exposé. Le front génère son client depuis `/openapi/v1.json`.

## Conséquences

- **Conventions du module `dotnet` du harness réécrites** (architecture, contrôleurs, services, test d'architecture), dans la release de l'étape 8 de la phase 6 ; `template-dotnet` (étape 4) suit cette structure dès sa création.
- **`MarbleStudio.Hosting`** : la validation FluentValidation, branchée aujourd'hui par un filtre MVC, passe par un filtre de route des minimal APIs (`AddEndpointFilter`) ; l'exemple de `Program.cs` et le README suivent.
- **Le compilateur n'empêche plus une dépendance interdite** : c'est le test d'architecture qui la refuse. Il devient obligatoire dans chaque app, et `auditor` vérifie qu'il n'est pas affaibli.
- **Moins de projets et de code de liaison** : une fonctionnalité nouvelle se lit et se modifie dans un seul dossier, plus son test.
- **Risque de duplication entre fonctionnalités** : accepté. Le code ne monte dans `Shared/` qu'au deuxième usage réel.
