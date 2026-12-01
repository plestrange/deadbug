#!/usr/bin/env bash
# Build the phone app with the production settings, signed with the release key, and send
# it to Firebase App Distribution. The phone's App Tester app then offers it to install,
# keeping the app's data. GitHub Actions runs this on every push to main; it writes
# prod.json, sets GCP_PROJECT and BUILD_NUMBER, and fetches the key (see app.yml).
#
# BUILD_NUMBER becomes Android's version code, which must go up with each build, or the
# phone refuses the update. CI uses its run number.
#
#   tool/distribute_phone.sh [path/to/app-release.apk]
#
# Given an APK (CI builds one, checks it launches, then passes it here), sends that as it
# is; otherwise builds one first.
set -euo pipefail
cd "$(dirname "$0")/.."

[[ -f prod.json ]] || ./tool/make_prod_config.sh
project=${GCP_PROJECT:-$(terraform -chdir=../infra output -raw image_repository | cut -d/ -f2)}
android_app=$(python3 -c 'import json; print(json.load(open("prod.json"))["FIREBASE_ANDROID_APP_ID"])')
# App Distribution refuses personal (laptop) credentials without a quota project.
export GOOGLE_CLOUD_QUOTA_PROJECT=${GOOGLE_CLOUD_QUOTA_PROJECT:-$project}
notes=${RELEASE_NOTES:-$(git log -1 --format=%s)}

apk=${1:-}
if [[ -z $apk ]]; then
  # arm64 only (every recent phone), a third the size of the all-in-one APK.
  flutter build apk --release --dart-define-from-file=prod.json --target-platform android-arm64 \
    ${BUILD_NUMBER:+--build-number "$BUILD_NUMBER"}
  apk=build/app/outputs/flutter-apk/app-release.apk
fi
firebase appdistribution:distribute "$apk" \
  --project "$project" --app "$android_app" --groups phone --release-notes "$notes"
