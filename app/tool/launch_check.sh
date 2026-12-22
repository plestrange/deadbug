#!/usr/bin/env bash
# Opens a release build on a running emulator and fails if it crashes: catches what unit
# tests can't, like R8 removing code that's only reached by reflection (2026-11-29:
# WorkManager's database, which crashed the app at launch).
#
#   tool/launch_check.sh path/to/app-release.apk
set -euo pipefail

apk=$1
app=com.plestrange.deadbug
adb install -r "$apk"
# Allowed everything, so the 15-minute import gets scheduled and runs once too. Not every
# image has every permission; those that don't just skip that part.
for p in READ_EXERCISE READ_DISTANCE READ_HEART_RATE READ_SPEED READ_ELEVATION_GAINED \
  READ_TOTAL_CALORIES_BURNED READ_HEALTH_DATA_IN_BACKGROUND; do
  adb shell pm grant "$app" "android.permission.health.$p" || true
done
adb shell pm grant "$app" android.permission.POST_NOTIFICATIONS || true
adb logcat -c
adb shell am start -W -n "$app/.MainActivity"
sleep 20

crashes=$(adb logcat -d -b crash)
if [ -n "$crashes" ] || [ -z "$(adb shell pidof "$app")" ]; then
  echo "The app crashed or isn't running:" >&2
  echo "$crashes" >&2
  exit 1
fi
# An error before the first screen hangs the app without crashing it (2026-12-21:
# Firebase's "already exists" in main()); the Error log prints each one as "Uncaught:".
uncaught=$(adb logcat -d -s flutter | grep -A3 'Uncaught:' || true)
if [ -n "$uncaught" ]; then
  echo "An uncaught error while opening:" >&2
  echo "$uncaught" >&2
  exit 1
fi
echo "Opened and still running after 20 s."
