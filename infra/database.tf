# Postgres on Neon's free plan, near Cloud Run. The project comes with the
# database and its owner role.
resource "neon_project" "this" {
  name       = "deadbug"
  org_id     = var.neon_org_id
  region_id  = var.neon_region
  pg_version = 17

  # The free plan keeps at most 6 hours of point-in-time restore history; older copies
  # are in the backups bucket (backups.tf).
  history_retention_seconds = 21600

  branch {
    name          = "main"
    database_name = "deadbug"
    role_name     = "deadbug"
  }

  # Destroying the project deletes the database with it. Terraform refuses any plan that
  # would, including one that replaces it because a setting changed.
  lifecycle {
    prevent_destroy = true
  }
}

locals {
  # The API's SQLAlchemy URL: Neon's connection string (which starts
  # "postgres://") with the psycopg driver.
  database_url = replace(neon_project.this.connection_uri, "/^postgres(ql)?:\\/\\//", "postgresql+psycopg://")
}
