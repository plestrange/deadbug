# Architecture

How Dead Bug's pieces fit together: what runs where, how a workout gets from the phone to the
database, how sign-in works, where secrets live, and how a change is deployed.

Status as of 2026-10-20: **switched over.** The phone and the laptop (Firebase Hosting) sign in
with Google and use the deployed API on Cloud Run with Neon; the data from the local database
was copied across. GitHub Actions tests every push and deploys the API and the laptop app from
`main`. The local setup remains for development. The reasons behind the choices are in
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
        secret["Secret Manager<br/>database-url, stadia-map-key"]
        registry["Artifact Registry<br/>API images"]
        state["Storage bucket<br/>Terraform state"]
    end

    neon[("Neon Postgres<br/>aws-us-west-2, Oregon")]
    stadia["Stadia Maps<br/>street map tiles"]

    phone -- "sign in" --> auth
    laptop -- "sign in" --> auth
    hosting -- "app files" --> laptop
    phone -- "HTTPS + ID token" --> run
    laptop -- "HTTPS + ID token" --> run
    run -- "checks tokens against" --> auth
    secret -- "at startup" --> run
    registry -- "image" --> run
    run -- "SQL over TLS" --> neon
    stadia -- "map tiles" --> phone
    stadia -- "map tiles" --> laptop
```

| Piece | What it does | Where |
|---|---|---|
| Phone app | Runs workouts (timers, cues, logging) and keeps them on the phone first | `app/`, Android |
| Laptop app | The same Flutter code built for the web: building plans, History with a calendar, editing past workouts | `app/`, served by Firebase Hosting |
| API | Plans, the exercise library, sessions. Checks who's signed in on every request | `api/`, Cloud Run `deadbug-api` |
| Database | Postgres 17. Every row belongs to a user | Neon project `deadbug` |
| Firebase Authentication | Google sign-in; issues the ID tokens the API checks | Firebase, same GCP project |
| Secret Manager | The database connection string, with its password, and the map provider's key | `database-url`, `stadia-map-key` |
| Stadia Maps | Street map tiles behind running loops (free plan: 200,000 a month, then refused) | `app/lib/loops/map_tiles.dart` |
| Artifact Registry | API container images (the last 5 are kept) | repository `deadbug` |
| GitHub Actions | Tests every push; deploys the API and the laptop app from `main` | `.github/workflows` |
| Terraform | Creates and changes all of the above except the API image | `infra/`, state in a private bucket |

## Maps

A loop's line is drawn by the app over map tiles fetched straight from Stadia Maps. Stadia sees
which area is being looked at, and the device's internet address. It never gets the loop's line,
its name or any run: those stay between the app and the API.

- **The laptop** needs no key: Stadia allows the site by its domain.
- **The phone** sends a key. It asks the API for it (`GET /map-key`, signed in) when a screen
  with maps opens, keeps the last one for when there's no signal, and sends it to Stadia as a
  header, so it's never in an address. Signing in as someone else clears it.
- Tiles are kept on the phone for as long as Stadia's headers allow, aiming for at most 100 MB
  (it's trimmed when the app starts using maps), and never on our server.
- With no key, no signal or the monthly limit reached, the line still shows, without the
  streets. Failed tiles are never logged: a tile's address shows where the loop is.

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

**Local development:** the API accepts a shared key in an `X-API-Key` header and
treats every request as one development user. The key is in `api/.env` and the app's
`dev.json`, neither committed.

**Live:** Google sign-in through Firebase, on the phone and the laptop. The deployed API accepts
only this; the dev key works only where it's configured, which is never in production. Local
builds made with `dev.json` still use the dev key and skip sign-in.

```mermaid
sequenceDiagram
    participant U as App (phone or laptop)
    participant F as Firebase Authentication
    participant A as API
    U->>F: Sign in with Google
    F-->>U: ID token (expires after an hour; the SDK refreshes it)
    U->>A: request with header "Authorization: Bearer" + ID token
    A->>A: verify the token's signature, expiry and project (google-auth)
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
| Map provider's key (Stadia Maps) | Secret Manager `stadia-map-key`; given to Cloud Run as `DEADBUG_MAP_KEY`, and by the API (`GET /map-key`) to signed-in phones | No. It's added by hand, so it isn't in Terraform's state, GitHub or any build either |
| Neon API key (for Terraform) | `~/.config/deadbug/neon_api_key`, readable only by its owner | No |
| Phone app signing key and its password | `~/.config/deadbug/android-upload.*` on the laptop; Secret Manager `android-upload-key` and `android-upload-password` for GitHub Actions | No. Secret Manager is the backup; losing both means uninstalling the app once to switch keys |
| GCP project, Neon organization, Android fingerprints | `infra/terraform.tfvars` | No (`terraform.tfvars.example` is) |
| Terraform state bucket name | `infra/backend.hcl` | No (`backend.hcl.example` is) |
| Deploy settings for GitHub Actions (project, registry, deployer, `prod.json`) | GitHub repository variables | No. None is a credential; deploys sign in through Workload Identity Federation, and the signing key comes from Secret Manager |
| Local dev key and database URL | `api/.env`, `app/dev.json`, `app/dev-phone.json` | No (`dev.example.json` is) |
| API settings (all `DEADBUG_*`) | Environment variables; defaults in `api/src/deadbug_api/config.py` | Defaults only |
| App settings (`API_BASE_URL`, …) | Compiled in at build time with `--dart-define-from-file` | Example only |

