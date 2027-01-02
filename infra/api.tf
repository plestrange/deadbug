# The API on Cloud Run: its image registry, identity, database secret and service.

resource "google_artifact_registry_repository" "images" {
  repository_id = "deadbug"
  location      = var.region
  format        = "DOCKER"
  description   = "Dead Bug API images"

  # Keep the last few images, so storage stays inside the free tier.
  cleanup_policies {
    id     = "keep-recent"
    action = "KEEP"
    most_recent_versions {
      keep_count = 5
    }
  }
  cleanup_policies {
    id     = "delete-older"
    action = "DELETE"
    condition {
      older_than = "2592000s" # 30 days; the KEEP rule above wins for recent ones
    }
  }

  depends_on = [google_project_service.this]
}

resource "google_service_account" "api" {
  account_id   = "deadbug-api"
  display_name = "Dead Bug API (Cloud Run)"
  depends_on   = [google_project_service.this]
}

# The connection string, including the password. Terraform's state (in the
# private state bucket) also holds it.
resource "google_secret_manager_secret" "database_url" {
  secret_id = "database-url"
  replication {
    auto {}
  }
  depends_on = [google_project_service.this]
}

resource "google_secret_manager_secret_version" "database_url" {
  secret      = google_secret_manager_secret.database_url.id
  secret_data = local.database_url
}

resource "google_secret_manager_secret_iam_member" "api_reads_database_url" {
  secret_id = google_secret_manager_secret.database_url.id
  role      = "roles/secretmanager.secretAccessor"
  member    = google_service_account.api.member
}

resource "google_cloud_run_v2_service" "api" {
  name                = "deadbug-api"
  location            = var.region
  ingress             = "INGRESS_TRAFFIC_ALL"
  deletion_protection = false

  template {
    service_account = google_service_account.api.email

    scaling {
      min_instance_count = 0 # nothing runs (or costs) while idle
      max_instance_count = 2
    }

    containers {
      # A placeholder until the first deploy; deploys change the image, and
      # Terraform leaves it alone (see lifecycle below).
      image = "us-docker.pkg.dev/cloudrun/container/hello"

      resources {
        limits = {
          cpu    = "1"
          memory = "512Mi"
        }
        cpu_idle          = true # billed only while handling requests
        startup_cpu_boost = true
      }

      env {
        name = "DEADBUG_DATABASE_URL"
        value_source {
          secret_key_ref {
            secret  = google_secret_manager_secret.database_url.secret_id
            version = "latest"
          }
        }
      }
      env {
        name = "DEADBUG_MAP_KEY"
        value_source {
          secret_key_ref {
            secret  = google_secret_manager_secret.stadia_map_key.secret_id
            version = "latest"
          }
        }
      }
      env {
        name  = "DEADBUG_FIREBASE_PROJECT_ID"
        value = var.project_id
      }
      env {
        name  = "DEADBUG_CORS_ORIGIN_REGEX"
        value = "https://${var.project_id}\\.(web\\.app|firebaseapp\\.com)|http://(localhost|127\\.0\\.0\\.1)(:\\d+)?"
      }
    }
  }

  lifecycle {
    ignore_changes = [
      template[0].containers[0].image,
      # Deploys move traffic, with a check in between and a tag on the version being
      # checked (api/deploy.sh); Terraform leaves it to them.
      traffic,
      client,
      client_version,
    ]
  }

  depends_on = [
    google_project_service.this,
    google_secret_manager_secret_iam_member.api_reads_database_url,
    google_secret_manager_secret_iam_member.api_reads_stadia_map_key,
    google_secret_manager_secret_version.database_url,
    google_secret_manager_secret_version.stadia_map_key_blank,
  ]
}

# Anyone may call it: the API checks each request's Firebase sign-in itself.
resource "google_cloud_run_v2_service_iam_member" "public" {
  name     = google_cloud_run_v2_service.api.name
  location = google_cloud_run_v2_service.api.location
  role     = "roles/run.invoker"
  member   = "allUsers"
}
