# Dead Bug infrastructure

Terraform for everything the deployed app runs on:

- **Neon** Postgres (free plan, `aws-us-west-2`), with the `deadbug` database and role.
- **Cloud Run** service `deadbug-api` (`us-west1`), its service account, and
  **Artifact Registry** for its images (the last 5 are kept).
- **Secret Manager** secrets, read by the API at startup: `database-url`, and
  `stadia-map-key`, the map provider's key, which the API gives to signed-in phones
  (`maps.tf`). `phone.tf` adds the phone app's signing key, for deploys.
- **Firebase**: the project, Authentication (Identity Platform), and the web and Android
  apps. Hosting serves the laptop's web build from the default site.
- **Deploys from GitHub Actions**: the `deadbug-deployer` service account, which this
  repository's `main` branch signs in as through Workload Identity Federation (`ci.tf`).
- **Backups**: the `PROJECT-backups` bucket (`backups.tf`), which holds a nightly copy of the
  database and one from before each deploy's migration, each for 30 days.

Expected cost is about $0/month at one person's use; the project has a $5/month budget alert.

## Setup (once)

1. Tools: `brew install hashicorp/tap/terraform firebase-cli` and `brew install --cask gcloud-cli`.
2. Sign in: `gcloud auth login` and `gcloud auth application-default login`.
3. A GCP project with billing, and a bucket for Terraform's state:
   `gcloud storage buckets create gs://PROJECT-tfstate --location=us-west1 --uniform-bucket-level-access --public-access-prevention`
   then `gcloud storage buckets update gs://PROJECT-tfstate --versioning`.
4. A Neon account and API key, saved where only you can read it:
   `~/.config/deadbug/neon_api_key` (`chmod 600`).
5. Copy `terraform.tfvars.example` to `terraform.tfvars` and `backend.hcl.example` to
   `backend.hcl`, and fill them in. Neither is committed.
6. `terraform init -backend-config=backend.hcl`
7. First apply: follow [The map key](#the-map-key) below, since the API won't start until that
   secret has a value.
8. After the first apply: `./set_github_variables.sh`, which gives the GitHub Actions
   deploys their settings (rerun it when an output or `app/prod.json` changes).

## Changing it

```
terraform plan -out=change.tfplan
terraform apply change.tfplan
```

Terraform's state holds the database password (it's in the private, versioned state bucket);
plan files can too, so they're never committed.

## Done by hand

- **Google sign-in**: in the Firebase console, Authentication → Sign-in method → Google →
  Enable. This also creates its OAuth client, which Terraform can't.
- **Android fingerprints**: Google sign-in only works for app builds signed with a key listed
  in `android_sha1_hashes` (lowercase hex, no colons). Get one with
  `keytool -list -v -keystore KEYSTORE -alias ALIAS`.

## The map key

Maps come from [Stadia Maps](https://stadiamaps.com) (free plan). The website is allowed by
its domain, in Stadia's dashboard; the phone needs a key. Terraform makes only the empty
secret `stadia-map-key`, so the key never reaches its state.

Cloud Run won't start a version that names a secret with no value, so on a new project the
order matters:

1. Make the secret and let the API read it:

   ```
   terraform plan -target=google_secret_manager_secret.stadia_map_key \
     -target=google_secret_manager_secret_iam_member.api_reads_stadia_map_key -out=change.tfplan
   terraform apply change.tfplan
   ```

2. Make a key in Stadia's dashboard, allow the site's domain there, and add the key. This
   asks for it without showing it or keeping it in the shell's history:

   ```
   read -rs KEY && printf %s "$KEY" | gcloud secrets versions add stadia-map-key --project PROJECT --data-file=-; unset KEY
   ```

3. Plan and apply the rest, as above.

To change the key, make a new one in Stadia's dashboard and add it with the command in step 2.
The API reads it when it starts, so run the API workflow on GitHub (or `api/deploy.sh`) to
have it used straight away. Once the phone has opened a map with the new key, delete the old
one in Stadia's dashboard, and turn off its version here:

```
gcloud secrets versions list stadia-map-key --project PROJECT
gcloud secrets versions disable OLD_VERSION --secret=stadia-map-key --project PROJECT
```

Never disable the newest version: the API reads that one, and can't start without it.

## Restoring a backup

Neon can restore to any point in the last 6 hours itself (console → Backup & Restore). For
anything older, use a copy from the backups bucket. You need `roles/storage.objectViewer` on
it, which the project's owner already has.

1. Pick a copy: `gcloud storage ls gs://PROJECT-backups/nightly/ gs://PROJECT-backups/pre-deploy/`
2. Download it: `gcloud storage cp gs://PROJECT-backups/nightly/DATE.dump .`
3. Try it locally first, in the docker-compose Postgres (`docker compose up -d` at the top).
   Neon gives every column a `pg_attver` setting that only Neon understands, so those lines
   are left out:

   ```
   docker exec deadbug-postgres-1 psql -U deadbug -c 'create database restored'
   docker exec -i deadbug-postgres-1 pg_restore --no-owner --no-privileges -f - < DATE.dump \
     | grep -vE '^ALTER TABLE ONLY .* ALTER COLUMN .* SET \(pg_attver=[0-9]+\);$' \
     | docker exec -i deadbug-postgres-1 psql -U deadbug -d restored -v ON_ERROR_STOP=1 --single-transaction
   ```

4. To put it back in production, restore into a new Neon branch rather than over `main`
   (console → Branches → New branch → empty, then `pg_restore --no-owner --no-privileges
   -d "BRANCH_URL" DATE.dump` with its connection string), check it, and only then
   replace `main` with it or copy the rows you need across.

The API's image is deployed separately; Terraform starts the service with a placeholder image
and leaves the image alone after that.
