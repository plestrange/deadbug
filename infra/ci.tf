# Deploys from GitHub Actions. A workflow on the main branch of var.github_repository signs
# in as the deployer service account through Workload Identity Federation: GitHub's token
# for the run is exchanged for a short-lived Google one, so no key is stored anywhere.
#
# The deployer can push API images, run migrations (it reads database-url), deploy the
# Cloud Run service, publish to Firebase Hosting, sign and send phone builds to App
# Distribution (phone.tf), and add database backups (backups.tf). It can't change anything
# else; Terraform stays a manual step.

resource "google_iam_workload_identity_pool" "github" {
  workload_identity_pool_id = "github"
  display_name              = "GitHub Actions"
  depends_on                = [google_project_service.this]
}

# The workflows that sign in to Google Cloud. A new one has to be added here, then applied.
locals {
  signing_in_workflows = ["api.yml", "app.yml", "android-build.yml", "backup.yml"]
}

resource "google_iam_workload_identity_pool_provider" "github" {
  workload_identity_pool_id          = google_iam_workload_identity_pool.github.workload_identity_pool_id
  workload_identity_pool_provider_id = "github"
  display_name                       = "GitHub"

  oidc {
    issuer_uri = "https://token.actions.githubusercontent.com"
  }
  attribute_mapping = {
    "google.subject"       = "assertion.sub"
    "attribute.repository" = "assertion.repository"
    "attribute.ref"        = "assertion.ref"
  }
  # Only the deploy and backup workflows, on this repository's main branch, started by a push,
  # the schedule or by hand. Pull requests and other branches can't sign in, and neither can a
  # job started by a comment (the Claude workflows), which also runs as main.
  # job_workflow_ref names the workflow file whose job asks, so for app.yml's Android build it's
  # android-build.yml.
  attribute_condition = join(" && ", [
    "assertion.repository == '${var.github_repository}'",
    "assertion.ref == 'refs/heads/main'",
    "assertion.event_name in ['push', 'schedule', 'workflow_dispatch']",
    "assertion.job_workflow_ref in [${join(", ", [
      for f in local.signing_in_workflows : "'${var.github_repository}/.github/workflows/${f}@refs/heads/main'"
    ])}]",
  ])
}

resource "google_service_account" "deployer" {
  account_id   = "deadbug-deployer"
  display_name = "Dead Bug deploys (GitHub Actions)"
  depends_on   = [google_project_service.this]
}

resource "google_service_account_iam_member" "github_is_deployer" {
  service_account_id = google_service_account.deployer.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/${google_iam_workload_identity_pool.github.name}/attribute.repository/${var.github_repository}"
}

resource "google_artifact_registry_repository_iam_member" "deployer_pushes_images" {
  repository = google_artifact_registry_repository.images.name
  location   = google_artifact_registry_repository.images.location
  role       = "roles/artifactregistry.writer"
  member     = google_service_account.deployer.member
}

resource "google_secret_manager_secret_iam_member" "deployer_reads_database_url" {
  secret_id = google_secret_manager_secret.database_url.id
  role      = "roles/secretmanager.secretAccessor"
  member    = google_service_account.deployer.member
}

resource "google_cloud_run_v2_service_iam_member" "deployer_deploys_api" {
  name     = google_cloud_run_v2_service.api.name
  location = google_cloud_run_v2_service.api.location
  role     = "roles/run.developer"
  member   = google_service_account.deployer.member
}

# Deploying a revision that runs as the API's service account needs permission to act as it.
resource "google_service_account_iam_member" "deployer_acts_as_api" {
  service_account_id = google_service_account.api.name
  role               = "roles/iam.serviceAccountUser"
  member             = google_service_account.deployer.member
}

resource "google_project_iam_member" "deployer" {
  for_each = toset([
    "roles/firebasehosting.admin",
    "roles/serviceusage.serviceUsageConsumer", # the Firebase CLI checks the project's APIs
  ])
  project = var.project_id
  role    = each.value
  member  = google_service_account.deployer.member
}
