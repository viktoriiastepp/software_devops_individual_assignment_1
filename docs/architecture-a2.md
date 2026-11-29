# Architecture after Assignment 2

The Assignment 1 monolith (one Flask process, one SQLite file; see [architecture.md](architecture.md)) is now two services, each with its own SQL Server database, plus a static UI. These diagrams match the code, `docker-compose.yml`, `system.yaml` and the migrations.

## 1. Services and the seam

```mermaid
flowchart LR
    browser["Browser"]
    ui["UI<br/>ui/ (HTML, CSS, JS)<br/>config.js = the two service URLs"]

    subgraph bookings_svc["bookings service"]
        b_api["accounts + bookings<br/>Flask JSON API<br/>/auth/*, /courts, /bookings*, /health"]
    end

    subgraph matchmaking_svc["matchmaking service"]
        m_api["matchmaking<br/>Flask JSON API<br/>/games*, /players/me, /leaderboard, /health"]
        m_client["bookings_client.py<br/>2 s timeout + last-seen cache"]
    end

    b_db[("bookings DB<br/>users, courts, bookings")]
    m_db[("matchmaking DB<br/>players, games, game_players")]

    browser --> ui
    ui -- "HTTPS JSON + Bearer token" --> b_api
    ui -- "HTTPS JSON + Bearer token" --> m_api
    m_api --> m_client
    m_client -- "the seam: GET /bookings/{id}, GET /bookings?ids=" --> b_api
    b_api --> b_db
    m_api --> m_db
    b_api -. "issues token signed with TOKEN_SECRET" .-> secret{{"TOKEN_SECRET<br/>(same value in both)"}}
    secret -. "verifies the token, no call needed" .-> m_api
```

- The only runtime dependency between the services is the HTTP call in `bookings_client.py`. If it fails or times out, matchmaking still answers: lists use the last booking details seen plus a notice, and opening a game answers 503.
- The dashed lines show the second link between the services: a shared secret, not a call. Bookings signs the login token and matchmaking checks it with the same `TOKEN_SECRET`.

## 2. Deployment

```mermaid
flowchart TB
    dev["Developer laptop"] -- "git push / pull request" --> repo

    subgraph github["GitHub"]
        repo["Repository"]
        ci["ci.yml: lint, validate, tests on SQL Server container,<br/>coverage >= 70%, image builds, integration tests"]
        cd["cd.yml (push to main): calls ci.yml, then deploys"]
        ghcr[("GHCR<br/>bookings:SHA, matchmaking:SHA")]
        secrets["Secrets: Azure ids, DB passwords, TOKEN_SECRET"]
    end

    repo --> ci
    repo --> cd
    cd -- "build and push images" --> ghcr

    subgraph azure["Azure: rg-vstepanenko-ieu2024 (France Central)"]
        mi["Managed identity<br/>vstepanenko-ieu2024-github<br/>federated credential for main"]
        subgraph env["Container Apps environment (Consumption)"]
            ca_b["vstepanenko-ieu2024-bookings<br/>min 0, max 1 replica, port 8000"]
            ca_m["vstepanenko-ieu2024-matchmaking<br/>min 0, max 1 replica, port 8000"]
        end
        subgraph sql["SQL server vstepanenko-ieu2024-sql (firewall: Azure services only)"]
            db_b[("vstepanenko-ieu2024-bookings-db<br/>serverless, auto-pause 60 min")]
            db_m[("vstepanenko-ieu2024-matchmaking-db<br/>serverless, auto-pause 60 min")]
        end
        st["Storage account vstepanenkoieu2024ui<br/>static website ($web)"]
        logs["Log Analytics workspace"]
    end

    cd -- "OIDC sign-in, no stored password" --> mi
    mi -- "update apps, set secrets" --> env
    mi -- "upload ui/ and config.js" --> st
    ghcr -- "image pull" --> ca_b
    ghcr -- "image pull" --> ca_m
    secrets -. "become Container Apps secrets" .-> env
    ca_b -- "bookings_app login" --> db_b
    ca_m -- "matchmaking_app login" --> db_m
    ca_m -- "HTTPS, 2 s timeout" --> ca_b
    env --> logs
    user["Club member's browser"] --> st
    user --> ca_b
    user --> ca_m
```

## 3. One database per service

Each service owns one database and runs its own migrations in it. Its database user cannot log in to the other database. Links across the seam (`bookings.user_id`, `players.user_id`, `games.booking_id`) are plain ids, not foreign keys.

### bookings database

```mermaid
erDiagram
    users {
        INT id PK
        NVARCHAR username "UNIQUE"
        NVARCHAR password_hash
        DATETIME2 created_at
    }
    courts {
        INT id PK
        NVARCHAR name "UNIQUE"
    }
    bookings {
        INT id PK
        INT court_id FK
        INT user_id "plain id of users.id (same service, kept without FK as in A1)"
        DATETIME2 start_time
        DATETIME2 end_time
        NVARCHAR status "active or cancelled"
        BIT cancelled_late
    }
    health_probe {
        INT id PK "always 1"
        DATETIME2 checked_at
    }
    schema_migrations {
        CHAR version PK
        NVARCHAR name
        DATETIME2 applied_at
    }
    courts ||--o{ bookings : "court_id"
```

### matchmaking database

```mermaid
erDiagram
    players {
        INT id PK
        INT user_id "UNIQUE, plain id from bookings service"
        NVARCHAR name
        INT rating "default 1000"
        INT games_played "added by migration 003, default 0"
    }
    games {
        INT id PK
        INT booking_id "UNIQUE, plain id from bookings service"
        NVARCHAR status "open, full or finished"
        INT winning_team "1, 2 or NULL"
    }
    game_players {
        INT game_id PK, FK
        INT player_id PK, FK
        INT team "1, 2 or NULL"
    }
    health_probe {
        INT id PK "always 1"
        DATETIME2 checked_at
    }
    schema_migrations {
        CHAR version PK
        NVARCHAR name
        DATETIME2 applied_at
    }
    games ||--o{ game_players : "game_id"
    players ||--o{ game_players : "player_id"
```
