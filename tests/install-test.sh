#!/usr/bin/env bash
# Runs the installer with a stand-in for Docker and checks the questions and the results.
# Works in its own temporary folder. Installs, starts and downloads nothing.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
T=$(mktemp -d "${TMPDIR:-/tmp}/jawn-install-test.XXXXXX") || exit 1
trap 'rm -r "${T:?}"' EXIT
failed=0 case=0
check() { if eval "$2"; then echo "  ok   $1"; else echo " FAIL  $1"; failed=1; tail -15 "$OUT" | sed 's/^/         /'; fi; }

mkdir "$T/bin"
cat > "$T/bin/docker" <<'FAKE'
#!/bin/sh
echo "docker $*" >> "$CASE/calls"
case "$*" in
  "compose version --short") echo 2.40.0 ;;
  *com.docker.compose.service=*) echo "id-${*##*service=}" ;;
  ps*) cat "$CASE/running" 2>/dev/null ;;
esac
exit 0
FAKE
# Nothing answers, whatever runs on this machine, unless a case lists it in the file "here"
cat > "$T/bin/curl" <<'FAKE'
#!/bin/sh
echo "curl $*" >> "$CASE/calls"
here() { grep -qx "$1" "$CASE/here" 2>/dev/null; }
for last; do :; done
case "$last" in
  *nowhere*) exit 7 ;;
  *:8096/health) here jellyfin && echo Healthy ;;
  http://127.0.0.1:8989/ping) here sonarr && echo OK ;;
  "http://127.0.0.1:8080/api?mode=version") here sabnzbd && echo '{"version": "5"}' ;;
  *:8989/api/v3/system/status) here sonarr || exit 7
    if grep -q "goodkey"; then printf '{"appName": "Sonarr"}\n200'; else printf '{"error": "Unauthorized"}\n401'; fi ;;
  *:8080/api) here sabnzbd || exit 7
    if grep -q "goodkey"; then printf '{"queue": {}}\n200'; else printf '{"status": false, "error": "API Key Incorrect"}\n403'; fi ;;
  *) exit 7 ;;
