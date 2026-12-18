#!/usr/bin/env bash
# Build the laptop app with the production settings and publish it on Firebase Hosting.
# "no-cache" (firebase.json) makes browsers check for a new version on every load, so a
# deploy shows up on the next refresh. GitHub Actions, which has no Terraform state, writes
# prod.json itself and sets GCP_PROJECT and APP_BUILD (the run number, shown in the menu).
set -euo pipefail
cd "$(dirname "$0")/.."

[[ -f prod.json ]] || ./tool/make_prod_config.sh
project=${GCP_PROJECT:-$(terraform -chdir=../infra output -raw image_repository | cut -d/ -f2)}

flutter build web --release --dart-define-from-file=prod.json \
  --dart-define=APP_BUILD="${APP_BUILD:-}" --output build/web-prod
# A tab left open compares this with its own build and offers to reload
# (lib/web/update_check.dart). Only CI builds have a number to compare.
if [[ -n "${APP_BUILD:-}" ]]; then
  printf '{"build": "%s"}\n' "$APP_BUILD" > build/web-prod/build.json
else
  rm -f build/web-prod/build.json # not one left from an earlier build
fi
firebase deploy --only hosting --project "$project"
