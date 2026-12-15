#!/usr/bin/env bash
# Waits until the API this web app will meet has deployed: the newest API run on main
# for this commit ($SHA) or an earlier one (or the next one, if that was superseded).
# Fails if that run didn't succeed, so the web
# app never goes out ahead of an API that isn't there, including after an earlier
# commit's API deploy failed. With no such run (none recently), there's nothing to wait
# for. Needs GH_TOKEN with actions: read and contents: read, and GITHUB_REPOSITORY.
set -euo pipefail

# Up to 90 minutes: an API run can queue behind another deploy for up to 30 minutes,
# then take up to 30 more.
deadline=$((SECONDS + ${WAIT_MINUTES:-90} * 60))

# Prints "state conclusion url" for the API run this web app will meet: the newest one
# at or before $SHA, or, if that one ended without deploying (superseded by a newer push,
# or failed and since fixed), the closest newer one that deployed or is still going. A newer run
# deploys a later commit, which has this one's API changes too. Prints nothing if there's none among the recent runs.
# Returns 2 if GitHub couldn't be asked, so that's never taken for "no run".
api_run() {
  local runs sha state conclusion url status newer=""
  # Every API run on main, pushed or started by hand with Run workflow.
  runs=$(gh run list --repo "$GITHUB_REPOSITORY" --workflow api.yml --branch main \
    --limit 20 --json headSha,status,conclusion,url \
    --jq '.[] | "\(.headSha) \(.status) \(if .conclusion == "" then "-" else .conclusion end) \(.url)"') ||
    return 2
  while read -r sha state conclusion url; do
    [ -n "$sha" ] || continue
    if [ "$sha" != "$SHA" ]; then
      status=$(gh api "repos/$GITHUB_REPOSITORY/compare/$sha...$SHA" --jq .status) || return 2
      if [ "$status" != ahead ]; then
        # A later commit's run (newest first): the one to wait for if ours didn't deploy.
        # One that ended without deploying (failed or cancelled) is skipped too.
        if [ "$state" != completed ] || [ "$conclusion" = success ]; then
          newer="$state $conclusion $url"
        fi
        continue
      fi
    fi
    if [ "$state" = completed ] && [ "$conclusion" != success ] && [ -n "$newer" ]; then
      echo "$newer"
    else
      echo "$state $conclusion $url"
    fi
    return 0
  done <<< "$runs"
}

while :; do
  if ! run=$(api_run); then
    echo "::warning::Couldn't look up the API runs; trying again."
    run="unknown - -"
  fi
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
    echo "::error::The API run this web app would meet ended '$conclusion', so the web app isn't deployed either: $url"
    echo "To go on: get the API deployed (push a fix, or Run workflow on the API workflow), then re-run this job."
    exit 1
  fi
  if [ "$SECONDS" -ge "$deadline" ]; then
    echo "::error::The API run didn't finish within 90 minutes (or couldn't be looked up): $url"
    exit 1
  fi
  echo "Waiting for the API run ($state): $url"
  sleep "${POLL_SECONDS:-30}"
done
