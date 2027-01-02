# The map provider's key (Stadia Maps), which the API gives to signed-in phones.
#
# Terraform makes only the empty secret; the key is added by hand (see README.md), so it never
# passes through Terraform's state. The API won't start a new version until the secret has a
# value, so on a new project make this first, add the key, and then apply the rest.

resource "google_secret_manager_secret" "stadia_map_key" {
  secret_id = "stadia-map-key"
  replication {
    auto {}
  }
  depends_on = [google_project_service.this]
}

resource "google_secret_manager_secret_iam_member" "api_reads_stadia_map_key" {
  secret_id = google_secret_manager_secret.stadia_map_key.id
  role      = "roles/secretmanager.secretAccessor"
  member    = google_service_account.api.member
}
