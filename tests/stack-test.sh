#!/usr/bin/env bash
# Checks an installed stack: every app runs and answers, and the apps are connected.
# Usage: tests/stack-test.sh [app ...]   (no names = all apps). Changes nothing.
set -uo pipefail
cd "$(dirname "$0")/.."
failed=0
check() { if [ "$2" = yes ]; then echo "  ok   $1"; else echo " FAIL  $1${3:+ -> $3}"; failed=1; fi; }
port() { sed -n "s/^$1_PORT=//p" .env; }
host=$(sed -n "s/^BIND_IP=//p" .env); [ "${host:-0.0.0.0}" != 0.0.0.0 ] || host=localhost
answers() { # app, address, text the answer must contain
  local reply
  for _ in $(seq 60); do
    reply=$(curl -fsL -m 5 "$2" 2>/dev/null) && [[ "$reply" == *"$3"* ]] && { check "$1 answers" yes; return; }
    sleep 2
  done
  check "$1 answers" no "$2"
}

apps=("$@")
[ $# -gt 0 ] || mapfile -t apps < <(docker compose config --services | sort)
for app in "${apps[@]}"; do
  case "$app" in
    jellyfin)  answers "$app" "http://$host:$(port JELLYFIN)/health" Healthy ;;
    seerr)     answers "$app" "http://$host:$(port SEERR)/api/v1/status" version ;;
    sonarr)    answers "$app" "http://$host:$(port SONARR)/ping" OK ;;
    radarr)    answers "$app" "http://$host:$(port RADARR)/ping" OK ;;
    prowlarr)  answers "$app" "http://$host:$(port PROWLARR)/ping" OK ;;
    sabnzbd)   answers "$app" "http://$host:$(port SABNZBD)/" SABnzbd ;;
    dashboard) answers "$app" "http://$host:$(port DASHBOARD)/api/services" '"name"' ;;
    popcorn)   answers "$app" "http://$host:$(port POPCORN)/" '<title>' ;;
    popcorn-api) answers "$app" "http://$host:$(port POPCORN)/arr-control/health" ok ;;
  esac
  id=$(docker compose ps -q "$app")
  state=$([ -z "$id" ] || docker inspect -f '{{.State.Status}}, {{.RestartCount}} restarts' "$id")
  check "$app runs without restarts" "$([ "$state" = "running, 0 restarts" ] && echo yes)" "${state:-not started}"
done

# Exactly one of each link, so this also finds copies made by a second run
has() { [[ " ${apps[*]} " == *" $1 "* ]]; }
linked() { has "$1" || grep -q "^${1^^}_URL=." .env; }   # installed, or your own
library=() expected=""
for app in sonarr radarr; do ! has $app || library+=("$app"); done
if [ ${#library[@]} -gt 0 ] || has prowlarr; then
  for app in "${library[@]}"; do
    expected+="$app /media/$([ $app = sonarr ] && echo tv || echo movies)$(! linked sabnzbd || echo " SABnzbd")"$'\n'
  done
  if has prowlarr; then
    library+=(prowlarr)
    expected+="prowlarr$(! linked radarr || echo " Radarr")$(! linked sonarr || echo " Sonarr")"$'\n'
  fi
  links=$(docker compose run --rm --no-deps -T popcorn-jobs python -c '
import sys, web
for app in sys.argv[1:]:
    if app == "prowlarr":
        print(app, *sorted(a["name"] for a in web.app(app, "applications")))
    else:
        print(app, *(f["path"] for f in web.app(app, "rootfolder")), *(c["name"] for c in web.app(app, "downloadclient")))
' "${library[@]}" 2>/dev/null </dev/null)
  check "the apps are connected to each other" "$([ "$links" = "${expected%$'\n'}" ] && echo yes)" "$links"
fi

[ $failed = 0 ] && echo "All stack checks passed." || echo "Some stack checks failed."
exit $failed
