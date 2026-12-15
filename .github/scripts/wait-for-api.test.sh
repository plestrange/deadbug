#!/usr/bin/env bash
# Tests wait-for-api.sh against a fake gh. Run from anywhere; exits non-zero on a failure.
set -uo pipefail
script="$(cd "$(dirname "$0")" && pwd)/wait-for-api.sh"
stubs=$(mktemp -d)
trap 'rm -rf "$stubs"' EXIT
failed=0

# fake_gh NAME RUNS COMPARE: a gh that lists RUNS (newest first, one per line) and answers
# a compare with COMPARE's line for "base...head" (as "base...head status"), else
# "diverged". RUNS of "FAIL" makes every call fail, as GitHub does on a 5xx.
fake_gh() {
  mkdir -p "$stubs/$1"
  cat > "$stubs/$1/gh" <<STUB
#!/usr/bin/env bash
if [ "$2" = FAIL ]; then echo "HTTP 502: Bad Gateway" >&2; exit 1; fi
if [ "\$1" = run ]; then printf '%s\n' $2; exit 0; fi
for pair in $3; do
  if [[ "\$2" == *"\${pair%%=*}" ]]; then echo "\${pair#*=}"; exit 0; fi
done
echo diverged
STUB
  chmod +x "$stubs/$1/gh"
}

# expect NAME SHA CODE TEXT: the script, with fake gh NAME and this commit SHA, exits
# CODE and prints TEXT.
expect() {
  local out code
  out=$(PATH="$stubs/$1:$PATH" GITHUB_REPOSITORY=r SHA=$2 WAIT_MINUTES=0 POLL_SECONDS=0 \
    "$script" 2>&1)
  code=$?
  if [ "$code" != "$3" ] || [[ "$out" != *"$4"* ]]; then
    echo "FAIL $1: wanted exit $3 and '$4', got exit $code:"
    echo "$out"
    failed=1
  else
    echo "ok   $1"
  fi
}

A="aaa completed success https://x/A"
fake_gh ours "'bbb completed success https://x/B' '$A'" ""
expect ours bbb 0 "deployed: https://x/B"

fake_gh earlier "'$A'" "aaa...bbb=ahead"
expect earlier bbb 0 "deployed: https://x/A"

fake_gh later-only "'ccc completed success https://x/C'" "ccc...bbb=behind"
expect later-only bbb 0 "nothing to wait for"

fake_gh failed "'bbb completed failure https://x/B' '$A'" ""
expect failed bbb 1 "re-run this job"

fake_gh earlier-failed "'aaa completed failure https://x/A'" "aaa...bbb=ahead"
expect earlier-failed bbb 1 "ended 'failure'"

fake_gh running "'bbb in_progress - https://x/B'" ""
expect running bbb 1 "didn't finish within 90 minutes"

fake_gh superseded \
  "'ccc completed success https://x/C' 'bbb completed cancelled https://x/B' '$A'" \
  "ccc...bbb=behind"
expect superseded bbb 0 "deployed: https://x/C"

# Failed, then fixed by a later push: a re-run of the web job goes on.
fake_gh fixed-later \
  "'ccc completed success https://x/C' 'bbb completed failure https://x/B' '$A'" \
  "ccc...bbb=behind"
expect fixed-later bbb 0 "deployed: https://x/C"

# Failed twice in a row, then deployed: the deployed one counts.
fake_gh failed-twice \
  "'ddd completed success https://x/D' 'ccc completed failure https://x/C' 'bbb completed failure https://x/B'" \
  "ddd...bbb=behind ccc...bbb=behind"
expect failed-twice bbb 0 "deployed: https://x/D"

fake_gh cancelled "'bbb completed cancelled https://x/B' '$A'" ""
expect cancelled bbb 1 "ended 'cancelled'"

# Deployed again by hand (Run workflow) after the push's deploy failed: newest first.
fake_gh redeployed \
  "'bbb completed success https://x/B2' 'bbb completed failure https://x/B' '$A'" ""
expect redeployed bbb 0 "deployed: https://x/B2"

fake_gh github-down FAIL ""
expect github-down bbb 1 "Couldn't look up the API runs"

exit "$failed"
