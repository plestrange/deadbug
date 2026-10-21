output "api_url" {
  description = "The API's address, for the app's config."
  value       = google_cloud_run_v2_service.api.uri
}

output "image_repository" {
  description = "Where API images are pushed."
  value       = "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.images.repository_id}"
}

output "neon_project_id" {
  value = neon_project.this.id
}

output "firebase_web_app_id" {
  value = google_firebase_web_app.laptop.app_id
}

output "firebase_android_app_id" {
  value = google_firebase_android_app.phone.app_id
}
