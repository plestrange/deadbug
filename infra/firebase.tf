# Firebase on the same project: sign-in for the app, and Hosting for the
# laptop's web build (deployed with the Firebase CLI to the default site).

resource "google_firebase_project" "this" {
  provider   = google-beta
  project    = var.project_id
  depends_on = [google_project_service.this]
}

# Firebase Authentication. The Google sign-in provider itself is switched on
# once in the Firebase console, which also creates its OAuth client.
resource "google_identity_platform_config" "auth" {
  project = var.project_id

  authorized_domains = [
    "localhost",
    "${var.project_id}.firebaseapp.com",
    "${var.project_id}.web.app",
  ]

  depends_on = [google_firebase_project.this]
}

resource "google_firebase_web_app" "laptop" {
  provider        = google-beta
  project         = var.project_id
  display_name    = "Dead Bug (web)"
  deletion_policy = "DELETE"
  depends_on      = [google_firebase_project.this]
}

resource "google_firebase_android_app" "phone" {
  provider        = google-beta
  project         = var.project_id
  display_name    = "Dead Bug (Android)"
  package_name    = "com.plestrange.deadbug"
  sha1_hashes     = var.android_sha1_hashes
  deletion_policy = "DELETE"
  depends_on      = [google_firebase_project.this]
}
