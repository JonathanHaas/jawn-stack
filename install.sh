#!/usr/bin/env bash
# Installs jawn-stack on a Raspberry Pi (64-bit) or a regular Linux PC.
# Safe to run again: it keeps your settings and only adds what is missing.
set -euo pipefail
cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"

DRY_RUN=false YES=false
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=true ;;
    --yes) YES=true ;;
    -h|--help)
      cat <<'HELP'
Usage: ./install.sh [--dry-run] [--yes]
  --dry-run  show what would happen, change nothing
  --yes      don't ask, use the defaults (or values you set first, like
             MEDIA_DIR=/mnt/media APPS="jellyfin sonarr sabnzbd" ./install.sh --yes)
HELP
      exit 0 ;;
    *) echo "Unknown option: $arg (try --help)" >&2; exit 2 ;;
  esac
done

say()  { printf '%s\n' "$*"; }
warn() { printf 'Note: %s\n' "$*"; }
die()  { printf 'Stopped: %s\n' "$*" >&2; exit 1; }
# Runs a command, or only shows it in a dry run
run()  { if $DRY_RUN; then printf '  would run: %s\n' "$*"; else "$@"; fi; }
confirm() { # question, default answer (y or n) for Enter and --yes
  local reply=$2 choices="y/N"
  [ "$2" = n ] || choices="Y/n"
  $YES || { read -rp "$1 [$choices] " reply || reply=n; }
  [[ "${reply:-$2}" =~ ^[Yy] ]]
}
# The value of a setting in a file, without quotes. Never runs the file as code.
setting() { sed -n "s/^$1=//p" "$2" | tail -1 | sed 's/^"\(.*\)"$/\1/'; }

[ "$(id -u)" != 0 ] || die "run this as your normal user, without sudo. It asks for admin rights when it needs them."
say "jawn-stack $(cat VERSION)"
$DRY_RUN && say "Practice run: nothing will be changed."
say ""

# ---- Can this machine run it? ----
[ "$(uname -s)" = Linux ] || die "this installer needs Linux. Elsewhere, use Docker Compose yourself (README.md, \"Without the installer\")."
case "$(uname -m)" in
  aarch64|x86_64) ;;
  *) die "this needs a 64-bit system (found $(uname -m)). On a Raspberry Pi, install the 64-bit Raspberry Pi OS." ;;
esac
memory_mb=$(awk '/^MemTotal/ { print int($2 / 1024) }' /proc/meminfo)
[ "$memory_mb" -ge 3500 ] || warn "this machine has ${memory_mb} MB of memory. 4 GB or more is recommended."

if ! command -v docker >/dev/null; then
  say "Docker is not installed. It runs all the apps."
  if $DRY_RUN; then
    say "  would offer to install Docker with its official script from https://get.docker.com"
  elif confirm "Install it now with Docker's official script (https://get.docker.com)?" n; then
    script=$(mktemp)
    curl -fsSL https://get.docker.com -o "$script"
    sudo sh "$script"
    rm -f "$script"
  else
    die "install Docker first: https://docs.docker.com/engine/install/"
  fi
