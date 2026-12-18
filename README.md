<p align="center">
<img width="250" height="250" alt="simpleSuite logo" src="readme_assets/simplesuite-logo.png" />
</p>

<h1 align="center">simpleSuite — Self-Hosting</h1>

<p align="center">
  Deploy your own simpleSuite backend and frontends with Docker Compose. Open-source, self-hostable, and privacy-first.
</p>

<p align="center">
  <a href="https://github.com/simplesuite/simplesuite-selfhost/blob/master/LICENSE"><img src="https://img.shields.io/badge/license-AGPL--3.0-blue" alt="License" /></a>
  <a href="https://github.com/simplesuite/simplesuite-selfhost/stargazers"><img src="https://img.shields.io/github/stars/simplesuite/simplesuite-selfhost" alt="Stars" /></a>
  <a href="https://github.com/simplesuite/simplesuite-selfhost/issues"><img src="https://img.shields.io/github/issues/simplesuite/simplesuite-selfhost" alt="Issues" /></a>
</p>

---

## What is this?

Self-host simpleBudget, simpleTracker, and simpleHome for budgeting, task tracking, and home maintenance. Run a shared Supabase-compatible backend and optionally serve the frontends from your own hardware with Docker Compose.

> **Two deployment modes:**
> - **Backend-only** — Self-host the database and API and connect any of the hosted frontends listed below.
> - **Full stack** — Self-host the backend and serve one or all three frontends via Caddy.

---

## Why Self-Host?

- **Your data stays with you.** The database, accounts, and files run on hardware you control.
- **Every feature is free.** The Pro features of the hosted apps are unlocked on a self-hosted backend.
- **One backend for the whole suite.** simpleBudget, simpleTracker, and simpleHome share one database and one sign-in.
- **Use the hosted apps or your own.** Run only the backend and connect the hosted frontends, or serve the frontends yourself.

## Supported Apps

