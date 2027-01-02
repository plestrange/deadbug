# The map provider's key (Stadia Maps), which the API gives to signed-in phones.
#
# The key is added by hand (see README.md), so it never passes through Terraform's state.

resource "google_secret_manager_secret" "stadia_map_key" {
  secret_id = "stadia-map-key"
  replication {
    auto {}
  }
  depends_on = [google_project_service.this]
}

# A blank first version, which the API reads as no key. Cloud Run won't start the API while a
# secret it names has no value, so this keeps the API working until the key is added as a newer
# version. Leave it in place: made again, it would be the newest, and hide the key.
resource "google_secret_manager_secret_version" "stadia_map_key_blank" {
  secret      = google_secret_manager_secret.stadia_map_key.id
  secret_data = "\n"
}

resource "google_secret_manager_secret_iam_member" "api_reads_stadia_map_key" {
  secret_id = google_secret_manager_secret.stadia_map_key.id
  role      = "roles/secretmanager.secretAccessor"
  member    = google_service_account.api.member
}
