# Architecture

How Dead Bug's pieces fit together: what runs where, how a workout gets from the phone to the
database, how sign-in works, where secrets live, and how a change is deployed.

Status as of 2026-10-20: the app still runs against the **local** API and Postgres (on the Mac,
with the phone on home Wi-Fi). The **deployed API is live** on Cloud Run with Neon (tables
migrated, exercise library loaded) and accepts only Google sign-in tokens. Next: sign-in in the
app (stage 4), moving the data across (5), and switching over (6). Each section says what's
live. The reasons behind the choices are in
[requirements-and-research.md](../requirements-and-research.md); the tables are in
[data-model.md](data-model.md).

## The pieces

```mermaid
flowchart LR
    subgraph Devices
        phone["Phone app<br/>(Flutter, Android)<br/>on-device store + upload queue"]
        laptop["Laptop app<br/>(Flutter web, in the browser)"]
    end

    subgraph Firebase
        auth["Firebase Authentication<br/>Google sign-in"]
        hosting["Firebase Hosting<br/>serves the web build"]
    end

    subgraph GCP["Google Cloud (us-west1, Oregon)"]
        run["Cloud Run: deadbug-api<br/>(FastAPI)"]
        secret["Secret Manager<br/>database-url"]
        registry["Artifact Registry<br/>API images"]
        state["Storage bucket<br/>Terraform state"]
    end

    neon[("Neon Postgres<br/>aws-us-west-2, Oregon")]

    phone -- "sign in" --> auth
    laptop -- "sign in" --> auth
    hosting -- "app files" --> laptop
    phone -- "HTTPS + ID token" --> run
    laptop -- "HTTPS + ID token" --> run
    run -- "checks tokens against" --> auth
    secret -- "at startup" --> run
    registry -- "image" --> run
    run -- "SQL over TLS" --> neon
```

| Piece | What it does | Where |
|---|---|---|
| Phone app | Runs workouts (timers, cues, logging) and keeps them on the phone first | `app/`, Android |
| Laptop app | The same Flutter code built for the web: building plans, History with a calendar, editing past workouts | `app/`, served by Firebase Hosting |
| API | Plans, the exercise library, sessions. Checks who's signed in on every request | `api/`, Cloud Run `deadbug-api` |
| Database | Postgres 17. Every row belongs to a user | Neon project `deadbug` |
| Firebase Authentication | Google sign-in; issues the ID tokens the API checks | Firebase, same GCP project |
| Secret Manager | The database connection string, with its password | `database-url` |
| Artifact Registry | API container images (the last 5 are kept) | repository `deadbug` |
| Terraform | Creates and changes all of the above except the API image | `infra/`, state in a private bucket |

## Saving a workout

The phone owns a workout while it runs. Every change is saved on the phone before anything is
sent, so a workout survives losing signal, the app being closed, or the server being down.

```mermaid
sequenceDiagram
    participant S as Workout screen
    participant R as SessionRepository
    participant L as Phone storage
    participant A as API
    participant D as Postgres

    S->>R: save(session) after each Done, skip, swap…
    R->>L: write the whole session (JSON)
    R->>L: outbox[session id] = revision + 1
    R->>A: PUT /sessions/{id} (the whole session)
    A->>D: insert/update/delete rows to match
    A-->>R: 200
    R->>L: clear the outbox entry (if no newer revision)
    Note over R,A: No signal: the entry stays and is retried<br/>every 30 s while the app is open
```

- **Whole snapshots, not changes.** The phone always sends the entire session, and the API
  makes the database match it. Sending the same thing twice is harmless, and an upload can't
  half-apply.
- **IDs are made on the phone** (UUIDs), so a session exists before the server has seen it.
- **The outbox** (`lib/sessions/session_repository.dart`) tracks a revision per session, so
  an upload that finishes after a newer change doesn't clear the newer one. A session the
  server refuses (`409` or `422`) isn't retried until it changes again.
- **History** shows the server's list plus anything still in the outbox, marked "not
  uploaded yet" until it goes up.
- **Editing a finished workout** (on either device) saves through the same path. A past
  workout is loaded from the server, so an edit made on the other device shows up, unless this
  device has its own changes still to upload. The last save wins.
- **Plans and the exercise library** are edited online only. The phone caches the workout list
  and each workout's ready-to-run template, so a workout seen once with signal can start
  without it.

