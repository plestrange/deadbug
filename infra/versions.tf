terraform {
  required_version = ">= 1.9"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 8.6.0"
    }
    google-beta = {
      source  = "hashicorp/google-beta"
      version = "~> 8.6.0"
    }
    neon = {
      source  = "kislerdm/neon"
      version = "~> 0.18.0"
    }
  }

  # The bucket is set in backend.hcl (not committed): terraform init -backend-config=backend.hcl
  backend "gcs" {
    prefix = "deadbug"
  }
}

# Charge API quota to this project, not to the signed-in user's credentials
# (some APIs, like Identity Platform, refuse user credentials without it).
provider "google" {
  project               = var.project_id
  region                = var.region
  user_project_override = true
  billing_project       = var.project_id
}

provider "google-beta" {
  project               = var.project_id
  region                = var.region
  user_project_override = true
  billing_project       = var.project_id
}

provider "neon" {
  api_key = trimspace(file(pathexpand(var.neon_api_key_file)))
}
