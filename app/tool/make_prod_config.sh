#!/usr/bin/env bash
# Write prod.json: the settings production builds are compiled with
# (flutter build … --dart-define-from-file=prod.json). It names the Firebase project and
# apps, so it isn't committed; this rebuilds it from Terraform's outputs and Firebase.
set -euo pipefail
cd "$(dirname "$0")/.."

infra=../infra
project=$(terraform -chdir="$infra" output -raw image_repository | cut -d/ -f2)
web_app=$(terraform -chdir="$infra" output -raw firebase_web_app_id)
android_app=$(terraform -chdir="$infra" output -raw firebase_android_app_id)
api_url=$(terraform -chdir="$infra" output -raw api_url)

web=$(firebase apps:sdkconfig WEB "$web_app" --project "$project" 2>/dev/null)
android=$(firebase apps:sdkconfig ANDROID "$android_app" --project "$project" 2>/dev/null)

python3 - "$api_url" "$web" "$android" > prod.json <<'PY'
import json, sys

api_url, web, android = sys.argv[1], json.loads(sys.argv[2]), json.loads(sys.argv[3])
client = android["client"][0]
web_client = next(o for o in client["oauth_client"] if o["client_type"] == 3)
json.dump(
    {
        "API_BASE_URL": api_url,
        "FIREBASE_PROJECT_ID": web["projectId"],
        "FIREBASE_SENDER_ID": web["messagingSenderId"],
        "FIREBASE_AUTH_DOMAIN": web["authDomain"],
        "FIREBASE_WEB_API_KEY": web["apiKey"],
        "FIREBASE_WEB_APP_ID": web["appId"],
        "FIREBASE_ANDROID_API_KEY": client["api_key"][0]["current_key"],
        "FIREBASE_ANDROID_APP_ID": client["client_info"]["mobilesdk_app_id"],
        # Android's Google sign-in asks for a token addressed to this (web) client.
        "GOOGLE_SERVER_CLIENT_ID": web_client["client_id"],
    },
    sys.stdout,
    indent=2,
)
PY
echo "Wrote prod.json"