esac
FAKE
printf '#!/bin/sh\necho "sudo $*" >> "$CASE/calls"; exit 1\n' > "$T/bin/sudo"
# This machine's address, the same wherever the tests run
printf '#!/bin/sh\n[ -e "$CASE/here" ] && echo "1.1.1.1 via 192.168.1.1 dev eth0 src 192.168.1.20 uid 1000"\n' > "$T/bin/ip"
chmod +x "$T"/bin/*
export PATH="$T/bin:$PATH" VIDEO_HARDWARE=off
# Never go on with the real ones
for tool in docker sudo curl ip; do [ "$(command -v $tool)" = "$T/bin/$tool" ] || { echo "The stand-in for $tool is not in use."; exit 1; }; done
unset APPS SONARR_URL SONARR_KEY RADARR_URL RADARR_KEY SABNZBD_URL SABNZBD_KEY MEDIA_DIR APPDATA_DIR HOST POPCORN_NAME POPCORN_URL OMDB_API_KEY JELLYFIN_URL DOCKER_HOST
# Ports that are free here
port=21000
for name in JELLYFIN SEERR SONARR RADARR PROWLARR SABNZBD DASHBOARD POPCORN; do
  while (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null; do port=$((port + 1)); done
  export "${name}_PORT=$port"; port=$((port + 1))
done
fresh() { # every case gets a new folder, with its own home
  case=$((case + 1)); export CASE=$T/$case; export HOME=$CASE/home; OUT=$CASE/out ENV=$CASE/stack/.env
  cards=$HOME/data/homepage/services.yaml
  mkdir -p "$CASE/stack" "$HOME"; touch "$CASE/calls" "$OUT"
  cp -r install.sh compose.yml VERSION config app .env.example "$CASE/stack/"
}
install() { "$CASE/stack/install.sh" "$@" > "$OUT" 2>&1; }   # answers on standard input
answers() { printf '%s\n' "$@"; }
env_has() { grep -qxF "$1" "$ENV"; }
untouched() { [ ! -e "$ENV" ] && [ -z "$(ls -A "$HOME")" ] && ! grep -qE 'compose (pull|up|run)|sudo' "$CASE/calls"; }
every=jellyfin,seerr,sonarr,radarr,prowlarr,sabnzbd,dashboard

fresh; install --yes </dev/null
check "--yes installs every app" 'env_has COMPOSE_PROFILES=$every,popcorn'
check "the dashboard has every card" 'diff "$HOME/jawn-stack-data/homepage/services.yaml" config/homepage/services.yaml >/dev/null'
fresh; APPS="radarr popcorn" install --yes </dev/null
check "APPS chooses apps, and Popcorn brings Seerr" 'env_has COMPOSE_PROFILES=seerr,radarr,popcorn'
fresh; APPS=plex install --yes </dev/null
check "an unknown app is refused" 'untouched && grep -q "no app called plex" "$OUT"'
fresh; install --dry-run --yes </dev/null
check "a practice run changes nothing" untouched

# Media server, downloader, other apps, media, settings, time zone, address, [your own apps: address, key], name, web address, OMDb key, holidays, uploads, go
fresh; answers "" "" "" "$HOME/media" "$HOME/data" Etc/UTC localhost "Test Night" "" abc123 n n "" | install
check "Enter keeps every app" 'env_has COMPOSE_PROFILES=$every,popcorn'
check "the answers are saved" 'env_has "POPCORN_NAME=\"Test Night\"" && env_has SEASONAL_THEMES=false && env_has SHARE_UPLOADS=false && env_has OMDB_API_KEY=abc123'
check "the summary shows the choices, not the key" 'grep -q "Your choices" "$OUT" && grep -q "Test Night" "$OUT" && ! grep -q abc123 "$OUT"'
check "only the owner can read .env and the settings" '[ "$(stat -c %a "$ENV" "$HOME/data" | xargs)" = "600 700" ]'

# Own Plex and downloader, no TV, no Popcorn. 9 is a wrong number.
fresh; answers 2 9 2 "1 3 4 6" "$HOME/media" "$HOME/data" "" "" "" "" "" "" | install
check "own media server and downloader, fewer apps" 'env_has COMPOSE_PROFILES=seerr,radarr,prowlarr,dashboard'
check "the dashboard shows only those" '[ "$(grep -oE "^    - [A-Za-z]+" "$cards" | tr -d " -" | xargs)" = "Seerr Radarr Prowlarr" ]'
check "the last steps fit the choices" 'grep -q "your own media server" "$OUT" && grep -q "your own download app" "$OUT" && ! grep -q "Open Jellyfin" "$OUT"'
fresh; answers 3 1 none "$HOME/media" "$HOME/data" "" "" "" "" "" | install
check "only a downloader, no media server" 'env_has COMPOSE_PROFILES=sabnzbd'
fresh; answers "" "" 5 "$HOME/media" "$HOME/data" "" "" "" "" "" "" "" "" "" "" | install
check "Popcorn brings Seerr" 'env_has COMPOSE_PROFILES=jellyfin,seerr,sabnzbd,popcorn && grep -q "Popcorn needs Seerr" "$OUT"'
# Every way to type the numbers, also wrong ones first
typed() { # what is typed, expected apps
  want=$2
  fresh; answers "" "" "$1" "${@:3}" "$HOME/media" "$HOME/data" "" "" "" "" "" "" "" "" "" "" | install
  check "typing \"$1\"${3:+, then \"$3\",} gives $2" 'env_has "COMPOSE_PROFILES=$want" && [ "$(grep -c "Which other apps" "$OUT")" = 1 ]'
}
typed 123456 $every,popcorn
typed all $every,popcorn
typed 12 jellyfin,sonarr,radarr,sabnzbd
typed "1, 2,6" jellyfin,sonarr,radarr,sabnzbd,dashboard
typed 1-3 jellyfin,sonarr,radarr,prowlarr,sabnzbd
typed "1 - 2 4" jellyfin,seerr,sonarr,radarr,sabnzbd
typed "1 1 2" jellyfin,sonarr,radarr,sabnzbd
typed none jellyfin,sabnzbd
for wrong in 127 3-1 1-9 "1-" banana "1;2"; do typed "$wrong" jellyfin,radarr,sabnzbd 1; done

# Wrong addresses first, then a good one
for good in 192.168.1.20 raspberrypi nas.local; do
  fresh; answers 3 1 none "$HOME/media" "$HOME/data" "" yes N 300.1.1.1 1.2.3 42 -pi http://pi $good "" "" "" | install
  check "only a real address is accepted, like $good" 'env_has "HOST=$good" && [ "$(grep -o "use an address like" "$OUT" | wc -l)" = 7 ]'
done
fresh; HOST=yes install --yes </dev/null
check "--yes refuses a wrong address too" 'untouched && grep -q "HOST: use an address" "$OUT"'

fresh; answers 3 1 none "$HOME/media" "$HOME/data" /mnt/media yes America Europe/Paris "" "" "" "" | install
check "only a real time zone is accepted" 'env_has TZ=Europe/Paris && [ "$(grep -o "use a name like America/New_York" "$OUT" | wc -l)" = 3 ]'

# Settings never end up among the media, or the other way around
fresh; ln -s media "$HOME/link"
answers 3 1 none "$HOME/media" "$HOME/media" "$HOME/media/" "$HOME/media/settings" "$HOME/link/x" "$HOME/x/../media" "$HOME" "$HOME/media2" "" "" "" "" "" | install
check "settings stay out of the media folder" 'env_has "APPDATA_DIR=$HOME/media2" && [ "$(grep -o "separate from your media folder" "$OUT" | wc -l)" = 5 ]'
fresh; MEDIA_DIR="$HOME/media" APPDATA_DIR="$HOME/media/settings" install --yes </dev/null
check "--yes refuses settings inside the media folder" 'untouched && grep -q "APPDATA_DIR: use a folder that is separate" "$OUT"'
fresh; answers 3 1 none "$HOME/media" 1 "" "" "" "" | install --dry-run
check "the settings folder can be picked by number" 'first=$(sed -n "/keep their settings/,\$ s/^  1) \(.*jawn-stack-data\)  (.*/\1/p" "$OUT") && [ -n "$first" ] && grep -qxF "  APPDATA_DIR=$first" "$OUT"'
fresh; answers 3 1 none "$HOME" "" "" "" "" "" | install --dry-run
check "a suggested settings folder is never inside the media folder" 'grep -q "^  APPDATA_DIR=" "$OUT" && ! grep -q "^  APPDATA_DIR=$HOME" "$OUT"'

