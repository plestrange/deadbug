# Exercise images. The API copies each one here, with its credit in the database, so the
# app never depends on the site it came from. Anyone can read the images (the app loads
# them directly); only the API can add or remove them.

resource "google_storage_bucket" "media" {
  name                        = "${var.project_id}-media"
  location                    = var.region
  storage_class               = "STANDARD"
  uniform_bucket_level_access = true
  public_access_prevention    = "inherited" # public on purpose; see the reader below
  force_destroy               = false

  # The laptop's web build loads images from the browser, so it needs CORS.
  cors {
    origin = [
      "https://${var.project_id}.web.app",
      "https://${var.project_id}.firebaseapp.com",
      "http://localhost",
    ]
    method          = ["GET", "HEAD"]
    response_header = ["Content-Type"]
    max_age_seconds = 3600
  }

  depends_on = [google_project_service.this]
}

resource "google_storage_bucket_iam_member" "media_public" {
  bucket = google_storage_bucket.media.name
  role   = "roles/storage.objectViewer"
  member = "allUsers"
}

resource "google_storage_bucket_iam_member" "api_writes_media" {
  bucket = google_storage_bucket.media.name
  role   = "roles/storage.objectAdmin" # add, replace and remove images
  member = google_service_account.api.member
}
