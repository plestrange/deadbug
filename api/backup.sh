#!/usr/bin/env bash
# Copy the production database to the backups bucket (infra/backups.tf).
#
#   ./backup.sh nightly            # gs://BUCKET/nightly/2026-12-12T040000Z.dump
#   ./backup.sh pre-deploy abc123  # gs://BUCKET/pre-deploy/2026-12-12T040000Z-abc123.dump
#
# The copy is pg_dump's custom format; README.md in infra/ says how to restore one. It is
# checked (pg_restore can read it and it holds the users table) before it's uploaded.
# Set DUMP to keep the file at that path, as the nightly job does to test a restore.
#
# Needs: docker (pg_dump runs in postgres:17, to match Neon), gcloud (signed in), and
# terraform (initialised in ../infra) unless BACKUP_BUCKET and GCP_PROJECT are set.
set -euo pipefail
cd "$(dirname "$0")"

kind=${1:?nightly or pre-deploy}
label=${2:-}
infra=../infra
bucket=${BACKUP_BUCKET:-$(terraform -chdir="$infra" output -raw backup_bucket)}
project=${GCP_PROJECT:-$(terraform -chdir="$infra" output -raw image_repository | cut -d/ -f2)}
name="$kind/$(date -u +%Y-%m-%dT%H%M%SZ)${label:+-$label}.dump"
dump=${DUMP:-$(mktemp)}
[[ -n ${DUMP:-} ]] || trap 'rm -f "$dump"' EXIT # the upload adds its own files to this

# The secret is SQLAlchemy's URL (postgresql+psycopg://…); libpq wants postgresql://…
PGURL=$(gcloud secrets versions access latest --secret=database-url --project="$project" \
  --quiet | sed 's/^postgresql+psycopg:/postgresql:/')
export PGURL

echo "==> Dumping the database"
docker run --rm -e PGURL postgres:17-alpine \
  sh -c 'pg_dump --format=custom --no-owner --no-privileges --dbname="$PGURL"' >"$dump"
docker run --rm -i postgres:17-alpine pg_restore --list <"$dump" | grep ' TABLE public users ' >/dev/null \
  || { echo "The dump has no users table; not uploading it." >&2; exit 1; }

# Straight to Cloud Storage's XML API, not gcloud storage cp: cp first looks for an existing
# copy, which needs read access the deployer doesn't have. if-generation-match 0 means
# create only, never replace; the MD5 makes Cloud Storage refuse a copy damaged on the way.
# Up to 3 tries; a connection that stalls for a minute counts as no answer. A 412 on a retry
# means an earlier try got there and only its answer was lost, so it counts as done.
echo "==> Uploading gs://$bucket/$name ($(du -h "$dump" | cut -f1))"
headers=$(mktemp) body=$(mktemp)
trap 'rm -f "$headers" "$body"; [[ -n ${DUMP:-} ]] || rm -f "$dump"' EXIT
token=$(gcloud auth print-access-token --quiet)
cat >"$headers" <<END
Authorization: Bearer $token
Content-Type: application/octet-stream
x-goog-if-generation-match: 0
x-goog-hash: md5=$(openssl md5 -binary "$dump" | base64)
END
for try in 1 2 3; do
  : >"$body" # no answer leaves it empty, not holding the last try's
  code=$(curl -sS -o "$body" -w '%{http_code}' -X PUT --upload-file "$dump" -H @"$headers" \
    --connect-timeout 20 --speed-limit 1024 --speed-time 60 \
    "https://storage.googleapis.com/$bucket/$name") || code=000 # 000: no answer
  case $code in
    2??) exit 0 ;;
    412) ((try > 1)) && exit 0 ;;
    000 | 408 | 429 | 5??)
      echo "Try $try: $code $(cat "$body")" >&2
      ((try < 3)) && sleep $((try * 5)) && continue ;;
  esac
  break
done
echo "Upload failed: $code $(cat "$body")" >&2
exit 1