| App | Frontend Repo | Hosted URL |
|-----|---------------|------------|
| simpleBudget | [simplesuite/simplebudget](https://github.com/simplesuite/simplebudget) | [budget.simplesuite.dev](https://budget.simplesuite.dev) |
| simpleTracker | [simplesuite/simpletracker](https://github.com/simplesuite/simpletracker) | [tracker.simplesuite.dev](https://tracker.simplesuite.dev) |
| simpleHome | [simplesuite/simplehome](https://github.com/simplesuite/simplehome) | [home.simplesuite.dev](https://home.simplesuite.dev) |

All three apps share the same Supabase backend and sign-in. A single self-hosted instance supports the suite.

---

## Quick Start

```bash
git clone https://github.com/simplesuite/simplesuite-selfhost.git
cd simplesuite-selfhost
./setup.sh
```

`setup.sh` asks which apps to host and the public URL, creates `deploy/.env`, generates the secrets, checks for port conflicts, and starts the stack. It is safe to run again. Existing secrets are kept. For a non-interactive install:

```bash
./setup.sh --apps all --url http://localhost:8000 --yes   # or --apps backend, or --apps budget,home
```

Run `./setup.sh --help` for all options. The manual steps follow if you prefer to run each command yourself.

### Manual setup

```bash
# 1. Clone this repo
git clone https://github.com/simplesuite/simplesuite-selfhost.git
cd simplesuite-selfhost

# 2. Create and populate your environment file
cp deploy/.env.example deploy/.env
cd deploy && bash scripts/generate-secrets.sh && cd ..

# 3. Start the backend
docker compose -f deploy/compose.yml up -d

# 4. (Optional) Start with a frontend included
#    Set FRONTEND_APP in deploy/.env to: simplebudget, simpletracker, or simplehome
docker compose -f deploy/compose.yml -f deploy/compose.frontend.yml up -d
```

The API gateway will be available at **http://localhost:8000**.  
The frontend (if enabled) will be at **http://localhost:8080**.

---

## Prerequisites

| Requirement | Notes |
|-------------|-------|
| [Docker](https://docs.docker.com/get-docker/) + Compose v2 | `docker compose version` should return 2.x+ |
| Bash shell | Git Bash on Windows; native on macOS/Linux |
| `openssl`, `base64` | Required by the secret generator script |

> **Windows users:** Run all `bash` commands from Git Bash, not PowerShell or CMD.

---

## Backend-Only Setup

Run your own Supabase-compatible backend while using the hosted frontends.

```bash
cp deploy/.env.example deploy/.env
cd deploy && bash scripts/generate-secrets.sh && cd ..
docker compose -f deploy/compose.yml up -d
```

Verify everything is healthy:

```bash
docker compose -f deploy/compose.yml ps
```

Open the hosted frontend for your app and go to its backend configuration page. In simpleHome, select **Configure Backend** on the sign-in screen.

- **URL** — `http://localhost:8000` (or your server's address)
- **Anon Key** — the `ANON_KEY` value from `deploy/.env`

Each app can point at the same backend.

---

## Full Self-Hosting

Run the entire stack — backend and frontend — on your own machine.

```bash
cp deploy/.env.example deploy/.env
cd deploy && bash scripts/generate-secrets.sh && cd ..

# Edit deploy/.env to set which app to deploy:
#   FRONTEND_APP=simplebudget   (default)
#   FRONTEND_APP=simpletracker
#   FRONTEND_APP=simplehome

docker compose -f deploy/compose.yml -f deploy/compose.frontend.yml up -d
```

Open **http://localhost:8080** in your browser.

The frontend runs the published image `ghcr.io/simplesuite/<app>:<version>`, which serves the built app with Caddy. The `config.js` is auto-generated from your `.env` values at container startup — no manual configuration needed. Set `FRONTEND_VERSION` (or `SIMPLEBUDGET_VERSION`, `SIMPLETRACKER_VERSION`, `SIMPLEHOME_VERSION` for all-frontends mode) to a release such as `1.2.3` to choose a version. The defaults are the releases tested with the migrations in this checkout (`./setup.sh` writes them for you). `latest` is the newest release, and `edge` is the newest commit, which can need migrations this checkout does not have yet.

To build from source instead (for example to test an unreleased branch), add `-f deploy/compose.build.yml` (or `-f deploy/compose.allfrontends.build.yml`) and use `up -d --build`. `FRONTEND_GIT_REF` and the per-app `*_GIT_REF` variables select the branch or tag.

### Hosting All Frontends

To self-host all three apps simultaneously, use the all-frontends compose file:

```bash
docker compose -f deploy/compose.yml -f deploy/compose.allfrontends.yml up -d
```

This starts:
- simpleBudget at **http://localhost:8080** (configurable via `SIMPLEBUDGET_PORT`)
- simpleTracker at **http://localhost:8081** (configurable via `SIMPLETRACKER_PORT`)
- simpleHome at **http://localhost:8082** (configurable via `SIMPLEHOME_PORT`)

---

### simpleHome

Use simpleHome to log repairs, track household assets and small projects, and
schedule maintenance reminders that appear in the app.

The migration runner installs the `home_*` tables and functions into the
shared database. Set `FRONTEND_APP=simplehome` for the single-frontend
setup, or use the all-frontends setup above. The existing Supabase Auth
instance supplies sign-in. Household access is managed in simpleHome Settings.

For an existing installation, run Compose with the updated checkout so the
migration job can apply the new SQL before serving the API. If an earlier
migration job is still present as an exited container, recreate that job with
`docker compose -f deploy/compose.yml up --force-recreate --no-deps migrations`,
then check its exit status. This reuses the existing Postgres volume.

The simpleHome frontend is the published `ghcr.io/simplesuite/simplehome` image. To try an unreleased
branch, build from source with the build override and set `SIMPLEHOME_GIT_REF`.

To exercise household isolation, invitation access, reminders, and project deletion
against a local test instance, run the SQL smoke check from the repository
root. It rolls back its test records.

```bash
docker compose -f deploy/compose.yml exec -T postgres psql -U postgres -d postgres < deploy/tests/simplehome.sql
```

### SimpleSuite account page

The migration runner enables email synchronization and self-service data and
account deletion for the [SimpleSuite account page](https://simplesuite.dev/account).
Open **Backend settings** on that page before signing in. Enter your Supabase
URL, its publishable or anon key, and the URLs for the apps you serve.
The account page and backend must be reachable from your browser. For a local
HTTP backend, serve the landing site locally or configure an HTTPS gateway.

On an existing installation, run the migrations job described above. You can
also run this job if you previously applied the account SQL manually. Allow the
account page's `/account` and `/account?mode=reset` URLs in your Supabase Auth
redirect settings for email confirmation and password reset.

## Environment Variables

All config lives in `deploy/.env`. Run `generate-secrets.sh` to auto-fill secrets.

| Variable | Default | Scope | Description |
|----------|---------|-------|-------------|
| `SUPABASE_PUBLIC_URL` | `http://localhost:8000` | Public | Kong API gateway URL (browser-accessible) |
| `ANON_KEY` | *(generated)* | Public | Browser-safe JWT for unauthenticated API access |
| `SERVICE_ROLE_KEY` | *(generated)* | **Private** | Elevated JWT — bypasses RLS |
| `JWT_SECRET` | *(generated)* | **Private** | Signs all JWTs |
| `POSTGRES_PASSWORD` | *(generated)* | **Private** | Database password |
| `VAPID_PUBLIC_KEY` | *(empty)* | Push | Web Push public key (injected into frontend) |
| `VAPID_PRIVATE_KEY` | *(empty)* | **Private/Push** | Web Push private key (used by notify worker) |
| `VAPID_SUBJECT` | `mailto:admin@example.com` | Push | Contact email for push service operators |
| `CHECK_INTERVAL_MS` | `900000` | Push | How often the worker checks for due items (ms) |
| `POSTGRES_PORT` | `5432` | Network | Host port for Postgres (change it if 5432 is taken) |
| `POSTGRES_BIND` | `127.0.0.1` | Network | Interface Postgres is published on |
| `DISABLE_SIGNUP` | `false` | Auth | Set to `true` to stop new accounts being created |
| `MAILER_AUTOCONFIRM` | `true` | Auth | Confirm new accounts without email verification |
| `FRONTEND_APP` | `simplebudget` | Frontend | App to build (`simplebudget`, `simpletracker`, or `simplehome`) |
| `FRONTEND_PORT` | `8080` | Frontend | Port for single-app mode (`compose.frontend.yml`) |
| `SIMPLEBUDGET_PORT` | `8080` | Frontend | simpleBudget port for all-frontends mode (`compose.allfrontends.yml`) |
| `SIMPLETRACKER_PORT` | `8081` | Frontend | simpleTracker port for all-frontends mode (`compose.allfrontends.yml`) |
| `SIMPLEHOME_PORT` | `8082` | Frontend | simpleHome port for all-frontends mode |
| `FRONTEND_VERSION` | *(tested release for the app, written by `setup.sh`; `latest` if empty)* | Frontend | Image version for single-app mode (a release like `1.2.3`, `latest` or `edge`) |
| `SIMPLEBUDGET_VERSION`, `SIMPLETRACKER_VERSION`, `SIMPLEHOME_VERSION` | `2.1.1`, `1.2.0`, `1.0.0` | Frontend | Image versions for all-frontends mode |
| `FRONTEND_GIT_REF` | *(default branch)* | Build | Branch or tag to build in single-app mode with `compose.build.yml` |
| `SIMPLEBUDGET_GIT_REF`, `SIMPLETRACKER_GIT_REF`, `SIMPLEHOME_GIT_REF` | *(default branch)* | Build | Branch or tag per app when building from source in all-frontends mode |

---

## Security

| Safe for browsers | Never expose |
|-------------------|--------------|
| `SUPABASE_PUBLIC_URL` | `SERVICE_ROLE_KEY` |
| `ANON_KEY` | `JWT_SECRET` |
| `VAPID_PUBLIC_KEY` | `VAPID_PRIVATE_KEY` |
| | `POSTGRES_PASSWORD` |

- `deploy/.env` is in `.gitignore` — never commit it.
- The frontend container only receives `SUPABASE_PUBLIC_URL` and `ANON_KEY`.
- Postgres is published on `127.0.0.1` only (`POSTGRES_BIND`). Set it to `0.0.0.0` only if you need remote database access.
- By default anyone who can reach the instance can sign up, and accounts are confirmed without email verification (`DISABLE_SIGNUP=false`, `MAILER_AUTOCONFIRM=true`). Before exposing it beyond your LAN, put it behind HTTPS and either set `DISABLE_SIGNUP=true` once your accounts exist or configure SMTP and set `MAILER_AUTOCONFIRM=false`.
- Frontend images default to the releases tested with this checkout's migrations. Moving to `latest` or `edge` can pull a frontend that needs a newer migration, so update this repository first (`git pull`) and re-run the migrations.

---

## Database Access

Connect with pgAdmin or any Postgres client:

| Setting | Value |
|---------|-------|
| Host | `localhost` |
| Port | `5432` |
| Database | `postgres` |
| Username | `supabase_admin` |
| Password | Your `POSTGRES_PASSWORD` |

---

## Updating

```bash
git pull origin master

# Backend-only
docker compose -f deploy/compose.yml down
docker compose -f deploy/compose.yml up -d

# Full stack (pulls the current frontend image for your chosen version)
docker compose -f deploy/compose.yml -f deploy/compose.frontend.yml down
docker compose -f deploy/compose.yml -f deploy/compose.frontend.yml pull
docker compose -f deploy/compose.yml -f deploy/compose.frontend.yml up -d
```

Migrations run automatically on every startup.

---

## Remote Access with Tailscale

The simplest way to access your instance from other devices — no port forwarding, no reverse proxy, automatic HTTPS.

```bash
tailscale serve 8000          # Expose API gateway
tailscale serve --https 8080  # Expose frontend
```

Update `SUPABASE_PUBLIC_URL` in `deploy/.env` to your Tailscale URL and restart.

---

## Push Notifications (Optional)

Send push reminders to users' devices — even when the app isn't open. The notification worker checks for due tasks (simpleTracker) and upcoming transactions (simpleBudget) on a schedule and delivers Web Push notifications to subscribed devices.

### How It Works

1. Users toggle "Notifications" in the app settings → browser subscribes to push and stores credentials in the `push_subscriptions` table.
2. The `notify-worker` container runs every 15 minutes (configurable), queries PostgREST for due/overdue items, and sends Web Push to all active subscriptions.
3. The Service Worker in each app receives the push and shows a native notification — works on desktop and mobile, even when the app tab is closed.

### Setup

VAPID keys are generated automatically by the `generate-secrets.sh` script (the same one that creates your JWT and database secrets). If you've already run it before adding push support, just run it again — it only fills in missing values:

```bash
cd deploy && bash scripts/generate-secrets.sh && cd ..
```

Verify the keys were added to your `deploy/.env`:
```bash
grep VAPID deploy/.env
```

Then restart the stack:

```bash
docker compose -f deploy/compose.yml down
docker compose -f deploy/compose.yml up -d --build notify-worker
```

The `notify-worker` service starts automatically alongside the rest of the backend. The VAPID public key is injected into the frontend's `config.js` at container startup.

### Configuration

| Variable | Default | Description |
|----------|---------|-------------|
| `VAPID_PUBLIC_KEY` | *(empty — push disabled)* | Public key shared with browsers |
| `VAPID_PRIVATE_KEY` | *(empty)* | Private key for signing push messages |
| `VAPID_SUBJECT` | `mailto:admin@example.com` | Contact URI for push service operators |
| `CHECK_INTERVAL_MS` | `900000` (15 min) | How often the worker checks for due items |

> **Note:** If `VAPID_PUBLIC_KEY` or `VAPID_PRIVATE_KEY` are not set, the notify worker will exit on startup with an error message. Push notifications are fully opt-in — the rest of the stack works fine without them.

### What Gets Notified

| App | Trigger | Notification |
|-----|---------|--------------|
| simpleTracker | Tasks due today or overdue | "2 Task Reminders — 1 overdue, 1 due today" |
| simpleBudget | Transactions scheduled for tomorrow | "Transaction Reminder — Tomorrow: Rent ($1500.00)" |

### For Supabase Cloud Users

The same worker can run against Supabase Cloud — just point the env vars at your project:

```bash
POSTGREST_URL=https://yourproject.supabase.co/rest/v1
SERVICE_ROLE_KEY=your-service-role-key
VAPID_PUBLIC_KEY=...
VAPID_PRIVATE_KEY=...
```

You can run the worker as a standalone container, a cron job, or on any serverless platform that supports scheduled execution.

### Disabling Push Notifications

Simply remove (or leave empty) the `VAPID_PUBLIC_KEY` and `VAPID_PRIVATE_KEY` from your `.env`. The worker won't start, and the frontends won't show the push subscription option to users.

---

## Troubleshooting

<details>
<summary><strong>Postgres won't start</strong></summary>

```bash
docker compose -f deploy/compose.yml logs postgres
```
Ensure `POSTGRES_PASSWORD` is set. To reset completely:
```bash
docker compose -f deploy/compose.yml down -v
docker compose -f deploy/compose.yml up -d
```
</details>

<details>
<summary><strong>Migration errors</strong></summary>

```bash
docker compose -f deploy/compose.yml logs migrations
```
To re-run from scratch (destroys data):
```bash
docker compose -f deploy/compose.yml down -v
docker compose -f deploy/compose.yml up -d
```
</details>

<details>
<summary><strong>GoTrue (auth) fails</strong></summary>

```bash
docker compose -f deploy/compose.yml logs gotrue
```
Usually caused by role passwords not being set. Fix with a full reset:
```bash
docker compose -f deploy/compose.yml down -v
docker compose -f deploy/compose.yml up -d
```
</details>

<details>
<summary><strong>CORS errors in browser</strong></summary>

Handled by the Kong CORS plugin in `deploy/kong.yml`. If a header is blocked, add it to the `headers` list and restart:
```bash
docker compose -f deploy/compose.yml restart kong
```
</details>

<details>
<summary><strong>Complete reset</strong></summary>

```bash
docker compose -f deploy/compose.yml down -v
rm deploy/.env
cp deploy/.env.example deploy/.env
cd deploy && bash scripts/generate-secrets.sh && cd ..
docker compose -f deploy/compose.yml up -d
```
</details>

<details>
<summary><strong>Notify worker not sending notifications</strong></summary>

```bash
docker compose -f deploy/compose.yml logs notify-worker
```

Common causes:
- **VAPID keys not set** — the worker exits immediately with "Missing required env var" message. Generate keys with `npx web-push generate-vapid-keys`.
- **No subscriptions in database** — users need to enable notifications in the app settings first.
- **PostgREST not reachable** — ensure the worker can reach `http://postgrest:3000` (default internal URL).
- **Expired subscriptions** — the worker automatically removes 410/404 subscriptions. If all subscriptions are expired, no notifications will be sent.

Check subscription count:
```bash
docker compose -f deploy/compose.yml exec postgres psql -U postgres -c "SELECT app, count(*) FROM push_subscriptions GROUP BY app;"
```
</details>

---

## Architecture

```
                    ┌─────────────────────────────────────────┐
                    │            Docker Compose                │
                    │                                         │
 Browser ──────────►│  Kong :8000 (API Gateway)               │
                    │    ├── /rest/v1/* → PostgREST :3000      │
                    │    └── /auth/v1/* → GoTrue :9999         │
                    │                                         │
                    │  Postgres :5432                          │
                    │  Migrations (runs once at startup)       │
                    │                                         │
                    │  notify-worker (every 15min)             │
                    │    └── PostgREST → Web Push delivery     │
                    │                                         │
                    │  Frontend :8080 (optional, Caddy)        │
                    └─────────────────────────────────────────┘
```

---

## Contributing

Contributions are welcome! Please open an issue or submit a pull request.

## License

This project is licensed under the [GNU AGPL v3](LICENSE).