fi
DOCKER=(docker)
if command -v docker >/dev/null; then
  if ! docker info >/dev/null 2>&1; then
    DOCKER=(sudo docker)
    $DRY_RUN || "${DOCKER[@]}" info >/dev/null || die "Docker is installed but not running."
  fi
  # 2.24 added optional env files, which compose.yml uses
  compose_version=$("${DOCKER[@]}" compose version --short 2>/dev/null || true)
  if [ -n "$compose_version" ]; then
    [ "$(printf '2.24.0\n%s\n' "${compose_version#v}" | sort -V | head -1)" = 2.24.0 ] || die "Docker Compose $compose_version is too old. 2.24 or newer is needed."
  elif ! $DRY_RUN; then
    die "the Docker Compose plugin is missing: https://docs.docker.com/compose/install/linux/"
  fi
fi

# ---- Settings ----
ALL=(jellyfin seerr sonarr radarr prowlarr sabnzbd dashboard popcorn)
fresh=true asking=true
work=$(mktemp); trap 'rm -f "$work"' EXIT
if [ -f .env ]; then
  fresh=false asking=false
  say "Found your settings in .env. Keeping them."
  cp .env "$work" 2>/dev/null || die "can't read .env. Make it yours: sudo chown $(id -un) .env"
  sed -i '$a\' "$work"   # make sure the last line ends, so new settings start on their own line
  # A newer release may have new settings: add those with their defaults
  while IFS= read -r line; do
    name=${line%%=*}
    grep -q "^$name=" "$work" || { printf '%s\n' "$line" >> "$work"; say "  new setting added: $name"; }
  done < <(grep -E '^[A-Z_]+=' .env.example)
else
  cp .env.example "$work"
fi

put() { # name, value: write one setting
  local line="$1=$2"
  [[ "$2" == *" "* ]] && line="$1=\"$2\""
  line=$(awk -v name="$1" -v line="$line" 'index($0, name "=") == 1 { print line; next } { print }' "$work")
  printf '%s\n' "$line" > "$work"   # written in place, so the file stays private
}
readable() { [[ "$1" =~ ^[0-9]+$ ]] && numfmt --to=iec --from-unit=1024 "$1"; }   # KB as 746G
free_kb() { # free space where a folder is, or will be
  local folder=$1; while [ ! -d "$folder" ]; do folder=$(dirname "$folder"); done
  df -Pk "$folder" | awk 'NR == 2 { print $4 }'
}
# Every answer is also kept in a variable, so it is the suggestion when you change your answers
ask() { # name, question, default, pattern or is_... function, hint
  local reply shown value=${!1:-$3}
  while true; do
    if ! $YES; then
      shown=${value:-none}; [[ "$1" != *KEY || -z "$value" ]] || shown="keep the saved one"
      if [[ "$1" == *KEY ]]; then   # a key is never shown, not even while you type
        read -rsp "$2 [$shown, typing stays hidden]: " reply || die "no answer. Use --yes to accept the defaults."
        say ""
      else
        read -rp "$2 [$shown]: " reply || die "no answer. Use --yes to accept the defaults."
      fi
      value=${reply:-$value}
      [ "$value" != none ] || value=""
    fi
    if [[ "$4" == is_* ]]; then "$4" "$value" && break; else [[ "$value" =~ $4 ]] && break; fi
    $YES && die "$1: $5"
    say "  $5"; value=$3
  done
  printf -v "$1" '%s' "$value"; put "$1" "$value"
}
is_host() { # an IPv4 address or a name, but not a yes or no typed by habit
  local part
  if [[ "$1" =~ ^[0-9.]+$ ]]; then
    [[ "$1" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1
    for part in ${1//./ }; do [ "$part" -le 255 ] || return 1; done
  else
    [[ "$1" =~ ^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)*$ ]] && ! [[ "${1,,}" =~ ^(y|yes|n|no|ok|true|false)$ ]]
  fi
}
is_zone() { # a time zone this machine knows, if it has the list
  [[ "$1" =~ ^[A-Za-z][A-Za-z0-9_+/-]*$ ]] && { [ ! -d /usr/share/zoneinfo ] || [ -f "/usr/share/zoneinfo/$1" ]; }
}
pick() { # question, default number, options... The answer goes in PICKED.
  local question=$1 default=$2 i=0; shift 2
  say ""; say "$question"
  for option in "$@"; do i=$((i + 1)); say "  $i) $option"; done
  while true; do
    read -rp "Number [$default]: " PICKED || die "no answer. Use --yes to accept the defaults."
    PICKED=${PICKED:-$default}
    [[ "$PICKED" =~ ^[1-9]$ ]] && [ "$PICKED" -le $# ] && return
    say "  type a number from 1 to $#"
  done
}

apps=" "   # the chosen apps, with a space around each
has() { [[ "$apps" == *" $1 "* ]]; }
add() { has "$1" || apps+="$1 "; }
drop() { apps=${apps/ $1 / }; }
title() { case "$1" in sabnzbd) echo SABnzbd ;; *) echo "${1^}" ;; esac; }
MENU=(jellyfin sabnzbd radarr sonarr prowlarr seerr popcorn dashboard)   # in the order of the questions
titles() { local app out=""; for app in "${MENU[@]}"; do ! has "$app" || out+=", $(title "$app")"; done; echo "${out#, }"; }
use_apps() { # names with spaces or commas
  local app; apps=" "
  for app in ${1//,/ }; do
    [[ " ${ALL[*]} " == *" $app "* ]] || die "there is no app called $app. Choose from: ${ALL[*]}"
    add "$app"
  done
  has seerr || ! has popcorn || { add seerr; say "Popcorn needs Seerr, so that is included."; }
  [ "$apps" != " " ] || die "choose at least one app."
}
value() { setting "$1" "$work"; }
own() { ! has "$1" && [ -n "$(value "${1^^}_URL")" ]; }   # an app you already had, and connected
by_hand() { # the apps that need a download app you connect yourself
  has sabnzbd || own sabnzbd || case "$(has radarr && echo r)$(has sonarr && echo s)" in rs) echo "Radarr and Sonarr" ;; r) echo Radarr ;; s) echo Sonarr ;; esac
}
save_apps() { local app list=""; for app in "${ALL[@]}"; do ! has "$app" || list+=",$app"; done; put COMPOSE_PROFILES "${list#,}"; }
# Does one answer here already, outside jawn-stack?
found() { command -v curl >/dev/null && curl -fsL -m 2 "http://127.0.0.1:$1" 2>/dev/null | grep -qi "$2"; }

# Turns "1 2 4", "1,2,4", "124", "1-3", "all" or "none" into separate numbers. Fails on anything else.
read_numbers() { # answer, highest number
  local text=${1,,} out="" first last n
  case "$text" in all|y|yes) text="1-$2" ;; none|0) return 0 ;; esac
  [[ "$text" =~ ^[1-9\ ,-]+$ ]] || return 1
  text=$(sed -E 's/ *- */-/g' <<< "$text")
  while [[ "$text" =~ ([1-9])-([1-9]) ]]; do
    first=${BASH_REMATCH[1]} last=${BASH_REMATCH[2]}
    [ "$first" -le "$last" ] || return 1
    text=${text/"$first-$last"/ $(seq -s ' ' "$first" "$last") }
  done
  [[ "$text" != *-* ]] || return 1
  for n in $(sed 's/[1-9]/& /g; s/,/ /g' <<< "$text"); do
    [ "$n" -le "$2" ] || return 1
    out+=" $n"
  done
  [ -n "$out" ] && echo "$out"
}

