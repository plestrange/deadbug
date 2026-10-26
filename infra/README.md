# Dead Bug infrastructure

Terraform for everything the deployed app runs on:

- **Neon** Postgres (free plan, `aws-us-west-2`), with the `deadbug` database and role.
- **Cloud Run** service `deadbug-api` (`us-west1`), its service account, and
  **Artifact Registry** for its images (the last 5 are kept).
- **Secret Manager** secret `database-url`, read by the API at startup.
- **Cloud Storage** bucket `PROJECT-media` for exercise images: anyone can read them, and
  only the API (and you) can write. See `media.tf`.
- **Firebase**: the project, Authentication (Identity Platform), and the web and Android
  apps. Hosting serves the laptop's web build from the default site.
- **Deploys from GitHub Actions**: the `deadbug-deployer` service account, which this
  repository's `main` branch signs in as through Workload Identity Federation (`ci.tf`).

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
7. After the first apply: `./set_github_variables.sh`, which gives the GitHub Actions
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

The API's image is deployed separately; Terraform starts the service with a placeholder image
and leaves the image alone after that.
