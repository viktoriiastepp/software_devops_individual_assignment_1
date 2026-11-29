# Padel Matchmaker

A padel club app where members book courts and join level-matched, balanced 2v2 games with Elo ratings.
In Assignment 2 the Assignment 1 monolith was split into **two services**, each with its **own SQL Server database**,
packaged as containers, tested and deployed to **Azure** by GitHub Actions.

**Live app:** https://vstepanenkoieu2024ui.z28.web.core.windows.net
(the services scale to zero and the databases pause when idle, so the first request after a quiet period can take up to about a minute; the page shows "starting up" and retries reads by itself)

## Architecture

| Part | What it owns | Database | Runs as |
|---|---|---|---|
| **bookings** (`services/bookings`) | accounts (login, signed token) and court bookings | `bookings`: users, courts, bookings | container, Flask + gunicorn on port 8000 |
| **matchmaking** (`services/matchmaking`) | players, games, balanced teams, Elo ratings, games played | `matchmaking`: players, games, game_players | container, Flask + gunicorn on port 8000 |
| **ui** (`ui/`) | static HTML/CSS/JS that calls both services | none | nginx locally, storage account static website on Azure |

- The services talk only over HTTP. Matchmaking calls `GET /bookings/{id}` and `GET /bookings?ids=` on bookings with a 2 s timeout (`BOOKINGS_URL`, `BOOKINGS_TIMEOUT_S`).
- Neither service reads the other's database; links between them are plain ids, never foreign keys.
- Login: bookings issues a token signed with `TOKEN_SECRET`; matchmaking checks it with the same secret, so it does not need to call bookings to know who is logged in.
- **If bookings is down**, matchmaking keeps serving its own data: `/health` and `/leaderboard` stay 200, game lists keep the last booking details seen plus the notice "Court details are temporarily unavailable", and opening a game answers 503 with that message.
- Diagrams: [docs/architecture-a2.md](docs/architecture-a2.md) (after the split, deployment, one database per service) and [docs/architecture.md](docs/architecture.md) (the Assignment 1 monolith, kept as the "before" picture).
- Decisions: [ADR.md](ADR.md) (ADR-6 to ADR-10 for this assignment). AI use: [AI_USAGE.md](AI_USAGE.md).

## Run everything locally (one command)

Requirements: Docker Desktop (on Apple Silicon turn on "Use Rosetta for x86_64/amd64 emulation", because SQL Server has no ARM image) and Python 3.13 for the tests.

```bash
git clone https://github.com/viktoriiastepp/software_devops_individual_assignment_1.git
cd software_devops_individual_assignment_1
docker compose up --build
```

| What | URL |
|---|---|
| UI | http://localhost:8080 |
| bookings API | http://localhost:8001 (`/health`; endpoints in `services/bookings/openapi.yaml`) |
| matchmaking API | http://localhost:8002 (`/health`; endpoints in `services/matchmaking/openapi.yaml`) |

`docker compose up` starts SQL Server, runs `db-init` once (it creates both databases, both logins and the two test databases, and is safe to run again), then starts both services. Each service applies its own pending migrations before gunicorn starts. Register four users in the UI to play a full game.

The passwords in `docker-compose.yml` are **local-only defaults** for a database on your own laptop. They can be overridden with environment variables and are not used anywhere else; Azure uses different passwords that exist only as GitHub secrets and Container Apps secrets.

Stop with `docker compose down`. Local data stays in the `mssql-data` volume; `docker compose down -v` deletes it.

**macOS note:** if the clone is inside a folder synced by iCloud (for example `~/Desktop` with "Desktop & Documents" sync on), Docker cannot read the mounted `db/init.sql` and `db-init` fails with "Resource deadlock avoided". Clone into a normal folder such as `~/code`.

### Run a single service

Each service only needs its own database (and matchmaking needs `BOOKINGS_URL`):

```bash
docker compose up --build bookings        # starts db and db-init first, then bookings on :8001
```

Or without Docker for the service itself (the database still comes from compose):