no_media_server=false jellyfin_here=false suggested_url=""
choose_apps() {
  local default=1 hint="" app reply number numbers list=(radarr sonarr prowlarr seerr popcorn dashboard)
  declare -A about=([radarr]="finds movies and keeps them tidy" [sonarr]="the same for TV shows"
    [prowlarr]="connects your indexers to both" [seerr]="a page to request titles, with accounts"
    [popcorn]="a simple request page, without accounts" [dashboard]="one page with links and status")

  if ! has jellyfin; then default=2
  elif $fresh && found 8096/health healthy; then jellyfin_here=true default=2 hint=" (Jellyfin is already running here)"
  elif $fresh && found 32400/identity MediaContainer; then default=2 hint=" (Plex is already running here)"; fi
  $no_media_server && default=3
  pick "Do you already have a media server, to play your movies and shows?$hint" $default \
    "No, install Jellyfin" "Yes, I have Jellyfin, Plex or Emby" "No, and I don't want one"
  no_media_server=false
  case $PICKED in
    1) add jellyfin ;;
    2) drop jellyfin ;;
    3) drop jellyfin; no_media_server=true; drop seerr; drop popcorn; list=(radarr sonarr prowlarr dashboard)
       say "  Then Seerr and Popcorn are left out. They need a media server." ;;
  esac

  default=1 hint=""
  if ! has sabnzbd; then default=2
  elif $fresh && found "8080/api?mode=version" version; then default=2 hint=" (SABnzbd is already running here)"; fi
  pick "Do you already have an app that downloads, like SABnzbd, NZBGet or a torrent app?$hint" $default \
    "No, install SABnzbd (for Usenet)" "Yes, or I don't want one"
  if [ "$PICKED" = 1 ]; then add sabnzbd; else drop sabnzbd; fi

  say ""; say "Which other apps do you want? Leave out any you already have."
  number=0 numbers=""
  for app in "${list[@]}"; do
    number=$((number + 1))
    ! has "$app" || numbers+=" $number"
    printf '  %s) %-10s %s\n' $number "$(title "$app")" "${about[$app]}"
  done
  default=${numbers# }
  [ "$default" != "$(seq -s ' ' ${#list[@]})" ] || default=all
  while true; do
    read -rp "Type the numbers you want, like 1 2 4, or none [${default:-none}]: " reply || die "no answer. Use --yes to accept the defaults."
    if ! numbers=$(read_numbers "${reply:-${default:-none}}" ${#list[@]}); then
      say "  type numbers from 1 to ${#list[@]}, all, or none"
    elif [ -z "$numbers" ] && ! has jellyfin && ! has sabnzbd; then
      say "  choose at least one app"
    else break; fi
  done
  for app in "${list[@]}"; do drop "$app"; done
  for number in $numbers; do add "${list[number - 1]}"; done
  if has popcorn && ! has seerr; then add seerr; say "  Popcorn needs Seerr, so that is included."; fi
  say "  Chosen: $(titles)"
}

# Drives that can hold media, as "free KB, tab, folder", most free space first
drives() {
  local system home
  system=$(stat -c %d /) home=$(stat -c %d "$HOME")
  timeout 10 df -PTk 2>/dev/null | tail -n +2 | while read -r _ type _ _ free _ folder; do
    case "$type" in ext[234]|xfs|btrfs|zfs|f2fs|nfs|nfs4) ;; *) continue ;; esac
    case "$folder" in /|/boot*|/snap*|/var*|/usr*|/tmp*|/etc*|/nix*) continue ;; esac
    device=$(stat -c %d "$folder" 2>/dev/null) || continue
    [ "$device" = "$system" ] || [ "$device" = "$home" ] || printf '%s\t%s\n' "$free" "$folder"
  done | sort -rn | awk -F '\t' '!seen[$2]++' | head -7
}
unusable_drives() { # drives the installer can't use, and why
  timeout 10 lsblk -Pno NAME,TYPE,FSTYPE,MOUNTPOINT,SIZE 2>/dev/null | while read -r line; do
    [[ "$line" =~ NAME=\"([^\"]*)\"\ TYPE=\"(part|disk)\"\ FSTYPE=\"([^\"]*)\"\ MOUNTPOINT=\"([^\"]*)\"\ SIZE=\"([^\"]*)\" ]] || continue
    case "${BASH_REMATCH[3]}:${BASH_REMATCH[4]}" in
      *:/boot*|*:/efi*) ;;
      ext[234]:|xfs:|btrfs:|f2fs:) say "  Not ready: /dev/${BASH_REMATCH[1]} (${BASH_REMATCH[5]}). To use it, mount it first and run this again." ;;
      ntfs*:?*|exfat:?*|vfat:?*) say "  Can't be used: ${BASH_REMATCH[4]} (${BASH_REMATCH[5]}, ${BASH_REMATCH[3]}). The apps need a Linux format, like ext4." ;;
    esac
  done
}
folder='^/[A-Za-z0-9._/ -]*[A-Za-z0-9._-]$'
hint="use a full path like /mnt/media, with only letters, numbers, spaces and . _ - /"
pick_folder() { # setting, question, suggestion, folders...
  local setting=$1 question=$2 first=$3 reply i note; shift 3
  local paths=("$@")
  say ""; say "$question"
  for i in "${!paths[@]}"; do
    note=""
    if [ -d "${paths[i]}/movies" ] || [ -d "${paths[i]}/tv" ]; then note=", already has movies or TV"
    elif [[ "${paths[i]}" == "$HOME"/* ]]; then note=", in your home folder"; fi
    printf '  %s) %s  (%s free%s)\n' $((i + 1)) "${paths[i]}" "$(readable "$(free_kb "${paths[i]}")")" "$note"
  done
  [ "$setting" != MEDIA_DIR ] || unusable_drives || true   # only extra information
  while true; do
    read -rp "Number, or another folder [$first]: " reply || die "no answer. Use --yes to accept the defaults."
    reply=${reply:-$first}
    if [[ "$reply" =~ ^[1-9]$ ]] && [ "$reply" -le ${#paths[@]} ]; then reply=${paths[reply - 1]}; fi
    if ! [[ "$reply" =~ $folder ]]; then say "  type a number from the list, or $hint"
    elif [ "$setting" = APPDATA_DIR ] && ! folders_fit "$MEDIA_DIR" "$reply"; then say "  $mixed"
    else break; fi
  done
  printf -v "$setting" '%s' "$reply"; put "$setting" "$reply"
}
choose_media() {
  local drive paths=() library=""
  while IFS=$'\t' read -r _ drive; do
    # A drive that already has a library is used as it is
    if [ -d "$drive/movies" ] || [ -d "$drive/tv" ]; then paths+=("$drive"); library=${library:-$drive}; else paths+=("${drive%/}/media"); fi
  done < <(drives)
  paths+=("$HOME/media")
  pick_folder MEDIA_DIR "Where should movies, TV and downloads go?" "${MEDIA_DIR:-${library:-${paths[0]}}}" "${paths[@]}"
}

# Settings hold keys and every app can read the media folder, so neither may be inside the other
mixed="use a folder that is separate from your media folder. Settings hold keys, and every app can read your media."
separate() { # two folders, also when they are links
  local a b; a=$(realpath -m -- "$1") b=$(realpath -m -- "$2")
  a=${a%/}/ b=${b%/}/
  [[ "$a" != "$b"* && "$b" != "$a"* ]]
}
kept_folders=""   # an earlier install keeps the folders it has
folders_fit() { separate "$1" "$2" || [ "$1:$2" = "$kept_folders" ]; }
choose_settings() {
  local path paths=() first=$HOME/jawn-stack-data
  while read -r path; do
    ! separate "$MEDIA_DIR" "$path" || paths+=("$path")
  done < <(drives | cut -f 2 | sed 's#/*$#/jawn-stack-data#'; echo "$first")
  [ ${#paths[@]} -gt 0 ] || paths=(/srv/jawn-stack-data)
  separate "$MEDIA_DIR" "$first" || first=${paths[0]}
  if [ -n "${APPDATA_DIR:-}" ] && folders_fit "$MEDIA_DIR" "$APPDATA_DIR"; then first=$APPDATA_DIR; fi
  pick_folder APPDATA_DIR "Where should the apps keep their settings?" "$first" "${paths[@]}"
}
# ---- Apps you already have ----
web_address='^((https?://)?[A-Za-z0-9.-]+(:[0-9]{1,5})?(/[A-Za-z0-9._/-]*)?)?$'
tidy_address() { # setting: add http://, and replace localhost, which means something else inside Docker
  local url=${!1}
  if [ -n "$url" ]; then
    [[ "$url" == http*://* ]] || url=http://$url
    while [[ "$url" == */ ]]; do url=${url%/}; done
    # Links to Jellyfin open in your browser, so localhost is fine there if that is how you reach this machine
    if [ "$1:$HOST" != JELLYFIN_URL:localhost ] && [[ "$url" =~ ^(https?://)(localhost|127\.[0-9.]+|0\.0\.0\.0)([:/].*)?$ ]]; then
      url=${BASH_REMATCH[1]}${address:-$HOST}${BASH_REMATCH[3]:-}
      say "  Using $url, because localhost means something else inside Docker."
    fi
  fi
  printf -v "$1" '%s' "$url"; put "$1" "$url"
}
# Does your app answer, and accept the key? 0 = yes, 1 = wrong key, 2 = no such app there, 3 = can't check here.
# The key goes to curl on standard input, so it never shows in the list of running programs.
try_app() { # app, address, key
  local reply
  command -v curl >/dev/null || return 3
  case $1 in
    jellyfin) curl -fsL -m 10 "$2/health" 2>/dev/null | grep -q Healthy || return 2; return 0 ;;
    sabnzbd) reply=$(printf 'data-urlencode = "apikey=%s"\n' "$3" |
               curl -sG -m 10 -K - -d mode=queue -d output=json -w '\n%{http_code}' "$2/api" 2>/dev/null || true) ;;
    *) reply=$(printf 'header = "X-Api-Key: %s"\n' "$3" |
         curl -s -m 10 -K - -w '\n%{http_code}' "$2/api/v3/system/status" 2>/dev/null || true) ;;
  esac
  case "$1:${reply##*$'\n'}:${reply,,}" in
    sabnzbd:200:*'"queue"'*) return 0 ;;
    sabnzbd:*"api key"*) return 1 ;;
    sonarr:200:*'"appname"'*'"sonarr"'*|radarr:200:*'"appname"'*'"radarr"'*) return 0 ;;
    sonarr:401:*|radarr:401:*) return 1 ;;
  esac
  return 2
}
connect_app() { # app, the port and page that show it runs here, text on that page, page with its key
  local name url=${1^^}_URL key=${1^^}_KEY suggested="" result
  name=$(title "$1")
  ! $fresh || $YES || ! found "$2" "$3" || suggested=http://${address:-$HOST}:${2%%/*}
  while true; do
    ask "$url" "  Your $name's address" "$suggested" "$web_address" "use an address like http://192.168.1.20:${2%%/*}, or none"
    tidy_address "$url"
    [ -n "${!url}" ] || break
    $YES || say "  Its API key is at ${!url}$4"
    ask "$key" "  API key, or none to skip $name" "" '^[A-Za-z0-9_-]*$' "use only the letters and numbers of the key, or none"
    [ -n "${!key}" ] || { say "  $name is not connected. You can do that by hand later."; break; }
    result=0; try_app "$1" "${!url}" "${!key}" || result=$?
    case $result in
      0) say "  $name answers and accepts the key."; return ;;
      1) say "  $name doesn't accept that key." ; printf -v "$key" '' ;;
      2) say "  No $name answers at ${!url}." ;;
      3) say "  The key can't be checked now, because curl is not installed."; return ;;
    esac
    ! $YES || die "can't connect your $name. Check ${1^^}_URL and ${1^^}_KEY."
  done
  forget "$1"
}
forget() { local name; for name in "${1^^}_URL" "${1^^}_KEY"; do printf -v "$name" ''; put "$name" ""; done; }
connect_jellyfin() {
  local tried=""
  # Suggest the Jellyfin that was found here, unless you already gave another answer
  if $jellyfin_here && [ "${JELLYFIN_URL:-$suggested_url}" = "$suggested_url" ]; then
    [ -n "$suggested_url" ] && [ -z "${JELLYFIN_URL:-}" ] || { suggested_url=http://$HOST:8096; JELLYFIN_URL=$suggested_url; }
  fi
  while true; do
    ask JELLYFIN_URL "  Your Jellyfin's address, for links (none for Plex or Emby)" "" "$web_address" "use an address like http://192.168.1.20:8096, or none"
    tidy_address JELLYFIN_URL
    [ -n "$JELLYFIN_URL" ] && [ "$JELLYFIN_URL" != "$tried" ] || return 0
    ! try_app jellyfin "$JELLYFIN_URL" "" || { say "  Jellyfin answers."; return; }
    if $YES; then warn "no Jellyfin answers at $JELLYFIN_URL."; return; fi
    say "  No Jellyfin answers there now. Press Enter to use it anyway."
    tried=$JELLYFIN_URL
  done
}
connect_own_apps() { # only asks for apps that something here can use
  local intro="Apps you already have can be connected now. Press Enter, or type none, to skip one."
  intro() { [ -z "$intro" ] || $YES || { say ""; say "$intro"; }; intro=""; }
  if has jellyfin; then :
  elif $no_media_server; then JELLYFIN_URL=""; put JELLYFIN_URL ""
  elif has seerr || has dashboard; then intro; connect_jellyfin; fi
  if has sabnzbd; then forget sabnzbd
  elif has sonarr || has radarr || has popcorn || has dashboard; then intro; connect_app sabnzbd "8080/api?mode=version" version /config/general; fi
  if has sonarr; then forget sonarr
  elif has prowlarr || has sabnzbd || has popcorn || has dashboard; then intro; connect_app sonarr 8989/ping OK /settings/general; fi
  if has radarr; then forget radarr
  elif has prowlarr || has sabnzbd || has dashboard; then intro; connect_app radarr 7878/ping OK /settings/general; fi
  [ -z "$(by_hand)" ] || say "  $(by_hand) can't download without a download app. Connect yours by hand after the install."
}
yes_no() { # setting, question: ask, and suggest the current value
  if confirm "$2" "$([ "$(setting "$1" "$work")" = true ] && echo y || echo n)"; then put "$1" true; else put "$1" false; fi
}

choose_folders() {
  if $YES; then
    ask MEDIA_DIR "" "$HOME/media" "$folder" "$hint"
    ask APPDATA_DIR "" "$HOME/jawn-stack-data" "$folder" "$hint"
  else choose_media; choose_settings; say ""; fi
}
questions() {
  $YES || choose_apps
  save_apps
  choose_folders
  until check_folders; do choose_folders; done
  zone=$(cat /etc/timezone 2>/dev/null || readlink -f /etc/localtime | sed 's#.*/zoneinfo/##')
  ask TZ "Time zone" "${zone:-Etc/UTC}" is_zone "use a name like America/New_York"
  address=$(ip -4 route get 1.1.1.1 2>/dev/null | sed -n 's/.* src \([0-9.]*\).*/\1/p' || true)
  ask HOST "This machine's address on your network" "${address:-localhost}" is_host "use an address like 192.168.1.20, or a name like raspberrypi.local"
  connect_own_apps
  if has popcorn; then
    $YES || { say ""; say "Popcorn, the simple request page. Type none to empty an answer."; }
    ask POPCORN_NAME "  Name on the page" Popcorn "^[[:alnum:] .,!'-]{1,40}$" "use up to 40 letters, numbers, spaces and . , ! ' -"
    ask POPCORN_URL "  Its web address, if you have your own domain" "" '^(https?://[A-Za-z0-9.:/_-]+)?$' "use an address like https://popcorn.example.com, or leave it empty"
    ask OMDB_API_KEY "  Free key from omdbapi.com, for movie scores" "" '^[A-Za-z0-9]*$' "use only the letters and numbers of the key, or leave it empty"
    if ! $YES; then
      yes_no SEASONAL_THEMES "  Change the look around holidays?"
      say "  Popcorn can upload every new download to gofile.io, a PUBLIC file host. Only for files you have the right to share."
      yes_no SHARE_UPLOADS "  Turn uploads on?"
    fi
  fi
}

if $fresh; then
  PUID=$(id -u) PGID=$(id -g)
  for name in PUID PGID $(sed -n 's/^\([A-Z_]*_PORT\|BIND_IP\|VIDEO_HARDWARE\|SEASONAL_THEMES\|COMPOSE_PROJECT_NAME\)=.*/\1/p' .env.example); do
    [ -z "${!name:-}" ] || put "$name" "${!name}"
  done
  use_apps "${APPS:-${ALL[*]}}"
  $YES || { say "A few questions. Press Enter to accept the answer in brackets."
            say "You'll see a summary before anything is installed, and can change everything later."; }
else
  # From here on only .env counts, not what was set outside it
  while IFS='=' read -r name _; do printf -v "$name" '%s' "$(setting "$name" "$work")"; done < <(grep -E '^[A-Z_]+=' "$work")
  kept_folders="$MEDIA_DIR:$APPDATA_DIR"
  # Before 1.1 this only said popcorn or nothing, and the other apps were always on
  case "$COMPOSE_PROFILES" in
    ""|popcorn) use_apps "${ALL[*]}"; [ -n "$COMPOSE_PROFILES" ] || drop popcorn ;;
    *) use_apps "$COMPOSE_PROFILES" ;;
  esac
  save_apps
  $YES || ! confirm "Change the apps or your answers?" n || asking=true
