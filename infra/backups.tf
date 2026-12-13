# Database backups. Neon's free plan can only restore to a point in the last 6 hours
# (database.tf), so a mistake noticed later would be permanent. A nightly GitHub Actions job
# (.github/workflows/backup.yml) and every API deploy, just before it migrates
# (api/deploy.sh), dump the database here with pg_dump. Each copy is kept for 30 days.
#
# The deployer can add copies but not read, replace or delete them, so a broken or misused
# workflow can't wipe the backups. Restoring is done by hand: see README.md.

resource "google_storage_bucket" "backups" {
  name                        = "${var.project_id}-backups"
  location                    = var.region
  storage_class               = "STANDARD"
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"

  lifecycle_rule {
    condition {
      age = 30 # days
    }
    action {
      type = "Delete"
    }
  }

  lifecycle {
    prevent_destroy = true
  }

  depends_on = [google_project_service.this]
}

resource "google_storage_bucket_iam_member" "deployer_adds_backups" {
  bucket = google_storage_bucket.backups.name
  role   = "roles/storage.objectCreator"
  member = google_service_account.deployer.member
}