```bash
docker compose up -d db && docker compose run --rm db-init
cd services/bookings
python3 -m venv .venv && source .venv/bin/activate && pip install -r requirements.txt
export DATABASE_URL="mssql://bookings_app:LocalDev_Bookings_Passw0rd@localhost:1433/bookings" TOKEN_SECRET=local-dev PORT=8001
python migrate.py && python app.py
```

## Tests and coverage

Unit and API tests run against a real SQL Server (the `*_test` databases created by `db-init`), never against Azure.

```bash
docker compose up -d db && docker compose run --rm db-init
cd services/bookings && pip install -r requirements.txt
pytest --cov=accounts --cov=bookings --cov-report=term-missing --cov-fail-under=70
cd ../matchmaking && pip install -r requirements.txt
pytest --cov=matchmaking --cov-report=term-missing --cov-fail-under=70
```

Result on main (CI run [46251004665](https://github.com/viktoriiastepp/software_devops_individual_assignment_1/actions/runs/46251004665)): **bookings 45 tests, 100% coverage; matchmaking 40 tests, 98% coverage; 8 integration tests.** CI fails a service below 70%.

Integration tests across the seam (including bookings being stopped) run against the whole compose stack:

```bash
docker compose up -d --build
pip install pytest requests PyYAML
pytest tests/integration
```

`tests/integration` also checks that `system.yaml`, `docker-compose.yml`, both `openapi.yaml` files and the code agree with each other.

## Configuration

All settings are environment variables (full list with defaults in [system.yaml](system.yaml)).

| Variable | Service | Default | Purpose |
|---|---|---|---|
| `PORT` | both | `8000` | Port gunicorn listens on |
| `DATABASE_URL` | both | none (secret) | `mssql://user:password@host:1433/database` of the service's own database |
| `TOKEN_SECRET` | both | none (secret) | Signs and checks login tokens; the same value in both services |
| `TOKEN_MAX_AGE_S` | both | `604800` | How long a login token is valid (7 days) |
| `CORS_ORIGINS` | both | empty | Browser origins allowed to call the API (the UI's URL) |
| `APP_VERSION` | both | `dev` | Shown by `/health`; the pipeline sets it to the commit SHA |
| `DB_CONNECT_ATTEMPTS` | both | `8` | Connection attempts, waiting 1, 2, 4, 8, then 15 s between them, while a paused Azure database resumes |
| `DB_QUERY_TIMEOUT_S` | both | `30` | Query timeout in seconds |
| `BOOKINGS_URL` | matchmaking | `http://bookings:8000` | Where bookings is |
| `BOOKINGS_TIMEOUT_S` | matchmaking | `2` | Timeout of every call to bookings |

## Database migrations

Each service has numbered files in `migrations/` (`001_init.sql`, `002_health_probe.sql`, and in matchmaking also `003_player_games_played.sql`). `migrate.py` runs at container start, applies every file not yet listed in the `schema_migrations` table (one transaction per file) and logs `applied migration <file>`; a second start applies nothing. Migration 003 changed the live `players` table without losing rows: it added `games_played` with a default of 0 and filled it from the finished games already stored.

## CI/CD

- **`.github/workflows/ci.yml`** runs on every pull request and every push to a branch other than main: ruff, validation of `system.yaml` and both OpenAPI files, the tests of each service on a SQL Server container with a 70% coverage gate, the Docker builds, and the integration tests against compose.
- **`.github/workflows/cd.yml`** runs on every push to main. It first calls `ci.yml`, which on main also pushes both images to GHCR tagged with the commit SHA. Only if CI passed, it signs in to Azure with OpenID Connect, stores the connection strings and the token secret as Container Apps secrets, deploys both images, writes `ui/config.js` with the services' URLs and uploads the UI, waits until `/health` of both services reports the new SHA, and smoke-tests the live system.
- After the one-time setup below, nothing on Azure is changed by hand: every change goes through a pull request and the pipeline.

## Azure: one-time setup

Everything lives in resource group `rg-vstepanenko-ieu2024` in `francecentral` (Azure for Students only allows a few EU regions). These are the setup steps as Azure CLI commands, in order. **No password appears here or anywhere in the repository:** passwords were generated with `openssl rand`, kept in the macOS Keychain, and given only to Azure and to GitHub secrets.

```bash
P=vstepanenko-ieu2024; RG=rg-$P; LOC=francecentral; SQL=$P-sql; UI=vstepanenkoieu2024ui; ENV=$P-env; ID=$P-github
REPO=viktoriiastepp/software_devops_individual_assignment_1

# 1. Resource group and resource providers
az group create -n $RG -l $LOC
for ns in Microsoft.App Microsoft.OperationalInsights Microsoft.Sql Microsoft.ManagedIdentity; do az provider register -n $ns; done

# 2. SQL server, firewall open to Azure services only, one serverless free-offer database per service
az sql server create -g $RG -n $SQL -l $LOC --admin-user sqladmin --admin-password "$SQL_ADMIN_PASSWORD"
az sql server firewall-rule create -g $RG -s $SQL -n AllowAzureServices --start-ip-address 0.0.0.0 --end-ip-address 0.0.0.0
for svc in bookings matchmaking; do
  az sql db create -g $RG -s $SQL -n $P-$svc-db --edition GeneralPurpose --compute-model Serverless --family Gen5 \
    --capacity 1 --min-capacity 0.5 --auto-pause-delay 60 --backup-storage-redundancy Local \
    --use-free-limit --free-limit-exhaustion-behavior AutoPause
done

# 3. One contained user per database with least privilege, run with sqlcmd as sqladmin inside each database:
#    CREATE USER bookings_app WITH PASSWORD = '<from the Keychain>';
#    ALTER ROLE db_ddladmin ADD MEMBER bookings_app; ALTER ROLE db_datareader ADD MEMBER bookings_app;
#    ALTER ROLE db_datawriter ADD MEMBER bookings_app; GRANT REFERENCES ON SCHEMA::dbo TO bookings_app;
#    The same for matchmaking_app in the matchmaking database. Neither user exists in the other database.

# 4. Storage account with a static website for the UI
az storage account create -g $RG -n $UI -l $LOC --sku Standard_LRS --kind StorageV2
az storage blob service-properties update --account-name $UI --static-website --index-document index.html --auth-mode login

# 5. Container Apps environment and the two apps (placeholder image; the pipeline deploys the real images)
az containerapp env create -n $ENV -g $RG -l $LOC
for svc in bookings matchmaking; do
  az containerapp create -n $P-$svc -g $RG --environment $ENV --image mcr.microsoft.com/k8se/quickstart:latest \
    --target-port 80 --ingress external --min-replicas 0 --max-replicas 1 --cpu 0.25 --memory 0.5Gi
done

# 6. Identity for GitHub Actions (OpenID Connect, no stored Azure password), its roles, and Reader for the professors
az identity create -n $ID -g $RG -l $LOC
az identity federated-credential create --identity-name $ID -g $RG -n github-main \
  --issuer https://token.actions.githubusercontent.com --subject "repo:${REPO}:ref:refs/heads/main" \
  --audiences api://AzureADTokenExchange
#    (a second credential uses GitHub's id-based subject for the same repository and branch)
az role assignment create --assignee <identity principal id> --role Contributor --scope <resource group id>
az role assignment create --assignee <identity principal id> --role "Storage Blob Data Contributor" --scope <storage account id>
az role assignment create --assignee bserra@faculty.ie.edu --role Reader --scope <resource group id>
az role assignment create --assignee amartini@faculty.ie.edu --role Reader --scope <resource group id>

# 7. GitHub secrets and variables used by cd.yml (values piped in, never written to a file)
gh secret set AZURE_CLIENT_ID; gh secret set AZURE_TENANT_ID; gh secret set AZURE_SUBSCRIPTION_ID
gh secret set BOOKINGS_DB_PASSWORD; gh secret set MATCHMAKING_DB_PASSWORD; gh secret set TOKEN_SECRET
gh variable set PREFIX -b $P; gh variable set RESOURCE_GROUP -b $RG; gh variable set UI_STORAGE -b $UI
```

A €10 budget on the subscription (a cost alert, not a resource in the group) emails at 50% and 90%. The databases use the free offer and auto-pause, and the apps scale to zero, so the idle cost is close to zero (see ADR-8).

## Secrets

No real credential has ever been committed to this repository. The only passwords in it are the local-development defaults in `docker-compose.yml` described above.