fi

# What already runs from an earlier install
running=" "
if command -v docker >/dev/null; then
  running=" $("${DOCKER[@]}" ps --filter "label=com.docker.compose.project=$(setting COMPOSE_PROJECT_NAME "$work")" \
    --format '{{.Label "com.docker.compose.service"}}' 2>/dev/null | sort -u | tr '\n' ' ' || true) "
fi
in_use() { (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null; }

check_folders() { # returns 1 if other answers are needed
  MEDIA=$(setting MEDIA_DIR "$work") APPDATA=$(setting APPDATA_DIR "$work")
  [ -n "$MEDIA" ] && [ -n "$APPDATA" ] || die "MEDIA_DIR and APPDATA_DIR must be set in .env."
  if ! folders_fit "$MEDIA" "$APPDATA"; then
    $YES && die "APPDATA_DIR: $mixed"
    say "  $mixed"; return 1
  fi
  separate "$MEDIA" "$APPDATA" || warn "your settings and media folders overlap. That keeps working, but every app can read the keys in your settings."
  local existing=$MEDIA
  if [[ "$MEDIA" == /mnt/* || "$MEDIA" == /media/* ]]; then
    while [ ! -d "$existing" ]; do existing=$(dirname "$existing"); done
    if [ "$(stat -c %d "$existing")" = "$(stat -c %d /)" ]; then
      warn "$MEDIA looks like an external drive, but no drive is mounted there. Everything would go on the system disk."
      if ! $DRY_RUN && ! confirm "Continue anyway?" n; then
        $YES && die "mount the drive and run this again."
        return 1
      fi
    fi
  fi
  # Jellyfin refuses to start with less than 2 GB free for its settings
  if [ "$(free_kb "$APPDATA")" -lt 3000000 ]; then
    if $DRY_RUN; then warn "$APPDATA needs at least 3 GB of free space."
    elif $YES; then die "$APPDATA needs at least 3 GB of free space."
    else warn "$APPDATA needs at least 3 GB of free space. Choose another folder for app settings."; return 1; fi
  fi
}
check_ports() { # every chosen app needs its own free port
  local busy="" seen=" " name port app reply next message
  while IFS='=' read -r name port <&4; do
    app=${name%_PORT}; app=${app,,}
    has "$app" || continue
    [[ "$port" =~ ^[0-9]+$ ]] || die "$name must be a number."
    if [[ "$running" != *" $app "* ]]; then
      while ! $YES && { in_use "$port" || [[ "$seen" == *" $port "* ]]; }; do
        next=$((port < 50000 ? port + 10000 : port - 10000))
        while in_use $next || grep -q "_PORT=$next$" "$work"; do next=$((next + 1)); done
        say "Port $port for $(title "$app") is already in use."
        if $DRY_RUN; then   # no need to ask in a practice run
          say "  a real install asks for another one, and suggests $next"
          port=$next; printf -v "$name" '%s' "$port"; put "$name" "$port"; continue
        fi
        read -rp "Another port [$next]: " reply || die "no answer."
        reply=${reply:-$next}
        if ! [[ "$reply" =~ ^[1-9][0-9]{3,4}$ ]] || [ "$reply" -lt 1024 ] || [ "$reply" -gt 65535 ]; then say "  use a number from 1024 to 65535"
        elif grep -q "_PORT=$reply$" "$work"; then say "  another app already has that one"
        else port=$reply; printf -v "$name" '%s' "$port"; put "$name" "$port"; fi
      done
      ! in_use "$port" || busy+=" $port ($name)"
    fi
    [[ "$seen" != *" $port "* ]] || die "port $port is set twice."
    seen+="$port "
  done 4< <(grep -E '^[A-Z]+_PORT=' "$work")
  [ -n "$busy" ] || return 0
  message="these ports are already in use:$busy. Pick others, like SONARR_PORT=18989 ./install.sh"
  if $DRY_RUN; then warn "$message"; else die "$message"; fi
}
find_hardware() { # optional: video hardware, so Jellyfin can convert video faster
  local device; devices=()
  if has jellyfin && [ "$(setting VIDEO_HARDWARE "$work")" != off ]; then
    for device in /dev/dri/renderD* /dev/video10 /dev/video11 /dev/video12; do
      [ ! -c "$device" ] || devices+=("$device")
    done
  fi
  compose_file=$(setting COMPOSE_FILE "$work")
  compose_file=${compose_file//:compose.hardware.yml/}
  [ ${#devices[@]} -eq 0 ] || compose_file+=:compose.hardware.yml
  put COMPOSE_FILE "$compose_file"
}
find_leftovers() { # running apps that are no longer chosen
  local service; leftovers=()
  for service in $running; do
    [[ " ${ALL[*]} popcorn-api popcorn-jobs " != *" $service "* ]] || has "${service%-*}" || leftovers+=("$service")
  done
}
row() { printf '  %-16s %s\n' "$1" "$2"; }
summary() {
  local app ports="" own=""
  for app in jellyfin sabnzbd radarr sonarr; do ! own $app || own+=", $(title $app) $(value "${app^^}_URL")"; done
  for app in "${MENU[@]}"; do ! has "$app" || ports+=", $(title "$app") $(value "${app^^}_PORT")"; done
  say ""; say "Your choices:"
  row Apps "$(titles)"
  [ -z "$own" ] || row "Your own apps" "${own#, }"
  [ -z "$(by_hand)" ] || row "Download app" "your own. Connect it by hand in $(by_hand)."
  [ ${#leftovers[@]} -eq 0 ] || row "Will stop" "${leftovers[*]} (settings are kept)"
  row "Media folder" "$MEDIA ($(readable "$(free_kb "$MEDIA")") free)"
  row "App settings" "$APPDATA"
  row Address "$(value HOST)"
  row "Who can connect" "$([ "$(value BIND_IP)" = 127.0.0.1 ] && echo "only this machine" || echo "your network")"
  row Ports "${ports#, }"
  row "Time zone" "$(value TZ)"
  ! has jellyfin || row "Video hardware" "${devices[*]:-none, which is fine}"
  if has popcorn; then
    row "Popcorn" "\"$(value POPCORN_NAME)\", web address: $(value POPCORN_URL | grep . || echo none), movie scores: $([ -n "$(value OMDB_API_KEY)" ] && echo on || echo off)"
    row "" "holiday looks: $([ "$(value SEASONAL_THEMES)" = false ] && echo off || echo on), PUBLIC uploads: $([ "$(value SHARE_UPLOADS)" = true ] && echo ON || echo off)"
  fi
}

# Ask, check and show everything, until it's right
while true; do
  if $asking; then questions; else until check_folders; do choose_folders; done; fi
  asking=true
  check_ports; find_hardware; find_leftovers; summary
  ! $DRY_RUN && ! $YES || break
  read -rp "Press Enter to install, c to change your answers, or q to quit: " reply || reply=q
  case "$reply" in
    ""|[Yy]*) break ;;
    [Qq]*|[Nn]*) die "nothing was changed." ;;
  esac
done
# Docker prefers values from the environment over .env, so only .env may count from here on
while IFS='=' read -r name _; do unset "$name"; done < <(grep -E '^[A-Z_]+=' "$work")

hardware() {
  say "# Written by install.sh for this machine's video hardware."
  say "services:"
  say "  jellyfin:"
  say "    devices:"
  printf '      - %s\n' "${devices[@]}"
  say "    group_add:"
  stat -c '      - "%g"' "${devices[@]}" | sort -u
}
cards() { # list of apps, settings file: the dashboard's cards for only those and your own apps, without empty groups
  local app url list=$1 own=" "
  for app in jellyfin sonarr radarr sabnzbd; do
    url=$(setting "${app^^}_URL" "$2")
    [[ ",$1," == *",$app,"* || -z "$url" ]] || { list+=",$app"; own+="$app=$url "; }
  done
  awk -v apps=",$list," -v own="$own" '
    /^- /     { group = $0; next }
    /^    - / { name = tolower($2); sub(/:$/, "", name); show = index(apps, "," name ",")
                url = ""; if (i = index(own, " " name "=")) { url = substr(own, i + length(name) + 2); sub(/ .*/, "", url) }
                if (show && group != "") { print (printed++ ? "\n" : "") group; group = "" } }
    /^#/      { print; next }
    /^ / && show {
      if (url != "" && /^ *href:/) sub(/http:.*/, url)
      else if (url != "") sub(/http:\/\/[a-z]+:[0-9]+/, url)
      print }' config/homepage/services.yaml
}

