#!/usr/bin/env bash
# Looks for keys and passwords in the files Git knows. Shows where, never the value.
cd "$(dirname "$0")/.." || exit 1
name='[A-Za-z0-9_.-]*(api_?key|token|secret|passw(or)?d|_key)[A-Za-z0-9_.-]*'
found=$(git grep --cached -nIiE \
  -e "$name[\"']?[[:space:]]*[:=][[:space:]]*[\"']?[A-Za-z0-9+/_-]*[0-9][A-Za-z0-9+/_=-]{15,}" \
  -e '(^|[^0-9a-f])[0-9a-f]{32}([^0-9a-f]|$)' \
  -e '-----BEGIN [A-Z ]*PRIVATE KEY' \
  -e '(gh[pousr]_|github_pat_)[A-Za-z0-9_]{20,}' -- . ':!tests/secret-test.sh' | cut -d: -f1,2)
private=$(git ls-files .env compose.hardware.yml)
[ -z "$found$private" ] && { echo "No secrets found."; exit 0; }
printf 'Possible secrets:\n%s\n' "$found$private"
exit 1
