#!/usr/bin/env bash
# Deploy the API to Cloud Run: build the image, push it, back up and migrate the database,
# start the new version without traffic, check it, then switch over. If the check fails, the
# old version keeps serving. To go back to an earlier version afterwards, see README.md.
#
#   ./deploy.sh           # everything
#   ./deploy.sh --seed    # also load or refresh the built-in exercise library
#
# Needs: docker, gcloud (signed in), terraform (initialised in ../infra), uv.
# The registry, API address and backups bucket come from Terraform's outputs, so nothing here
# names an account. GitHub Actions, which has no Terraform state, sets IMAGE_REPOSITORY,
# API_URL, BACKUP_BUCKET and GCP_PROJECT.
set -euo pipefail
cd "$(dirname "$0")"

seed=false
[[ "${1:-}" == "--seed" ]] && seed=true

infra=../infra
repository=${IMAGE_REPOSITORY:-$(terraform -chdir="$infra" output -raw image_repository)}
region=$(cut -d- -f1-2 <<<"$repository")              # us-west1-docker… → us-west1
project=$(cut -d/ -f2 <<<"$repository")
tag=$(git rev-parse --short HEAD)$(git diff --quiet HEAD -- . || echo "-dirty")
image="$repository/api:$tag"

echo "==> Building $image"
gcloud auth configure-docker "$region-docker.pkg.dev" --quiet >/dev/null 2>&1  # once; harmless after
docker buildx build --platform linux/amd64 -t "$image" --push .

# A copy from just before the migration, in case it goes wrong. No backup, no deploy.
GCP_PROJECT=$project ./backup.sh pre-deploy "$tag"

echo "==> Migrating the database"
DEADBUG_DATABASE_URL=$(gcloud secrets versions access latest --secret=database-url \
  --project="$project" --quiet) uv run alembic upgrade head

if $seed; then
  echo "==> Loading the exercise library"
  DEADBUG_DATABASE_URL=$(gcloud secrets versions access latest --secret=database-url \
    --project="$project" --quiet) uv run python -m deadbug_api.seed.free_exercise_db
fi

run=(--region="$region" --project="$project" --quiet)

echo "==> Starting the new version, with no traffic yet"
# Tagged "candidate", it gets its own address to check it at before anyone uses it.
gcloud run deploy deadbug-api --image="$image" --no-traffic --tag=candidate "${run[@]}"
read -r revision candidate < <(
  gcloud run services describe deadbug-api "${run[@]}" --format=json | python3 -c '
import json, sys
tagged = [t for t in json.load(sys.stdin)["status"]["traffic"] if t.get("tag") == "candidate"]
print(tagged[0]["revisionName"], tagged[0]["url"])'
)
[[ -n ${revision:-} && -n ${candidate:-} ]] || {
  echo "Couldn't find the new version; the old one is still serving." >&2
  exit 1
}

# /health reaches the database. A few tries: Neon may take a moment to wake.
check() {
  curl -fsS --retry 5 --retry-all-errors --retry-delay 3 --max-time 30 "$1/health" && echo
}

echo "==> Checking $revision at $candidate"
check "$candidate" || {
  echo "The new version failed its check; the old one is still serving." >&2
  exit 1
}

echo "==> Switching all traffic to $revision"
gcloud run services update-traffic deadbug-api --to-revisions="$revision=100" "${run[@]}"

echo "==> Checking it"
url=${API_URL:-$(terraform -chdir="$infra" output -raw api_url)}
check "$url"
