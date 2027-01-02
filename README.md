# jawn-stack

A home media server in Docker. It runs anywhere Docker runs: one Compose file with the apps, already connected to each other, and a dashboard.

```sh
./install.sh            # Linux: asks a few questions, then sets everything up
docker compose up -d    # or do it yourself, see "Without the installer"
```

You choose the apps, and bring your own Usenet provider and indexers.

[![Open in GitHub Codespaces](https://github.com/codespaces/badge.svg)](https://codespaces.new/JonathanHaas/jawn-stack) [![Codespace](https://github.com/JonathanHaas/jawn-stack/actions/workflows/codespace.yml/badge.svg?branch=main)](https://github.com/JonathanHaas/jawn-stack/actions/workflows/codespace.yml)

Try it in your browser, without installing anything. See [Testing](#testing).

**Contents:** [What you get](#what-you-get) · [How it fits together](#how-it-fits-together) · [What you need](#what-you-need) · [Where it runs](#where-it-runs) · [At home or in the cloud](#at-home-or-in-the-cloud) · [Quick start](#quick-start) · [Finish setting up](#finish-setting-up) · [Using apps you already have](#using-apps-you-already-have) · [What the installer does](#what-the-installer-does) · [Settings](#settings) · [Popcorn](#popcorn-optional) · [Remote access](#remote-access) · [Keys](#keys) · [Secrets](#secrets) · [Privacy](#privacy) · [Backups](#backups) · [Update or remove](#update-or-remove) · [Troubleshooting](#troubleshooting) · [FAQ](#faq) · [Testing](#testing) · [Open source](#open-source) · [Disclaimer](#disclaimer)

## What you get

| App | What it does | Port |
|---|---|---|
| [Homepage](https://github.com/gethomepage/homepage) | Dashboard with links and status | 3000 |
| [Jellyfin](https://github.com/jellyfin/jellyfin) | Plays your movies and shows | 8096 |
| [Seerr](https://github.com/seerr-team/seerr) | Handles requests | 5055 |
| [Sonarr](https://github.com/Sonarr/Sonarr) | Finds and organizes TV | 8989 |
| [Radarr](https://github.com/Radarr/Radarr) | Finds and organizes movies | 7878 |
| [Prowlarr](https://github.com/Prowlarr/Prowlarr) | Manages indexers | 9696 |
| [SABnzbd](https://github.com/sabnzbd/sabnzbd) | Downloads from Usenet | 8090 |
| Popcorn | A friendly page to browse and request titles | 8088 |

Every app is optional. The installer asks what you want, and what you already have.

## How it fits together

```text
You ask for a title in Popcorn or Seerr
        |
        v
Sonarr (TV) or Radarr (movies)  <---  Prowlarr gives them your indexers
        |  picks a release
        v
SABnzbd downloads it from your Usenet provider
        |
        v
Sonarr or Radarr renames it and moves it to your library
        |
        v
Jellyfin plays it on your TV, phone or browser
```

The dashboard shows the status of all of them in one place.

The apps run in Docker containers and reach each other by name, such as `sonarr` or `jellyfin`. That's why you use those names, not your machine's address, when one app asks for another.

**Your media folder** looks like this. Inside the apps it is called `/media`.

```text
<media folder>/
  movies/                 Radarr's library
  tv/                     Sonarr's library
  downloads/
    incomplete/           in progress
    complete/movies, tv   finished, waiting to be moved
```

Keep it all on one drive, so finished downloads are moved instead of copied.

## What you need

- A 64-bit machine that runs Docker, with Compose 2.24 or newer. The installer needs Linux, and offers to install Docker if it is missing.
- 4 GB of memory or more
- About 10 GB of free space for the apps and their settings, plus room for your media
- If you use an external drive: mount it before you start

**Good to know**

- **Drive:** an SSD or hard drive is better than an SD card for media and downloads. Use a Linux format such as ext4, because the apps need to set file owners. On a small board like a Raspberry Pi, a drive with its own power supply is more reliable.
- **Converting video:** if a device can't play a file as it is, Jellyfin has to convert it, which is heavy work for a small machine. Choose formats your devices can play, or use one with Intel or AMD graphics.
- **Accounts you need:** a Usenet provider and at least one Usenet indexer. Both usually cost money, and neither is included. See [Keys](#keys).

## Where it runs

Anywhere Docker runs. Every app is published for 64-bit Intel and AMD (amd64) and for ARM (arm64), and Docker picks the right version by itself.

| Machine | How | Tested |
|---|---|---|
| Linux PC, mini PC or server (amd64) | Installer or Compose | Full installs on GitHub's machines are set up (see [Testing](#testing)). No reports from a home PC yet. |
| Raspberry Pi 4 or 5 with the 64-bit OS, or other ARM Linux (arm64) | Installer or Compose | Each app, on a Raspberry Pi 4 |
| Mac or Windows with Docker Desktop | [Compose](#without-the-installer) | Not yet |

**With Docker Desktop,** expect some limits: Jellyfin can't use the video chip, reading and writing media is slower, you have to give Docker access to your folders, and the apps stop while the computer sleeps.

**What the installer takes care of on Linux:**

| Part | What it does |
|---|---|
| **Docker** | Offers Docker's official script if Docker is missing. If that doesn't support your Linux version, install Docker yourself first. |
| **Folders** | Creates them, makes you their owner and checks that an external drive is mounted |
| **Video hardware** (optional) | Lets Jellyfin use the video chip if it finds one. Without it, Jellyfin converts video with the processor, which is slower. To turn it off, set `VIDEO_HARDWARE=off`. NVIDIA cards are not set up. |

## At home or in the cloud

The same setup works at home and on a rented cloud server (a VPS). A few things change:

| | At home | On a cloud server |
|---|---|---|
| **Who can reach it** | Your home network | **The whole internet**, unless you close it off first |
| **Storage** | A drive you own | Rented by the month, and often the biggest cost |
| **Converting video** | Uses the video chip, if there is one | Usually no video chip, so choose formats your devices can play |
| **Watching** | Over your own network | Over the internet, and some providers limit or charge for traffic |
| **Privacy** | Everything is in your home | Your files and keys are on someone else's computer |
| **Rules** | Your internet provider's | Also the server provider's. Check what they allow. |

**At home:** follow the [quick start](#quick-start) as it is.

**On a cloud server:** the apps have no logins at first, so never start them open to the internet. A server firewall such as `ufw` is not enough, because Docker's ports go around it.

1. Create a normal user with `sudo` rights. The installer doesn't run as root.
2. Install so that only the server itself can reach the apps:

```sh
BIND_IP=127.0.0.1 HOST=localhost ./install.sh
```

3. On your own computer, open a private connection (an SSH tunnel) and leave it running:

```sh
ssh -L 3000:localhost:3000 -L 8096:localhost:8096 -L 5055:localhost:5055 -L 8989:localhost:8989 \
    -L 7878:localhost:7878 -L 9696:localhost:9696 -L 8090:localhost:8090 -L 8088:localhost:8088 you@your-server
```

4. Open `http://localhost:3000` on your computer and [finish setting up](#finish-setting-up), logins first.
5. For everyday use, run Tailscale or a Cloudflare Tunnel on the server. Both can pass visitors on to `localhost`, so `BIND_IP` can stay as it is. Set `HOST` to the name or address you'll use. See [Remote access](#remote-access).

Running it on a cloud server this way hasn't been tried yet.

## Quick start

Download the newest version from the [releases page](../../releases), unpack it and open a terminal in that folder.

### With the installer (Linux)

```sh
./install.sh --dry-run   # asks the questions and shows the plan, changes nothing
./install.sh
```

### Without the installer

Any system with Docker Compose. Everything goes in a `data` folder here, unless you choose other folders in `.env`.

```sh
cp .env.example .env
mkdir -p data/media/movies data/media/tv data/media/downloads
mkdir -p data/settings/seerr data/settings/sonarr data/settings/radarr data/settings/prowlarr data/settings/sabnzbd
mkdir -p data/settings/jellyfin/config data/settings/jellyfin/cache data/settings/popcorn/public
cp -r config/homepage data/settings/homepage
docker compose up -d
docker compose run --rm --no-deps popcorn-jobs python connect.py   # connects the apps
docker compose up -d --force-recreate dashboard                    # shows their status
```

Before the first `docker compose up`, check these in `.env`:

- `HOST`: this machine's address, if you want to open the apps from other devices
- `COMPOSE_PROFILES`: the apps you want
- `PUID` and `PGID`: on Linux, the numbers that `id -u` and `id -g` show
- `TZ`: your time zone

On Windows, run these in a WSL terminal.

**Then open the dashboard** at `http://<your machine's address>:3000`.

## Finish setting up

Do this right away, and skip the apps you left out. **Until each app has a login, anyone on your network can open it.**

The installer ends with links to the pages you need, and the dashboard links to every app. This order works best:

**1. Sonarr, Radarr and Prowlarr: set logins**

Each one asks for a login method, username and password the first time you open it. Choose Forms, and require the login for everyone.

**2. SABnzbd: add your Usenet provider**

- The first visit opens a short setup. Later, it's under Config > Servers (`http://<your machine's address>:8090/config/server`). Enter your provider's server address, username and password, and test the connection.
- Then set a username and password under Config > General.
- The download folders and the `movies` and `tv` categories are already set. Leave them as they are.

**3. Prowlarr: add your indexers**

- Open `http://<your machine's address>:9696`, choose Add Indexer, pick yours and enter the key from your indexer account.
- They appear in Sonarr and Radarr by themselves. If not, choose Sync App Indexers.

**4. Jellyfin: create your account and libraries**

- Follow the setup and create your account.
- Add a Movies library with the folder `/media/movies`, and a Shows library with `/media/tv`.
- If the installer found video hardware, Jellyfin can use it, but only after you choose it under Dashboard > Playback.

**5. Seerr: connect everything**

- With your own media server, see [Using apps you already have](#using-apps-you-already-have). Otherwise choose Jellyfin and use `http://jellyfin:8096`. Sign in with your Jellyfin account and turn on both libraries.
- Add Radarr: server `radarr`, port `7878`, no SSL.
- Add Sonarr: server `sonarr`, port `8989`, no SSL.
- Each needs its API key, found in that app under Settings > General. After a successful test, pick a quality profile and the folder `/media/movies` or `/media/tv`, and make it the default server.

**6. Try it**

Request one title you have the right to download. Watch it go through Radarr or Sonarr, then SABnzbd, and show up in Jellyfin.

Never open these ports to the internet on your router. See [Remote access](#remote-access) instead.

## Using apps you already have

Tell the installer what you have, and it leaves those apps out. It then offers to connect them: it looks for them on this machine, asks for their address and key, and checks both right away. Press Enter at the key, or type `none`, to skip one and connect it by hand later.

**Use the network address,** like `http://192.168.1.20:8989`. Inside Docker, `localhost` means something else, so the installer replaces it if you type it. Set `HOST` to a network address too, or your own apps can't reach the new ones.

**Where to find the key**

| Your app | Open | Copy |
|---|---|---|
| Sonarr | `http://<its address>:8989/settings/general` | API Key |
| Radarr | `http://<its address>:7878/settings/general` | API Key |
| SABnzbd | `http://<its address>:8080/config/general` | API Key, not the NZB Key |
| Jellyfin | no key needed, only its address | |

What you type stays hidden. The keys are saved in `.env`, which only you can read.

**What it connects**

| You have | What happens |
|---|---|
| Sonarr or Radarr | Prowlarr sends it your indexers. If you install SABnzbd and your app has no download app yet, SABnzbd is added. |
| SABnzbd | The Sonarr and Radarr you install use it. It gets the categories `tv` and `movies` if they are missing. |
| Jellyfin | Popcorn links to it, and the dashboard shows if it is running. In Seerr you connect it yourself. |

The dashboard shows a card for each, and Popcorn shows what your Sonarr and SABnzbd are downloading, to anyone who can open it. Nothing else in your apps is changed. Links between two apps you already had are yours to manage.

**Downloads need a folder that both sides can see.** Let your SABnzbd save somewhere in the media folder you chose. The installer then adds the Remote Path Mapping that Sonarr and Radarr need. If it can't, it says what to fill in.

**By hand**

- **Seerr with your own Jellyfin, Plex or Emby:** choose your server and enter its network address and port. Add `movies/` and `tv/` from your media folder to its libraries.
- **NZBGet or a torrent app:** in Sonarr and Radarr, go to Settings > Download Clients and add it by its network address. Let it save in your media folder. That folder has another name there, `/media`, so add a Remote Path Mapping on the same page.
- **Your own Prowlarr:** add Sonarr and Radarr under Settings > Apps, by network address.

Popcorn's uploads and delete button only work with a Sonarr and Radarr that jawn-stack installed.

## What the installer does

**It asks:**

1. whether you already have a media server (Jellyfin, Plex or Emby), and if not, whether to install Jellyfin
2. whether you already have an app that downloads, and if not, whether to install SABnzbd
3. which of the other apps you want. Type their numbers, or press Enter for all. Leave out any you already have.
4. where your media goes: pick one of the drives it found, or type a folder
5. where the apps keep their settings, from the same kind of list (see below)
6. your time zone and this machine's address on your network
7. for the address and key of apps you already have, if you want them connected
8. for Popcorn: the name on the page, its web address, a free OMDb key for movie scores, holiday looks, and uploads to a public file host (off unless you say yes)
9. for another port, if one is already taken

It checks each answer: an address has to look like one, a time zone has to exist, and a key has to work.

**The settings folder** must be separate from your media folder: not inside it, and not around it. Every app can read your media, and the settings hold keys. An SSD is the best place. It needs 3 GB or more, and it's what you back up.

Press Enter to accept the answer in brackets. Then it shows a summary of every choice. **Nothing is installed until you press Enter there**, and you can still change your answers or quit.

**Then it:**

1. checks your system, free space and that the ports are free
2. after you accept the summary, saves your answers in `.env`
3. if it finds video hardware, writes `compose.hardware.yml` so Jellyfin can use it
4. creates the media and settings folders
5. downloads and starts the apps
6. connects the apps you chose, and your own: download folders, Sonarr and Radarr to SABnzbd, Prowlarr to both, and the dashboard
7. lists what is left to do, with links to the right pages: logins, your Usenet provider in SABnzbd and your indexers in Prowlarr

**It doesn't** touch existing media, change your router or firewall, or add scheduled jobs to your system. It uses `sudo` only if it needs it to install or run Docker, or to create folders.

To skip the questions, set your answers first:

```sh
MEDIA_DIR=/mnt/media APPDATA_DIR=/opt/jawn-stack ./install.sh --yes                 # every app
APPS="jellyfin radarr sabnzbd" MEDIA_DIR=/mnt/media ./install.sh --yes              # only these
```

The names for `APPS` are `jellyfin`, `seerr`, `sonarr`, `radarr`, `prowlarr`, `sabnzbd`, `dashboard` and `popcorn`. Besides the folders, this also works for `TZ`, `HOST`, the ports, `BIND_IP`, `VIDEO_HARDWARE`, `SEASONAL_THEMES`, `POPCORN_NAME`, `POPCORN_URL`, `OMDB_API_KEY`, and the addresses and keys of [apps you already have](#using-apps-you-already-have). Anything you type on the command line can end up in your shell history, so enter keys in the installer if you can.

Run it as your normal user, without `sudo`. Running it again is safe: it keeps your settings and adds what's missing. It also asks if you want to **change your apps or answers**. An app you switch off is stopped and its settings are kept. The links to it in the other apps are removed, and come back if you switch it on again.

## Settings

Your settings are in `.env`. After a change, run `./install.sh` again. Once `.env` exists, only the values in it count.

| Setting | What it is | Default |
|---|---|---|
| `MEDIA_DIR` | Movies, TV and downloads. Keep them on one drive. | asked |
| `APPDATA_DIR` | Each app's settings | asked |
| `TZ` | Time zone, like `America/New_York` | asked |
| `HOST` | This machine's address, used for links | asked |
| `PUID`, `PGID` | The user and group that own your files | your user |
| `BIND_IP` | `0.0.0.0` = your network, `127.0.0.1` = this machine only | `0.0.0.0` |
| `JELLYFIN_PORT`, `SONARR_PORT` ... | One port per app. Not used for apps you left out. | see above |
| `VIDEO_HARDWARE` | `auto` = let Jellyfin use the video chip if there is one, `off` = never | `auto` |
| `COMPOSE_PROFILES` | The apps to run, with commas in between. Easier to change with `./install.sh`. | asked |
| `POPCORN_NAME` | The name on the Popcorn page | `Popcorn` |
| `SEASONAL_THEMES` | Change the look and title around holidays | `true` |
| `POPCORN_URL` | Popcorn's web address, for link previews | empty |
| `JELLYFIN_URL` | Your own Jellyfin, or another address for Popcorn's links to this one | this machine, if Jellyfin is installed |
| `SONARR_URL`, `RADARR_URL`, `SABNZBD_URL` | Apps you already have. Only used if jawn-stack doesn't run that app. | empty |
| `SONARR_KEY`, `RADARR_KEY`, `SABNZBD_KEY` | Their API keys | empty |
| `OMDB_API_KEY` | Free key from [omdbapi.com](https://www.omdbapi.com), adds scores | empty |
| `SHARE_UPLOADS` | Upload new downloads to a public file host | `false` |
| `SHARE_DAYS` | Days until Popcorn shows an upload as expired | `10` |
| `ALLOW_DELETE` | Let Popcorn's visitors delete files | `false` |

`COMPOSE_PROJECT_NAME` and `COMPOSE_FILE` are for Docker. Leave them as they are.

## Popcorn (optional)

Popcorn is a simple page for your household: search, request, and see what's downloading. Requests leave the page once Seerr marks them as complete. With uploads on, it also lists new titles to download. Behind it is a small helper, `popcorn-api`, that passes requests on to the apps, so their keys never reach the browser.

- **It has no login.** Anyone who can open it can request titles. Keep it on your home network, or put a login in front of it.
- **Uploads are off.** With `SHARE_UPLOADS=true`, every new download is uploaded to gofile.io, a public file host, where anyone with the link can get it. Only turn it on for files you have the right to share.
- **Deleting is off.** With `ALLOW_DELETE=true`, anyone who can open Popcorn can delete movies and episodes from your drive.

**To make it yours,** set `POPCORN_NAME`. The look changes around holidays, and `SEASONAL_THEMES=false` keeps the standard look all year. Colors, texts and dates are all in `app/themes.json`, where `{name}` stands for your name. Run `./install.sh` after a change. An update replaces that file, so keep a copy.

**To turn Popcorn off later,** run `./install.sh`, choose to change your answers and switch it off in the list.

## Remote access

Nothing is reachable from outside your home unless you set that up. Nothing here depends on a certain service. Two common ways, neither included:

| | Good for | How it works |
|---|---|---|
| [Tailscale](https://tailscale.com) | You and your household, all apps | A private network between your own devices. Nothing is public. |
| [Cloudflare Tunnel](https://developers.cloudflare.com/cloudflare-one/) | Sharing Popcorn or Seerr with people who won't install anything | A public web address, which needs a domain of your own |

- **Tailscale:** the dashboard only opens at the address in `HOST`. To use the same addresses away from home, set this machine up as a Tailscale subnet router.
- **Cloudflare:** put a login (Cloudflare Access) in front before you share an address, above all for Popcorn, which has none. Set `POPCORN_URL` to its public address. Check Cloudflare's terms before you stream video through it.
- Don't make Sonarr, Radarr, Prowlarr or SABnzbd public. They control your downloads and files.

## Keys

**You don't need a key or a GitHub account to download or install jawn-stack.** These are the only keys and accounts involved:

| What | Needed? | Where you get it | Where it goes |
|---|---|---|---|
| Keys for the Sonarr, Radarr, Prowlarr, SABnzbd and Seerr it installs | Yes, but automatic | Each app makes its own when it first starts | Connected for you. Only Seerr asks for two, see [Finish setting up](#finish-setting-up). |
| Keys for a Sonarr, Radarr or SABnzbd you already have | Only to connect them | In that app, see [where to find the key](#using-apps-you-already-have) | The installer asks for it |
| Usenet provider account | To download with SABnzbd | A provider you choose, usually paid | SABnzbd |
| Indexer key | To find downloads | Your account page at an indexer you choose | Prowlarr |
| OMDb key | No, it only adds movie scores to Popcorn | [omdbapi.com](https://www.omdbapi.com/apikey.aspx), free | The installer asks for it, or `OMDB_API_KEY` in `.env` |

**To get a free OMDb key:**

1. Open [omdbapi.com/apikey.aspx](https://www.omdbapi.com/apikey.aspx) and choose **FREE** (1,000 lookups a day).
2. Enter your email address, fill in the rest of the form and submit it.
3. OMDb emails you the key. If the email has an activation link, open it, or the key won't work.
4. Run `./install.sh`, choose to change your answers and enter the key. Without the installer, set `OMDB_API_KEY` in `.env` and run `docker compose up -d`.

## Secrets

An API key is a password that lets one app control another. Treat them all like passwords.

| Where | What's in it | Who can read it |
|---|---|---|
| `.env` | Your settings, your OMDb key if you add one, and the keys of apps you already had | only you |
| `<settings folder>/popcorn/dashboard.env` | Copies of the app keys, for the dashboard | only you |
| `<settings folder>/<app>/` | Each app's own key, your logins, and your provider's password | only you, if the installer created the settings folder |

**How the keys get there:** each app makes its own key the first time it starts. The installer reads those keys and uses them to connect the apps. You never have to paste them into `.env`. Only for apps you already had does it ask for the key.

**Keeping them safe:**

- `.env` is listed in `.gitignore`, so Git leaves it out. Don't force it in, and don't post it when asking for help.
- If your settings folder already existed, make it private yourself: `chmod 700 <settings folder>`
- Logs and screenshots can show keys too. Check them before sharing.

**To replace a key,** make a new one in the app (Settings > General, or Config > General in SABnzbd). Then:

| New key in | Update it in |
|---|---|
| Sonarr or Radarr | Prowlarr (Settings > Apps) and Seerr (Settings > Services) |
| SABnzbd | Sonarr and Radarr (Settings > Download Clients) |
| Prowlarr | Sonarr and Radarr: in Prowlarr, choose Sync App Indexers |
| Seerr | nothing else |
| OMDb | `.env` |

Finish with `./install.sh`, which updates the dashboard. Popcorn picks up new keys by itself. For an app you already had, choose to change your answers and enter the new key there. That also updates the apps jawn-stack connected to it.

## Privacy

jawn-stack itself has no accounts, ads, analytics or tracking, and sends nothing to its authors. Your settings, history and media stay on your machine, in the two folders you chose.

The apps do go online to do their work:

| What | Contacts |
|---|---|
| Installer | Docker's site (only if you let it install Docker) and the sites the apps are downloaded from |
| Jellyfin, Seerr, Sonarr, Radarr | Movie and TV databases, such as TMDB, for details and pictures |
| Prowlarr, Sonarr, Radarr | The indexers you add, including what is searched for |
| SABnzbd | Your Usenet provider |
| Popcorn | TMDB for pictures, loaded by each visitor's browser. OMDb, only with a key. gofile.io, only with uploads on. |
| Homepage | An icon service, loaded by your browser. It may also check GitHub for updates. |

**Usage data:** Sonarr, Radarr and Prowlarr send anonymous usage and error data to their developers by default. To stop it, turn off "Send Anonymous Usage Data" under Settings > General in each one.

These services can see your internet address, and each has its own privacy policy. Popcorn remembers only light or dark mode in the visitor's browser. Its web server keeps normal visit logs, with addresses and searches, on your machine. Logs are limited to about 30 MB per app.

## Backups

jawn-stack doesn't make backups. Your settings folder and `.env` are what you need to get everything back:

```sh
docker compose stop
sudo tar -czf ~/jawn-stack-backup.tar.gz .env <settings folder>
sudo chmod 600 ~/jawn-stack-backup.tar.gz   # only admins can open it
docker compose start
```

The backup contains your keys and logins. Store it somewhere private, and not only on this machine. Back up your media separately.

## Update or remove

- **Update:** make a backup, unpack the new release over this folder and run `./install.sh`. Your `.env` stays.
- **Stop:** `docker compose down`. Your media and settings stay.
- **Remove:** stop it, then delete this folder and your settings folder. Your media is never deleted for you.

## Troubleshooting

| Problem | Try |
|---|---|
| "Permission denied" from Docker | Put `sudo` in front of `docker` commands. |
| "Run this as your normal user" | Start `./install.sh` without `sudo`. It asks for admin rights when it needs them. |
| "Can't read .env" | An earlier run with `sudo` made it root's. Run the command it shows. |
| "Can't change the owner" | The drive's format can't store owners. Use a Linux format, like ext4. |
| "Needs at least 3 GB of free space" | Free up space, or choose another settings folder |
| "Use a folder that is separate from your media folder" | Choose a settings folder that is not inside your media folder, and not around it. Every app can read your media, and settings hold keys. |
| "No Sonarr answers" at your own app | Use the address and port you open it with in your browser. If it ends in something like `/sonarr`, include that. |
| "Doesn't accept that key" | Copy the API Key again. In SABnzbd, don't use the NZB Key. |
| Your own app can't be connected after the install | The message says why. A firewall can block Docker's apps, and `HOST` must be a network address, not `localhost`. Then run `./install.sh` again. |
| Something isn't running | `docker compose ps`, then `docker compose logs sonarr` (or another app) |
| "Port is already in use" | Type another one when asked. With `--yes`, set it first: `SONARR_PORT=18989 ./install.sh --yes` |
| Apps could not be connected | Wait a few minutes and run `./install.sh` again |
| Jellyfin keeps restarting | It needs at least 2 GB free where your settings are |
| The dashboard says "Host validation failed" | Set `HOST` in `.env` to the address you type in the browser, then run `./install.sh` |
| "Permission denied" on media | The user in `PUID` must be able to write to `MEDIA_DIR` |
| Popcorn search doesn't work | Finish setting up Seerr first |
| A finished request is still on Popcorn | Seerr first has to see the title in Jellyfin. Check that both libraries are turned on in Seerr. |
| "No drive is mounted there" | Mount your external drive, then run `./install.sh` again |

## FAQ

**Do I need all the apps?**
No. Choose them in the installer, and run it again to change your mind. Only Popcorn needs another one: Seerr. Seerr itself needs a media server.

**Do I need Popcorn if I have Seerr?**
No. Seerr has user accounts and approvals. Popcorn is simpler, with no accounts, and sends its requests through Seerr.

**Does it work with media I already have?**
Yes. Put it in `movies/` and `tv/`, or choose the folder that already contains them. To let Radarr and Sonarr manage it too, import it there. They can rename files, so check their settings first.

**Can I use torrents?**
Not out of the box. You can connect your own torrent app, see [Using apps you already have](#using-apps-you-already-have).

**Can I use Plex instead of Jellyfin?**
Yes, if you already run it. Seerr works with Plex too, see [Using apps you already have](#using-apps-you-already-have). The installer itself only installs Jellyfin.

**Do I need a VPN?**
None is included. Use an encrypted (SSL) connection to your Usenet provider.

**Why does nothing download?**
Usually the provider or indexers are missing. Check SABnzbd for a working server, Prowlarr for a working indexer, and System > Status in Sonarr and Radarr for warnings.

**Can I change the quality or file size?**
Yes, with the quality profiles in Sonarr and Radarr. Smaller files are easier on a small machine.

**Can I change the dashboard?**
Yes. Edit the files in `homepage/` in your settings folder. The installer never overwrites your changes.

**Do the apps update themselves?**
No. Versions are fixed in each release, so nothing changes until you update.

**What happens after a restart or power cut?**
The apps start again by themselves. If your media is on an external drive, set it to mount at startup.

**Can I move it to another machine?**
Yes. Stop it, copy this folder, your settings folder and your media, then correct the folders and `HOST` in `.env` and run `./install.sh`. It checks for video hardware again, and it also works from a Pi to a PC.

## Testing

**On your own machine:** use a spare machine, or a virtual machine with 64-bit Linux, 4 GB of memory and 20 GB of disk. Install as usual, then run:

```sh
tests/stack-test.sh   # every app runs, answers and is connected. Changes nothing.
```

When you're done, wipe or delete it. This is the only way to try the setup screens, real video hardware and a real download.

**In your browser:** [open it in GitHub Codespaces](https://codespaces.new/JonathanHaas/jawn-stack), a temporary computer on your own GitHub account. Click **Create codespace**. Sonarr, Radarr, Prowlarr and SABnzbd are installed by themselves, which takes a few minutes.

1. Wait until the terminal says the installer is done.
2. Open the **Ports** tab next to it and click the globe beside an app.
3. When you're done, delete the codespace at [github.com/codespaces](https://github.com/codespaces). It uses your free monthly hours while it runs.

The apps have no logins at first, so keep the ports private, which is the default. It's for looking around, not for downloads.

**With GitHub's tests:** GitHub does it for free in a public copy of this repository. The workflow in `.github/workflows/test.yml` starts on every push to `main` and every pull request, or with the Run workflow button under Actions. It uses fresh arm64 and amd64 machines and needs no keys. A second workflow, `codespace.yml`, builds the Codespaces setup and checks its apps. The Codespace badge at the top shows its latest result.

| It checks | It can't check |
|---|---|
| A full install, answering the questions | Creating accounts and logins in each app |
| Every app starts, answers and is connected | A Usenet provider, indexers or a real download |
| A second install changes nothing, and apps can be switched off | Video hardware, external drives, Docker Desktop or a real Raspberry Pi |
| Popcorn's own tests, and no keys in the files | Installing Docker, which is already there |

## What's not included

Torrents, a VPN, remote access, backups, notifications and automatic video conversion.

## Open source

jawn-stack is open source under the [MIT License](LICENSE): use it, change it and share it, as long as you keep the license notice. It comes with no warranty.

The apps it installs are separate projects with their own licenses, all listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Please consider supporting them.

**To contribute,** open an issue to report a problem or suggest an idea. For a change, open a pull request that:

- does one thing and says why
- works on both arm64 and amd64
- contains no keys, addresses or other personal details
- passes the checks:

```sh
tests/secret-test.sh          # no keys or passwords in the files
tests/install-test.sh         # the installer's questions, with a stand-in for Docker
python3 tests/app-test.py     # Popcorn's API, uploads and page settings
node tests/page-test.mjs      # the page itself (Node 22+ and Chromium)
```

## Disclaimer

jawn-stack includes no media, indexers or Usenet access. You are responsible for how you use it: only download and share what you have the right to, and follow the law where you live and your providers' terms.
