#!/usr/bin/env bash
# Waits until the API this web app will meet has deployed: the newest API run on main
# for this commit ($SHA) or an earlier one. Fails if that run didn't succeed, so the web
# app never goes out ahead of an API that isn't there, including after an earlier
# commit's API deploy failed. With no such run (none recently), there's nothing to wait
# for. Needs GH_TOKEN with actions: read and contents: read, and GITHUB_REPOSITORY.
set -euo pipefail

# Up to 90 minutes: an API run can queue behind another deploy for up to 30 minutes,
# then take up to 30 more.
deadline=$((SECONDS + 90 * 60))

# Prints "state conclusion url" for the newest API run at or before $SHA, or nothing.
api_run() {
  local sha state conclusion url
  while read -r sha state conclusion url; do
    if [ "$sha" = "$SHA" ] ||
      [ "$(gh api "repos/$GITHUB_REPOSITORY/compare/$sha...$SHA" --jq .status)" = ahead ]; then
      echo "$state $conclusion $url"
      return
    fi
  done < <(gh run list --repo "$GITHUB_REPOSITORY" --workflow api.yml --branch main \
    --event push --limit 20 --json headSha,status,conclusion,url \
    --jq '.[] | "\(.headSha) \(.status) \(if .conclusion == "" then "-" else .conclusion end) \(.url)"')
}

while :; do
  run=$(api_run)
  if [ -z "$run" ]; then
    echo "No recent API run at or before this commit: nothing to wait for."
    exit 0
  fi
  read -r state conclusion url <<< "$run"
  if [ "$state" = completed ]; then
    if [ "$conclusion" = success ]; then
      echo "The API is deployed: $url"
      exit 0
    fi
    echo "::error::The newest API run at or before this commit ended '$conclusion', so the web app isn't deployed either: $url"
    exit 1
  fi
  if [ "$SECONDS" -ge "$deadline" ]; then
    echo "::error::The API run didn't finish within 90 minutes: $url"
    exit 1
  fi
  echo "Waiting for the API run ($state): $url"
  sleep 15
done