Nothing in the repository identifies an account or contains a credential, which keeps
open-sourcing it straightforward.

## Deploying a change

Pushing to `main` is the usual way. GitHub Actions runs a workflow for each part that changed:

```mermaid
flowchart LR
    push["push to main"] --> api{"api/ changed?"} & app{"app/ changed?"}
    api -- yes --> at["ruff + pytest<br/>(with Postgres)"] --> ad["api/deploy.sh"]
    app -- yes --> pt["flutter analyze<br/>+ flutter test"] --> pd["app/tool/deploy_web.sh"] & pp["app/tool/distribute_phone.sh"]
```

Pull requests get the tests only. A deploy signs in to Google Cloud as the `deadbug-deployer`
service account through Workload Identity Federation: GitHub's short-lived token for the run is
exchanged for a Google one, so no key is stored, and only this repository's `main` branch is
accepted. The deployer can push images, read `database-url` (for migrations), deploy the
Cloud Run service, publish to Hosting, and read the phone signing key and send builds to App
Distribution, and nothing else (`infra/ci.tf`, `infra/phone.tf`). The workflows get
the project, registry, API address and `prod.json` from repository variables, which
`infra/set_github_variables.sh` sets from Terraform's outputs.

**Infrastructure** is never changed by a workflow: `terraform plan -out=change.tfplan`, review,
then `terraform apply change.tfplan`, from the Mac. See [infra/README.md](../infra/README.md).

What each deploy does (the scripts also run from the Mac; see [api/README.md](../api/README.md)
and [app/README.md](../app/README.md)):

| What changed | How it goes out |
|---|---|
| API code | Build the image from `api/Dockerfile`, push it to Artifact Registry, run the database migrations (Alembic), then point Cloud Run at the new image. Cloud Run switches over with no downtime |
| Database tables | An Alembic migration in `api/migrations`, run as part of the API deploy |
| Laptop app | `app/tool/deploy_web.sh`: builds with `prod.json` and publishes to Firebase Hosting |
| Phone app | By hand: build the APK with `prod.json` and install it over the old one (`adb install -r`), which keeps the phone's data, including anything still waiting to upload |


## Local and deployed, side by side

| | Local (development) | Deployed (in use) |
|---|---|---|
| API | `uvicorn --reload` on the Mac, port 8000 | Cloud Run `deadbug-api`, scales from 0 to 2 instances |
| App settings | `dev.json` / `dev-phone.json` | `prod.json`, made by `app/tool/make_prod_config.sh` |
| Database | Postgres 17 in Docker (`docker-compose.yml`) | Neon Postgres 17, free plan |
| Sign-in | Shared dev key | Google sign-in through Firebase |
| Phone reaches the API | Over home Wi-Fi at the Mac's address (`dev-phone.json`) | Over the internet, anywhere |
| Laptop app | `flutter run -d chrome`, or a web build served locally | Firebase Hosting (`*.web.app`) |
| Exercise library | Seeded from free-exercise-db (`api/src/deadbug_api/seed`) | The same seed, run once against Neon |

The deployed phone app is a debug build signed with the Mac's debug key, whose fingerprint is
registered for Google sign-in; a release signing key would need its own fingerprint added.

## Cost

About $0/month at one person's use: Cloud Run scales to zero and bills only while handling
requests, and Neon's free plan, Secret Manager, Artifact Registry (5 images) and Firebase
Authentication all stay inside their free tiers. The project has a $5/month budget alert.

### The phone app

Every push to `main` that changes the app also builds a release APK, signed with the upload key,
and sends it to Firebase App Distribution's `phone` group. The Firebase App Tester app on the phone
shows the new build; tapping Update installs it over the old one, keeping the app's data. The
release notes are the commit message. The version code is the workflow's run number, so each
build is newer than the last.

Debug builds from the laptop (`flutter run`, `flutter build apk --debug`) are signed with the
debug key, so Android won't install them over an App Distribution build without uninstalling
first, which loses anything not yet synced. Use them on an emulator, or wait for the push to main.
A laptop release build (`app/tool/distribute_phone.sh`, with `BUILD_NUMBER` above the last run
number) uses the same upload key, so it can stand in when GitHub Actions can't.

To set up the signing key on another laptop, copy it back from Secret Manager:

```sh
for s in key password; do
  gcloud secrets versions access latest --secret "android-upload-$s" \
    --project <project> --out-file ~/.config/deadbug/android-upload.${s/key/p12}
done
chmod 600 ~/.config/deadbug/android-upload.*
```
