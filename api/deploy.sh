#!/usr/bin/env bash
# Deploy the API to Cloud Run: build the image, push it, back up and migrate the database,
# start the new version without traffic, check it, then switch over. If the check fails, the
# old version keeps serving. To go back to an earlier version afterwards, see README.md.
#
#   ./deploy.sh           # everything
#   ./deploy.sh --seed    # also load or refresh the built-in exercise library
#   ./deploy.sh --force   # deploy what's checked out even if it isn't main as pushed
#
# Needs: docker, gcloud (signed in), terraform (initialised in ../infra), uv.
# The registry, API address and backups bucket come from Terraform's outputs, so nothing here
# names an account. GitHub Actions, which has no Terraform state, sets IMAGE_REPOSITORY,
# API_URL, BACKUP_BUCKET and GCP_PROJECT.
set -euo pipefail
cd "$(dirname "$0")"

seed=false
force=false
for arg in "$@"; do
  case $arg in
    --seed) seed=true ;;
    --force) force=true ;;
    *) echo "Unknown option: $arg (see the top of deploy.sh)" >&2; exit 2 ;;
  esac
done

# By hand, only main as it is on GitHub: what's deployed (migrations included) should be
# what's been reviewed. GitHub Actions deploys only main, so it skips this.
if [[ -z ${GITHUB_ACTIONS:-} ]] && ! $force; then
  refuse() {
    echo "$1: not deploying. To deploy what's checked out anyway, use --force." >&2
    exit 1
  }
  [[ $(git branch --show-current) == main ]] || refuse "Not on main"
  [[ -z $(git status --porcelain) ]] || refuse "There are uncommitted changes"
  git fetch --quiet origin main || refuse "Couldn't fetch main from GitHub"
  [[ $(git rev-parse HEAD) == $(git rev-parse origin/main) ]] ||
    refuse "This main isn't the same as GitHub's"
fi

infra=../infra
repository=${IMAGE_REPOSITORY:-$(terraform -chdir="$infra" output -raw image_repository)}
region=$(cut -d- -f1-2 <<<"$repository")              # us-west1-docker… → us-west1
project=$(cut -d/ -f2 <<<"$repository")
tag=$(git rev-parse --short HEAD)$(git diff --quiet HEAD -- . || echo "-dirty")
image="$repository/api:$tag"

echo "==> Building $image"
gcloud auth configure-docker "$region-docker.pkg.dev" --quiet >/dev/null 2>&1  # once; harmless after
# --pull and a new UPGRADED_ON each day: a build on the Mac would otherwise reuse a cached
# base image and OS upgrade, maybe months old (see the Dockerfile).
docker buildx build --platform linux/amd64 --pull --build-arg "UPGRADED_ON=$(date -u +%F)" \
  -t "$image" --push .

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
# The version serving now, to go back to if the switch goes wrong.
previous=$(gcloud run services describe deadbug-api "${run[@]}" --format=json | python3 -c '
import json, sys
traffic = json.load(sys.stdin)["status"]["traffic"]
print(max(traffic, key=lambda t: t.get("percent", 0))["revisionName"])')

echo "==> Starting the new version, with no traffic yet"
# Tagged "candidate", it gets its own address to check it at before anyone uses it.
gcloud run deploy deadbug-api --image="$image" --no-traffic --tag=candidate "${run[@]}"
read -r revision candidate < <(
  gcloud run services describe deadbug-api "${run[@]}" --format=json | python3 -c '
import json, sys
tagged = [t for t in json.load(sys.stdin)["status"]["traffic"] if t.get("tag") == "candidate"]
print(tagged[0]["revisionName"], tagged[0]["url"])'
) || true # an empty answer is caught just below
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
  # Starting it with --no-traffic left traffic on $previous by name: leave it there, and
  # take the failed version's address away. (Cloud Run won't delete a service's newest
  # version.) The next deploy that passes moves traffic to the newest again.
  gcloud run services update-traffic deadbug-api --remove-tags=candidate "${run[@]}"
  echo "The new version, $revision, failed its check; $previous is still serving." >&2
  exit 1
}

# To the newest version, rather than to it by name: a settings change made with Terraform
# later creates a newer one, which then gets the traffic too.
echo "==> Switching all traffic to $revision"
gcloud run services update-traffic deadbug-api --to-latest "${run[@]}"

echo "==> Checking it"
url=${API_URL:-$(terraform -chdir="$infra" output -raw api_url)}
check "$url" || {
  echo "The public address failed its check: going back to $previous." >&2
  gcloud run services update-traffic deadbug-api --to-revisions="$previous=100" "${run[@]}"
  echo "Traffic is on $previous by name now; see README.md, Going back." >&2
  exit 1
}