# A Jellyfin that already runs here
fresh; echo jellyfin > "$CASE/here"; answers "" 1 all "$HOME/media" "$HOME/data" "" 192.168.1.20 "" "" "" "" "" "" "" | install
check "a Jellyfin found here is suggested for links" 'env_has JELLYFIN_URL=http://192.168.1.20:8096 && env_has COMPOSE_PROFILES=seerr,sonarr,radarr,prowlarr,sabnzbd,dashboard,popcorn'
fresh; echo jellyfin > "$CASE/here"; answers "" 1 all "$HOME/media" "$HOME/data" "" 192.168.1.20 none "" "" "" "" "" c "" "" "" "" "" "" 192.168.1.21 "" "" "" "" "" "" "" | install
check "none stays none when answers are changed" 'env_has JELLYFIN_URL= && env_has HOST=192.168.1.21'
fresh; echo jellyfin > "$CASE/here"; answers "" 1 all "$HOME/media" "$HOME/data" "" 192.168.1.20 "" "" "" "" "" "" c "" "" "" "" "" "" 192.168.1.21 "" "" "" "" "" "" "" | install
check "the suggestion follows a changed address" 'env_has JELLYFIN_URL=http://192.168.1.21:8096'

# Apps you already have: address, then key
mine() { # installs with these answers after this machine's address
  fresh; echo jellyfin sonarr sabnzbd | tr ' ' '\n' > "$CASE/here"
  answers 2 2 "1 3 6" "$HOME/media" "$HOME/data" "" 192.168.1.20 "$@" | install ${MODE:-}
}
mine "" "" goodkey1 192.168.1.20:8989/ goodkey2 ""
check "your own apps are connected" 'env_has SABNZBD_URL=http://192.168.1.20:8080 && env_has SABNZBD_KEY=goodkey1 && env_has SONARR_URL=http://192.168.1.20:8989 && env_has SONARR_KEY=goodkey2'
check "their keys are never shown or passed in the open" '! grep -q goodkey "$OUT" "$CASE/calls" && grep -q "Its API key is at http://192.168.1.20:8989/settings/general" "$OUT" && grep -q "Its API key is at http://192.168.1.20:8080/config/general" "$OUT"'
check "the summary names them, and nothing is left to connect by hand" 'grep -qE "^  Your own apps    Jellyfin http://192.168.1.20:8096, SABnzbd .*, Sonarr http" "$OUT" && ! grep -q "by hand" "$OUT"'
check "the dashboard shows them at their own address" '[ "$(grep -oE "^    - [A-Za-z]+" "$cards" | tr -d " -" | xargs)" = "Jellyfin Sonarr Radarr Prowlarr SABnzbd" ] && grep -q "href: http://192.168.1.20:8989$" "$cards" && grep -q " url: http://192.168.1.20:8989$" "$cards" && grep -q "siteMonitor: http://192.168.1.20:8096/health$" "$cards" && grep -q " url: http://radarr:7878" "$cards"'
answers y "" "" "" "" "" "" "" "" "" "" "" "" "" | install
check "Enter keeps them, and their keys" 'env_has SABNZBD_KEY=goodkey1 && env_has SONARR_KEY=goodkey2 && ! grep -q goodkey "$OUT"'
answers y "" "" "" "" "" "" "" "" none none "" | install
check "none takes one out again, with its key and card" 'env_has SABNZBD_URL= && env_has SABNZBD_KEY= && env_has SONARR_URL= && ! grep -qE "goodkey" "$ENV" && ! grep -qE "SABnzbd|Sonarr" "$cards"'
mine "" none nowhere:8989 goodkey1 http://localhost:8989 wrong "" goodkey2 ""
check "a wrong address or key is asked again" 'env_has SONARR_URL=http://192.168.1.20:8989 && env_has SONARR_KEY=goodkey2 && grep -q "No Sonarr answers at http://nowhere:8989" "$OUT" && grep -q "accept that key" "$OUT"'
check "without your own download app, it says what to do by hand" 'grep -q "Radarr can.t download without" "$OUT" && grep -qE "Radarr: http://192.168.1.20:[0-9]+/settings/downloadclients" "$OUT"'
MODE=--dry-run mine "" "" "" "" "" ""
check "Enter skips an app that was found" 'grep -qx "  SONARR_URL=" "$OUT" && grep -q "Sonarr is not connected" "$OUT"'
MODE=--dry-run mine "" none "" goodkey3 ""
check "a practice run hides the keys" 'grep -qx "  SONARR_KEY=(hidden)" "$OUT" && ! grep -q goodkey "$OUT" && untouched'
mine http://films.example.com "" none none ""
check "a Jellyfin that doesn't answer can still be used for links" 'env_has JELLYFIN_URL=http://films.example.com && grep -q "No Jellyfin answers there now" "$OUT"'
fresh; echo sonarr > "$CASE/here"; APPS="prowlarr" SONARR_URL=http://192.168.1.20:8989 SONARR_KEY=goodkey1 install --yes </dev/null
check "--yes connects them too" 'env_has SONARR_KEY=goodkey1'
fresh; echo sonarr > "$CASE/here"; APPS="prowlarr" SONARR_URL=http://192.168.1.20:8989 SONARR_KEY=wrong install --yes </dev/null
check "--yes stops at a wrong key" 'untouched && grep -q "Check SONARR_URL and SONARR_KEY" "$OUT"'

