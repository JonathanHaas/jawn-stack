# Changelog

## Unreleased

- Try it in GitHub Codespaces: a button in the README opens a temporary computer that installs Sonarr, Radarr, Prowlarr and SABnzbd by itself.
- GitHub builds that Codespaces setup on every push to `main`, and a badge in the README shows if it works.

## 1.1.0 (2026-12-31)

- Installer: choose which apps to install, and say if you already have a media server or download app.
- Installer: pick a drive from a list with free space. Drives that can't be used are named, with the reason.
- Installer: pick the settings folder from a list too. It has to be separate from your media, because settings hold keys.
- Installer: refuses an address or time zone that can't be one, like `yes`, and suggests the address of a Jellyfin it finds.
- Installer: connects a Sonarr, Radarr or SABnzbd you already have. It asks for the address and key, says where to find the key, and checks it. Jellyfin only needs its address.
- Installer: ends with links to the pages for your Usenet provider and indexers.
- Installer: keys stay hidden while you type them.
- Installer: says which apps need a download app connected by hand if you don't have SABnzbd.
- Installer: a summary of every choice to accept, change or cancel before anything is installed.
- Installer: run it again to change your apps or answers. Apps you switch off are stopped and keep their settings, and the other apps forget them.
- Installer: suggests a free port if one is taken, and only checks the ports of apps you chose.
- Docker first: the README covers any system with Docker Compose, and `.env.example` works as it is, without the installer.
- README: which keys you need, and how to get a free OMDb key.
- `APPS="..."` chooses apps with `--yes`. Installs from 1.0.x keep the apps they have.
- Security: if an app refuses a setting during setup, only its message is shown. Its full answer could repeat a key.
- Security: changing your answers doesn't show your saved OMDb key.
- Popcorn: declined requests leave the page, and asking for a title twice says so.
- Popcorn: remembers movie scores, because a free OMDb key only allows 1,000 questions a day.
- Popcorn: stays quick while Seerr doesn't answer, and a movie and a show with the same TMDB number no longer replace each other.
- New test for the installer's questions, which needs no Docker.
- Fixed: finished requests now leave Popcorn. Before, they stayed listed as waiting.
- Fixed: with uploads on, an expired title could be uploaded a second time.
- Fixed: one app that fails to start no longer stops the others from being connected.
- Installer: asks for Popcorn's name, web address and options, and for another port if one is taken.
- Installer: refuses to run as root, which left settings only root could read. Only `.env` decides the settings on later runs.
- Video hardware is optional: it is used only if found, and `VIDEO_HARDWARE=off` turns it off.
- New: GitHub tests a full install on fresh arm64 and amd64 machines, and the README covers home and cloud use.
- App logs are limited, so they can't fill the drive.
- Popcorn's name is a setting (`POPCORN_NAME`), and `SEASONAL_THEMES=false` turns off the holiday looks.
- Popcorn's themes are kept in one file, and one share image fits every name.
- Popcorn has a plain look and a neutral share image.

## 1.0.0 (2026-12-31)

- Rebuilt around Docker. The same installer works on a 64-bit Raspberry Pi and a regular Linux PC.
- Fixed app versions, so every install of a release is the same.
- Apps connect to each other automatically.
- New: Popcorn, Seerr and the Homepage dashboard.
- New: MIT license, privacy and secrets notes.
- Removed: Transmission, Homer, lighttpd and the Go setup wizard.