## Signing in

**Live now (development only):** the API accepts a shared key in an `X-API-Key` header and
treats every request as one development user. The key is in `api/.env` and the app's
`dev.json`, neither committed.

**Live in the API, coming to the app (stage 4):** Google sign-in through Firebase. The deployed
API accepts only this; the dev key works only where it's configured, which is never in
production.

```mermaid
sequenceDiagram
    participant U as App (phone or laptop)
    participant F as Firebase Authentication
    participant A as API
    U->>F: Sign in with Google
    F-->>U: ID token (expires after an hour; the SDK refreshes it)
    U->>A: request with header "Authorization: Bearer" + ID token
    A->>A: verify the token's signature, expiry and project (firebase-admin)
    A->>A: user = the token's Firebase user ID (created on first sign-in)
    A-->>U: that user's data only
```

The Firebase user ID becomes `users.id`, which every other table refers to, so the data model
is ready for more than one person. Android's Google sign-in only works for app builds signed with
a key whose fingerprint is registered on the Firebase Android app (`android_sha1_hashes` in
Terraform).

## Secrets and settings

| Value | Where it lives | Committed? |
|---|---|---|
| Database connection string (with password) | Secret Manager `database-url`; given to Cloud Run as `DEADBUG_DATABASE_URL` | No. It's also in Terraform's state, in the private bucket |
| Neon API key (for Terraform) | `~/.config/deadbug/neon_api_key`, readable only by its owner | No |
| GCP project, Neon organization, Android fingerprints | `infra/terraform.tfvars` | No (`terraform.tfvars.example` is) |
| Terraform state bucket name | `infra/backend.hcl` | No (`backend.hcl.example` is) |
| Local dev key and database URL | `api/.env`, `app/dev.json`, `app/dev-phone.json` | No (`dev.example.json` is) |
| API settings (all `DEADBUG_*`) | Environment variables; defaults in `api/src/deadbug_api/config.py` | Defaults only |
| App settings (`API_BASE_URL`, …) | Compiled in at build time with `--dart-define-from-file` | Example only |

Nothing in the repository identifies an account or contains a credential, which keeps
open-sourcing it straightforward.

## Deploying a change

**Infrastructure** (stage 2): `terraform plan -out=change.tfplan`, review, then
`terraform apply change.tfplan`. See [infra/README.md](../infra/README.md).

**API:** `api/deploy.sh` does the first two rows below (see [api/README.md](../api/README.md)).
The rest are planned:

| What changed | How it goes out |
|---|---|
| API code | Build the image from `api/Dockerfile`, push it to Artifact Registry, run the database migrations (Alembic), then point Cloud Run at the new image. Cloud Run switches over with no downtime |
| Database tables | An Alembic migration in `api/migrations`, run as part of the API deploy |
| Laptop app | `flutter build web` with the production settings, then `firebase deploy --only hosting` |
| Phone app | Build the APK with the production settings and install it over the old one (`adb install -r`), which keeps the phone's data, including anything still waiting to upload |

Later (stage 7, optional), GitHub Actions does the API and web deploys on each push to `main`,
signing in to Google Cloud with Workload Identity Federation instead of a stored key.

## Local and deployed, side by side

| | Local (now) | Deployed (being built) |
|---|---|---|
| API | `uvicorn --reload` on the Mac, port 8000 | Cloud Run `deadbug-api`, scales from 0 to 2 instances |
| Database | Postgres 17 in Docker (`docker-compose.yml`) | Neon Postgres 17, free plan |
| Sign-in | Shared dev key | Google sign-in through Firebase |
| Phone reaches the API | Over home Wi-Fi at the Mac's address (`dev-phone.json`) | Over the internet, anywhere |
| Laptop app | `flutter build web` served on `localhost:8090` | Firebase Hosting |
| Exercise library | Seeded from free-exercise-db (`api/src/deadbug_api/seed`) | The same seed, run once against Neon |

The local setup stays for development after the switch-over.

## Cost

About $0/month at one person's use: Cloud Run scales to zero and bills only while handling
requests, and Neon's free plan, Secret Manager, Artifact Registry (5 images) and Firebase
Authentication all stay inside their free tiers. The project has a $5/month budget alert.