# The last steps
fresh; APPS="radarr prowlarr sabnzbd" HOST=192.168.1.20 install --yes </dev/null
check "the last steps link to the provider and indexer pages" 'grep -q "Usenet provider.*http://192.168.1.20:$SABNZBD_PORT/config/server$" "$OUT" && grep -q "indexers.*http://192.168.1.20:$PROWLARR_PORT/$" "$OUT"'
fresh; APPS="radarr dashboard" install --yes </dev/null
check "and leave them out without those apps" '! grep -q "add your accounts" "$OUT"'

# No SABnzbd: say what has to be done by hand, and show what isn't used
fresh; answers 2 2 all "$HOME/media" "$HOME/data" "" "" "" "" "" "" "" "" "" | install --dry-run
check "apps are listed in the order of the menu" '[ "$(grep -c "Radarr, Sonarr, Prowlarr, Seerr, Popcorn, Dashboard$" "$OUT")" = 2 ]'
check "a missing download app is mentioned twice" 'grep -q "Radarr and Sonarr can.t download without" "$OUT" && grep -q "Download app .*by hand in Radarr and Sonarr" "$OUT"'
check "ports of apps that are left out are marked" '[ "$(grep "not used" "$OUT" | cut -d = -f 1 | xargs)" = "JELLYFIN_PORT SABNZBD_PORT" ]'
check "the summary lines up" '! sed -n "/^Your choices/,/^Settings that/p" "$OUT" | grep "^  " | grep -vqE "^  .{15}  [^ ]"'
fresh; answers 2 2 "3 4" "$HOME/media" "$HOME/data" "" "" "" "" "" "" | install --dry-run
check "without Radarr and Sonarr it isn't" '! grep -qi "download app  \|without a download" "$OUT"'

