variable "project_id" {
  description = "The GCP project everything runs in."
  type        = string
}

variable "region" {
  description = "GCP region for Cloud Run and Artifact Registry. Keep it near the Neon region."
  type        = string
  default     = "us-west1" # Oregon
}

variable "neon_org_id" {
  description = "Neon organization the database project belongs to (Neon's API requires it)."
  type        = string
}

variable "neon_region" {
  description = "Neon region, near the GCP region."
  type        = string
  default     = "aws-us-west-2" # Oregon
}

variable "neon_api_key_file" {
  description = "File holding the Neon API key, kept outside the repo."
  type        = string
  default     = "~/.config/deadbug/neon_api_key"
}

variable "android_sha1_hashes" {
  description = "SHA-1 fingerprints (lowercase hex, no colons) of the keys the Android app is signed with; Google sign-in only works for these."
  type        = list(string)
  default     = []
}

variable "github_repository" {
  description = "The GitHub repository (owner/name) whose main branch may deploy."
  type        = string
}
