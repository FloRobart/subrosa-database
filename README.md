# SubRosa — Base de données

Ce dépôt contient **tout ce qui concerne la base de données** de SubRosa :

- les migrations du schéma PostgreSQL, gérées avec [dbmate](https://github.com/amacneil/dbmate) ;
- l'image Docker de migrations `florobart/subrosa-migrations` ;
- les fichiers Docker Compose pour lancer la base en développement et en production.

L'API (`subrosa-api`) ne contient rien sur la base : elle s'y connecte par un réseau Docker. En production, c'est le réseau interne `subrosa-database-net`, déclaré à l'identique dans les deux dépôts ; en développement, c'est `subrosa-net`, créé par `docker-compose.dev.yml`.

# Table des matières

- [Structure](#structure)
- [Schéma](#schéma)
- [Principe](#principe)
- [Règles à respecter](#règles-à-respecter)
- [Développement](#développement)
- [Créer une migration](#créer-une-migration)
- [Publier l'image de migrations](#publier-limage-de-migrations)
- [Déployer en production](#déployer-en-production)
- [En cas de problème](#en-cas-de-problème)

# Structure

```
subrosa-database/
├── db/
│   ├── migrations/          ← une migration = un fichier, horodaté, immuable
│   └── schema.sql           ← état complet de la base, généré par dbmate (ne pas modifier à la main)
├── .github/workflows/       ← test des migrations + publication de l'image
├── Dockerfile               ← image de migrations (dbmate + db/migrations)
├── docker-compose.yml       ← production : postgres + migrations + rôle de l'API
├── docker-compose.dev.yml   ← développement : postgres + dbmate
└── .env.example
```

# Schéma

La base ne stocke que des **enveloppes chiffrées** sur l'appareil autour des fichiers KeePass, telles que l'application les envoie : elle ne connaît ni le mot de passe principal, ni le contenu des coffres, ni même l'en-tête des fichiers.

- `vaults` : les coffres des utilisateurs. Un coffre a un identifiant UUID, un utilisateur (`user_id`, l'identifiant FlorAccess), un nom unique par utilisateur parmi les coffres non supprimés, ses octets (`content`), leur taille et leur empreinte SHA-256, et une `version` qui augmente de un à chaque mise à jour des octets. L'API s'en sert pour détecter une modification faite depuis un autre appareil. Un coffre supprimé n'est d'abord que marqué (`deleted_at`) : l'API le garde, avec ses révisions, pendant un délai de rétention (30 jours par défaut) durant lequel l'utilisateur peut le restaurer, puis le supprime réellement. L'API le supprime aussi plus tôt, en commençant par le plus ancien supprimé, lorsque l'utilisateur crée un coffre alors qu'il en a déjà 20 en comptant les supprimés.
- `vault_revisions` : les octets d'un coffre avant chacune de ses mises à jour, avec la version à laquelle ils appartenaient. L'API ne garde que les 10 révisions les plus récentes d'un coffre. Les révisions sont supprimées avec leur coffre (`ON DELETE CASCADE`).

# Principe

- En production, la base tourne sur l'image durcie `dhi.io/postgres:18` ; en développement, sur l'image officielle `postgres:18`. La version majeure est fixée, car changer de version majeure rend le volume illisible sans migration des données.
- En production, les images de base sont épinglées par digest : mettre à jour Postgres, c'est changer ce digest dans `docker-compose.yml`. Sans cela, aucun correctif de sécurité n'est récupéré.
- Chaque changement de schéma est un **fichier de migration** dans `db/migrations/`. Il contient une section `up` (appliquer) et une section `down` (annuler).
- dbmate enregistre les migrations appliquées dans la table `schema_migrations`. `dbmate up` n'exécute **que** celles qui manquent, dans l'ordre de leur horodatage.
- Chaque migration est exécutée dans une transaction : si elle échoue, rien n'est appliqué.
- En production, l'API ne se connecte pas avec le propriétaire de la base, mais avec le rôle `subrosa_api`, qui peut seulement lire et écrire les lignes des tables : ni modifier le schéma, ni toucher à la table `schema_migrations`. Une injection SQL dans l'API ne pourrait donc ni modifier le schéma ni exécuter de code sur le serveur.
- Le service ponctuel `subrosa-api-role` crée ce rôle, lui donne ses droits et applique le mot de passe de `secrets/api_db_password`. Il tourne à chaque déploiement, après les migrations : une nouvelle table est donc accessible à l'API sans rien faire de plus.

# Règles à respecter

- **Ne jamais modifier une migration déjà appliquée en production.** Pour corriger, on crée une nouvelle migration.
- **Ne jamais modifier le schéma de production à la main** (psql, DBeaver...). Tout passe par une migration.
- **Une migration = un changement logique**, petit et facile à relire.
- **Toujours écrire la section `down`** et la tester en local.
- **Changements destructifs en deux temps** (supprimer ou renommer une colonne utilisée par l'API) :
  1. déployer une API qui n'utilise plus la colonne ;
  2. déployer ensuite la migration qui la supprime.
- **Pas de données de test dans les migrations.** Seules les données de référence indispensables au fonctionnement y ont leur place.
- **Faire une sauvegarde avant chaque déploiement** en production.

# Développement

Copier le fichier d'environnement. Les variables de développement y sont commentées car elles ont une valeur par défaut : les décommenter seulement pour les changer (`HOST_UID` et `HOST_GID` : résultats de `id -u` et `id -g`).

```bash
cp .env.example .env
```

Démarrer la base et appliquer toutes les migrations :

```bash
docker compose -f docker-compose.dev.yml up -d
```

`subrosa-migrate` applique les migrations, régénère `db/schema.sql`, puis s'arrête. La base reste accessible sur `127.0.0.1:${DB_PORT}`, et l'API en développement la joint via le réseau `subrosa-net`.

Commandes dbmate utiles (aucune installation nécessaire, tout passe par Docker) :

```bash
docker compose -f docker-compose.dev.yml run --rm subrosa-migrate status
```

```bash
docker compose -f docker-compose.dev.yml run --rm subrosa-migrate up
```

```bash
docker compose -f docker-compose.dev.yml run --rm subrosa-migrate rollback
```

- `status` : liste les migrations appliquées et en attente.
- `up` : applique les migrations en attente et régénère `db/schema.sql`.
- `rollback` : annule la dernière migration appliquée (section `down`).

Repartir d'une base vide (⚠️ supprime les données de développement) :

```bash
docker compose -f docker-compose.dev.yml down -v
```

# Créer une migration

1. Générer le fichier (le nom décrit le changement, en anglais, en snake_case) :

    ```bash
    docker compose -f docker-compose.dev.yml run --rm subrosa-migrate new add_note_to_vaults
    ```

    dbmate crée `db/migrations/<horodatage>_add_note_to_vaults.sql`.

2. Remplir les deux sections :

    ```sql
    -- migrate:up
    ALTER TABLE vaults ADD COLUMN note TEXT;

    -- migrate:down
    ALTER TABLE vaults DROP COLUMN note;
    ```

3. Tester : `up`, puis `rollback`, puis `up` (voir [Développement](#développement)).
4. Adapter l'API si nécessaire (repository, schémas zod...).
5. Commiter la migration **et** `db/schema.sql`. Le diff de `schema.sql` montre l'effet réel du changement.

Une nouvelle table n'a pas besoin de `GRANT` pour l'API : `subrosa-api-role` lui donne ses droits au déploiement suivant.

Pour modifier une fonction ou un trigger, créer une nouvelle migration avec `CREATE OR REPLACE FUNCTION ...` dans `up`, et l'ancienne définition dans `down`.

# Publier l'image de migrations

L'image `florobart/subrosa-migrations` contient dbmate et toutes les migrations. Au démarrage, elle applique les migrations en attente, puis s'arrête.

**Automatiquement (GitHub Actions)** : à chaque merge sur `main`, la CI teste les migrations sur une base vide, puis publie l'image sur Docker Hub et GHCR avec les tags `<version>` et `latest`.

Les secrets `DOCKERHUB_USERNAME` et `DOCKERHUB_TOKEN` doivent être configurés dans le dépôt GitHub.

**À la main** :

```bash
docker build -t florobart/subrosa-migrations:1.0.0 -t florobart/subrosa-migrations:latest .
```

```bash
docker push --all-tags florobart/subrosa-migrations
```

# Déployer en production

Cette section décrit comment lancer ce dépôt seul, depuis le dossier contenant son `docker-compose.yml` et son `.env`.

**Toujours déployer la base avant l'API.** L'API a besoin du schéma à jour.

Prérequis, à préparer une seule fois :

- Le serveur doit être authentifié sur le registre des images durcies :

    ```bash
    docker login dhi.io
    ```

- Les secrets doivent exister dans le dossier `secrets/` (jamais commité) :

    - `secrets/db_password` : le mot de passe de la base, seul dans le fichier ;
    - `secrets/migrations.env` : une seule ligne, avec le mot de passe encodé pour une URL :

        ```
        DATABASE_URL=postgres://<DB_USER>:<DB_PASSWORD>@subrosa-database:5432/<DB_NAME>?sslmode=disable
        ```

    - `secrets/api_db_password` : le mot de passe du rôle `subrosa_api` de l'API, seul dans le fichier, avec des lettres et des chiffres uniquement.

    Le dossier protège les fichiers sur l'hôte. Les fichiers restent lisibles, car les conteneurs les lisent avec un utilisateur non-root :

    ```bash
    chmod 700 secrets
    ```

    ```bash
    chmod 644 secrets/db_password secrets/migrations.env secrets/api_db_password
    ```

Déploiement :

1. Sauvegarder la base. Sans les droits, qui nomment le rôle de l'API : il n'existe pas encore dans une base vide, et la restauration échouerait. `subrosa-api-role` les redonne au déploiement suivant :

    ```bash
    docker compose exec subrosa-database pg_dump --no-privileges -U <DB_USER> -d <DB_NAME> > backup_$(date +%F).sql
    ```

2. Récupérer les images. La dernière release est prise par défaut ; pour une autre version, la définir dans `MIGRATIONS_VERSION` :

    ```bash
    docker compose pull
    ```

3. Démarrer. La base démarre, puis `subrosa-migrate` applique **uniquement** les migrations manquantes et s'arrête. `subrosa-api-role` donne ensuite au rôle de l'API ses droits et son mot de passe, puis s'arrête à son tour :

    ```bash
    docker compose up -d
    ```

4. Vérifier que les migrations et le rôle de l'API sont passés (les deux services doivent être `Exited (0)`) :

    ```bash
    docker compose ps -a
    ```

    ```bash
    docker compose logs subrosa-migrate subrosa-api-role
    ```

5. Déployer ensuite l'API, depuis son propre dossier, avec `DB_USER=subrosa_api` et le mot de passe de `secrets/api_db_password`.

S'il n'y a aucune migration en attente, `subrosa-migrate` ne fait rien. On peut relancer `docker compose up -d` autant de fois que nécessaire.

# En cas de problème

- **La migration échoue** : elle est annulée (transaction), la base reste dans son état précédent et `subrosa-migrate` se termine en erreur (`Exited (1)`). Ne pas déployer la nouvelle API. Corriger avec une nouvelle migration, publier une nouvelle image, redéployer.
- **La migration passe mais elle est fausse** : écrire une nouvelle migration corrective. En dernier recours, restaurer la sauvegarde.
- **Le `rollback` est réservé au développement.** En production, on corrige vers l'avant.