fresh; answers "" "" "" "$HOME/media" "$HOME/data" "" "" First "" "" "" "" c "" "" "1-4 6" "" "" "" "" "" | install
check "answers can be changed before installing" 'env_has COMPOSE_PROFILES=$every && env_has "MEDIA_DIR=$HOME/media"'
fresh; answers "" "" "" "$HOME/media" "$HOME/data" "" "" "" "" "" "" "" q | install
check "q changes nothing" untouched
fresh; answers "" "" "" | install
check "missing answers change nothing" untouched

# A busy port only matters for a chosen app
python3 -c 'import socket, time
s = socket.socket(); s.bind(("127.0.0.1", 0)); s.listen(50); print(s.getsockname()[1], flush=True); time.sleep(60)' > "$T/port" & listener=$!
while [ ! -s "$T/port" ]; do sleep 0.1; done
taken=$(cat "$T/port")
fresh; SONARR_PORT=$taken install --yes </dev/null
check "a taken port stops --yes" 'untouched && grep -q "$taken (SONARR_PORT)" "$OUT"'
fresh; SONARR_PORT=$taken APPS="radarr sabnzbd" install --yes </dev/null
check "a taken port of an app that is left out does not" 'env_has COMPOSE_PROFILES=radarr,sabnzbd'
fresh; answers "" "" "1-4 6" "$HOME/media" "$HOME/data" "" "" "" "" | SONARR_PORT=$taken install
check "a taken port gets a free suggestion" '! env_has "SONARR_PORT=$taken" && grep -qE "^SONARR_PORT=[0-9]+$" "$ENV"'
kill $listener

# An install from 1.0.x, where the other apps were always on
old() { fresh; APPDATA_DIR="$HOME/data" install --yes </dev/null; sed -i "s/^COMPOSE_PROFILES=.*/COMPOSE_PROFILES=$1/" "$ENV"; }
old ""; install --yes </dev/null
check "an older install without Popcorn stays without" 'env_has COMPOSE_PROFILES=$every'
old popcorn; install --yes </dev/null
check "an older install keeps every app" 'env_has COMPOSE_PROFILES=$every,popcorn && ! grep -q "^docker stop" "$CASE/calls"'
state() { sha256sum "$ENV" "$HOME"/data/homepage/*; }
sed -i 's/^OMDB_API_KEY=.*/OMDB_API_KEY=abc123/' "$ENV"; answers y "" "" "" "" "" "" "" "" "" "" "" "" "" | install
check "changing answers never shows the saved key, and keeps it" 'env_has OMDB_API_KEY=abc123 && ! grep -q abc123 "$OUT"'
sed -i 's/^OMDB_API_KEY=.*/OMDB_API_KEY=/' "$ENV"; install --yes </dev/null
state > "$CASE/before"; install --yes </dev/null
check "installing again changes nothing" 'state | cmp -s - "$CASE/before"'
printf '%s\n' ${every//,/ } popcorn popcorn-api popcorn-jobs > "$CASE/running"
answers y "" "" "1-4 6" "" "" "" "" "" | install
check "apps switched off later are stopped, the rest stay" '[ "$(grep "^docker stop" "$CASE/calls" | xargs)" = "docker stop id-popcorn docker stop id-popcorn-api docker stop id-popcorn-jobs" ]'
check "its card leaves the dashboard" '! grep -q "Popcorn:" "$cards" && grep -q "Seerr:" "$cards"'
sed -i "s#^MEDIA_DIR=.*#MEDIA_DIR=$HOME#" "$ENV"; install --yes </dev/null
check "an older install with mixed folders keeps working, with a note" 'env_has "MEDIA_DIR=$HOME" && grep -q "folders overlap" "$OUT" && grep -q "^Ready" "$OUT"'
sed -i "s#^MEDIA_DIR=.*#MEDIA_DIR=$HOME/media#" "$ENV"
echo "# mine" >> "$cards"; answers y "" "" "1 3 4 6" "" "" "" "" "" "" | install
check "a dashboard you edited is never replaced" 'grep -q "# mine" "$cards" && grep -q "Sonarr:" "$cards" && grep -q "changed the dashboard yourself" "$OUT"'

echo
[ $failed = 0 ] && echo "All installer checks passed." || echo "Some installer checks failed."
exit $failed
