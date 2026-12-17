# The phone app's release builds, which GitHub Actions signs and sends to Firebase App
# Distribution on every push to main. The phone's App Tester app offers each one to install.
#
# The signing key lives in Secret Manager so the deployer can read it. Terraform makes only
# the empty secrets; app/tool/upload_signing_key.sh adds the key itself from
# ~/.config/deadbug/, so it never passes through Terraform's state. Its fingerprint is in
# android_sha1_hashes, or Google sign-in fails on those builds.

resource "google_project_service" "app_distribution" {
  service            = "firebaseappdistribution.googleapis.com"
  disable_on_destroy = false
}

resource "google_secret_manager_secret" "android_signing" {
  for_each  = toset(["android-upload-key", "android-upload-password"])
  secret_id = each.value
  replication {
    auto {}
  }
  depends_on = [google_project_service.this]

  # Deleting a secret deletes every version of it. Without this key, updates won't install
  # over the app, and reinstalling loses the phone's local data; the other copy is only on
  # the laptop. deletion_protection is kept in Terraform's state, so it still holds if this
  # block is removed or renamed (set it false and apply first, to delete on purpose);
  # prevent_destroy stops plans that would delete them while the block is here.
  deletion_protection = true
  lifecycle {
    prevent_destroy = true
  }
}

resource "google_secret_manager_secret_iam_member" "deployer_reads_android_signing" {
  for_each  = google_secret_manager_secret.android_signing
  secret_id = each.value.id
  role      = "roles/secretmanager.secretAccessor"
  member    = google_service_account.deployer.member
}

resource "google_project_iam_member" "deployer_distributes_app" {
  project    = var.project_id
  role       = "roles/firebaseappdistro.admin"
  member     = google_service_account.deployer.member
  depends_on = [google_project_service.app_distribution]
}