chosen=$(value COMPOSE_PROFILES)
old_apps=$chosen
[ ! -f .env ] || old_apps=$(setting COMPOSE_PROFILES .env)
case "$old_apps" in ""|popcorn) old_apps="jellyfin,seerr,sonarr,radarr,prowlarr,sabnzbd,dashboard,$old_apps"; old_apps=${old_apps%,} ;; esac
new_cards=$(cards "$chosen" "$work")
old_cards=$new_cards
[ ! -f .env ] || old_cards=$(cards "$old_apps" .env)

# Parents are listed too, so they get the right owner
folders=("$MEDIA"/{movies,tv,downloads} "$MEDIA"/downloads/{incomplete,complete} "$MEDIA"/downloads/complete/{tv,movies}
  "$APPDATA"/{seerr,sonarr,radarr,prowlarr,sabnzbd,homepage,jellyfin,popcorn} "$APPDATA"/jellyfin/{config,cache} "$APPDATA"/popcorn/public)

say ""
if $DRY_RUN; then
  say "Settings that would be saved in .env:"
  unused=""
  for app in "${ALL[@]}"; do has "$app" || unused+="|${app^^}"; done
  grep -E '^[A-Z_]+=' "$work" | sed -E "s/^([A-Z_]*KEY)=.+/\1=(hidden)/; s/^(${unused#|})_PORT=.*/&   (not used)/; s/^/  /"
  if [ ${#devices[@]} -gt 0 ]; then say "Video hardware for Jellyfin (compose.hardware.yml):"; hardware | sed 's/^/  /'; fi
  say "Folders that would be created:"
  for folder in "${folders[@]}"; do [ -d "$folder" ] || say "  $folder"; done
else
  umask 022
  (umask 077; cat "$work" > .env.new; mv .env.new .env)
  if [ ${#devices[@]} -gt 0 ]; then hardware > compose.hardware.yml; else rm -f compose.hardware.yml; fi
  new_appdata=false; [ -d "$APPDATA" ] || new_appdata=true
  if ! mkdir -p "${folders[@]}" 2>/dev/null; then
    say "Creating the folders needs admin rights."
    sudo mkdir -p "${folders[@]}"
  fi
  owner="$(setting PUID "$work"):$(setting PGID "$work")"
  for folder in "${folders[@]}"; do
    # Only folders with the wrong owner, and never the files inside them
    [ "$(stat -c %u:%g "$folder")" = "$owner" ] || sudo chown "$owner" "$folder" || die "can't change the owner of $folder. Use a drive with a Linux format, like ext4."
  done
  if $new_appdata; then
    # The apps keep their keys in here, so only you can open it
    [ "$(stat -c %u:%g "$APPDATA")" = "$owner" ] || sudo chown "$owner" "$APPDATA"
    chmod 700 "$APPDATA"
  fi
  for file in config/homepage/*; do
    copy="$APPDATA/homepage/$(basename "$file")"
    if [ "$(basename "$file")" != services.yaml ]; then [ -e "$copy" ] || cp "$file" "$copy"
    elif [ ! -e "$copy" ]; then printf '%s\n' "$new_cards" > "$copy"
    elif [ "$old_cards" = "$new_cards" ]; then :
    elif [ "$(cat "$copy")" = "$old_cards" ]; then printf '%s\n' "$new_cards" > "$copy"   # never edited, so safe to replace
    else warn "you changed the dashboard yourself, so add or remove cards in $copy."; fi
  done
fi

# ---- Start ----
say ""; say "Downloading and starting the apps. The first time takes a while."
run "${DOCKER[@]}" compose pull --ignore-buildable
for service in "${leftovers[@]}"; do
  for id in $("${DOCKER[@]}" ps -q --filter "label=com.docker.compose.project=$(value COMPOSE_PROJECT_NAME)" --filter "label=com.docker.compose.service=$service"); do
    say "Stopping $service. Its settings are kept."
    run "${DOCKER[@]}" stop "$id"; run "${DOCKER[@]}" rm "$id"
  done
done
run "${DOCKER[@]}" compose up -d --build --remove-orphans

say ""; say "Connecting the apps to each other. This waits for them to start."
connected=true
run "${DOCKER[@]}" compose run --build --rm --no-deps -T popcorn-jobs python connect.py || connected=false
! has dashboard || run "${DOCKER[@]}" compose up -d dashboard   # picks up the keys

host=$(setting HOST "$work")
link() { printf '  %-10s http://%s:%s\n' "$1" "$host" "$(setting "$2" "$work")"; }
say ""
if $DRY_RUN; then say "Practice run finished. Nothing was changed."; exit 0; fi
$connected || warn "some apps could not be connected (see above). Run ./install.sh again in a few minutes."
[ "${DOCKER[0]}" = docker ] || say "Docker needs admin rights here, so put sudo in front of docker commands."
say "Ready:"
for app in dashboard popcorn jellyfin seerr sonarr radarr prowlarr sabnzbd; do
  ! has "$app" || link "$(title "$app")" "${app^^}_PORT"
done
say ""
step=0 library=""
todo() { step=$((step + 1)); say "  $step. $1"; }
for app in sonarr radarr prowlarr; do ! has $app || library+=", $(title $app)"; done
page() { echo "http://$host:$(value "${1^^}_PORT")$2"; }
say "Do these first. Until you do, anyone who can reach the apps can open them:"
[ -z "$library" ] || todo "Set a login in each of these: ${library#, }."
! has sabnzbd  || todo "Set a login in SABnzbd: $(page sabnzbd /config/general)"
! has jellyfin || todo "Open Jellyfin, create your account, and add /media/movies and /media/tv."
if has seerr; then
  if has jellyfin; then todo "Open Seerr and connect it to Jellyfin and the other apps (README.md has the addresses)."
  elif own jellyfin; then todo "Open Seerr and connect your Jellyfin: $(value JELLYFIN_URL)"
  else todo "Open Seerr and connect your own media server. Use its network address, not localhost."; fi
fi
if [ -n "$(by_hand)" ]; then
  todo "Add your own download app (README.md, \"Using apps you already have\"):"
  for app in radarr sonarr; do ! has $app || say "     $(title $app): $(page $app /settings/downloadclients)"; done
fi
if has sabnzbd || has prowlarr; then say "Then add your accounts, so there is something to download from:"; fi
! has sabnzbd  || todo "Your Usenet provider, in SABnzbd: $(page sabnzbd /config/server)"
! has prowlarr || todo "Your indexers, with Add Indexer in Prowlarr: $(page prowlarr /)"
[ $step -gt 0 ] || say "  Nothing to set up."
say "To change the apps or your answers later, run ./install.sh again."
