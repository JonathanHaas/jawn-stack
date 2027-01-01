#!/usr/bin/env python3
"""Connect the apps to each other after their first start, so nobody has to copy keys around.

Safe to run again: it adds what is missing and leaves your own changes alone.
"""
import json
import os
import socket
import sys
import time
import urllib.error
from urllib.parse import urlparse

import settings
import web

WAIT = 240  # seconds for all the apps to start


def problem(e):
    """What went wrong, in the app's own words. Its full answer can repeat the key it was sent."""
    try:
        answer = json.loads(e.read())
        found = answer if isinstance(answer, list) else [answer]
        words = "; ".join(str(a.get("errorMessage") or a.get("message") or "") for a in found)[:300]
    except Exception:
        words = ""
    return f"{e} {words}".strip()


def wait_for(ready, end):
    while True:
        try:
            return ready()
        except Exception as e:
            if time.monotonic() > end:
                raise RuntimeError(f"does not answer: {problem(e)}")
            time.sleep(3)


def sab_address():
    """SABnzbd refuses names it doesn't know yet, but accepts plain addresses."""
    return settings.own("sabnzbd") or f"http://{socket.gethostbyname('sabnzbd')}:8080"


def set_up_sabnzbd():
    base = sab_address()
    config = web.sabnzbd("get_config", base)["config"]
    misc = config["misc"]
    names = misc.get("host_whitelist") or []
    names = names if isinstance(names, list) else [n.strip() for n in names.split(",") if n.strip()]
    wanted = {"host_whitelist": ",".join(dict.fromkeys([*names, "sabnzbd", os.environ["HOST"]]))}
    # Only replace the folders SABnzbd picked itself
    if misc.get("complete_dir", "") in ("", "Downloads/complete", "/config/Downloads/complete"):
        wanted.update(download_dir="/media/downloads/incomplete", complete_dir="/media/downloads/complete")
    for keyword, value in wanted.items():
        web.sabnzbd("set_config", base, section="misc", keyword=keyword, value=value)
    known = {c["name"] for c in config.get("categories", [])}
    for name in ("movies", "tv"):
        if name not in known or not next(c for c in config["categories"] if c["name"] == name).get("dir"):
            web.sabnzbd("set_config", base, section="categories", keyword=name, name=name, dir=name)
    print("  SABnzbd: folders and categories set")


def fill(schema, values):
    """Fill in the fields of a form the app describes itself."""
    for field in schema["fields"]:
        if field["name"] in values:
            field["value"] = values[field["name"]]
    return schema


def name_of(app):
    return ("SABnzbd" if app == "sabnzbd" else app.capitalize()) + (" (yours)" if settings.own(app) else "")


def seen_from(app, other):
    """The address at which one app reaches another. Your own apps can't use the names inside Docker."""
    if settings.own(other) or settings.installed(app):
        return settings.address(other)
    host = os.environ.get("HOST", "")
    if host in ("", "localhost") or host.startswith("127."):
        raise RuntimeError(f"your own {app.capitalize()} can't reach {name_of(other)} at localhost. Set HOST to this machine's network address.")
    return f"http://{host}:{os.environ[other.upper() + '_PORT']}"


def value_of(link, name):
    return next((f.get("value") for f in link["fields"] if f["name"] == name), None)


def join(app, path, kind, values, place, ours, **extra):
    """Add a link to another app, or correct one that was made here. Returns False if you made your own."""
    links = [link for link in web.app(app, path) if link["implementation"] == kind]

    def at(link):
        return tuple(value_of(link, name) for name in place)

    wanted = tuple(values[name] for name in place)
    same = next((link for link in links if at(link) == wanted), None)
    old = same or next((link for link in links if at(link) in ours), None)
    if old:
        # A key you typed in may be a new one. The app never shows the old one, so save it again.
        if not same or extra.pop("renew", False):
            web.app(app, f"{path}/{old['id']}", fill(old, values), method="PUT", timeout=60)
        return True
    if links:
        return False
    extra.pop("renew", None)
    link = fill(next(s for s in web.app(app, f"{path}/schema") if s["implementation"] == kind), values)
    link.update(extra)
    web.app(app, path, link, timeout=60)
    return True


def sab_fields(url):
    parts = urlparse(url)
    return {"host": parts.hostname, "port": parts.port or (443 if parts.scheme == "https" else 80),
            "useSsl": parts.scheme == "https", "urlBase": parts.path}


def share_folders(app, host, media):
    """Sonarr, Radarr and SABnzbd may know one folder by two names. Tell the app which, or say what to do."""
    page = f"{settings.own(app) or 'its page'}, Settings > Download Clients > Remote Path Mappings"
    if settings.own(app):
        remote, local = "/media/", f"{media}/"
    else:
        finished = (web.sabnzbd("fullstatus", skip_dashboard=1).get("status") or {}).get("completedir") or ""
        inside = os.path.relpath(finished, media) if media.startswith("/") and finished.startswith("/") else ".."
        if inside.startswith("..") or not os.path.isdir(os.path.join("/media", inside)):
            print(f"  {name_of(app)}: can't see where your SABnzbd saves ({finished or 'unknown'}). Let it save in your media folder, then run ./install.sh again.")
            return
        remote, local = f"{media}/", "/media/"
    if any(m["host"].lower() == host.lower() and m["remotePath"] == remote for m in web.app(app, "remotepathmapping")):
        return
    try:
        web.app(app, "remotepathmapping", {"host": host, "remotePath": remote, "localPath": local})
    except urllib.error.HTTPError as e:
        print(f"  {name_of(app)}: doesn't know the folder {local} ({problem(e)}). Add it at {page}: host {host}, remote path {remote}.")


def add_categories():
    """Your own SABnzbd only gets the categories that are missing."""
    known = {c["name"] for c in web.sabnzbd("get_config")["config"].get("categories", [])}
    for app, name in (("sonarr", "tv"), ("radarr", "movies")):
        if settings.installed(app) and name not in known:
            web.sabnzbd("set_config", section="categories", keyword=name, name=name, dir=name)
            print(f"  {name_of('sabnzbd')}: category {name} added")


def set_up_library(app, folder, category, field):
    if settings.installed(app):
        if folder not in [f["path"].rstrip("/") for f in web.app(app, "rootfolder")]:
            web.app(app, "rootfolder", {"path": folder})
        print(f"  {name_of(app)}: saves to {folder}")
    if not settings.available("sabnzbd"):
        if settings.installed(app):
            print(f"  {name_of(app)}: add your own download app in its settings")
        return
    if settings.own(app) and settings.own("sabnzbd"):
        return  # you connected these yourself
    fields = sab_fields(seen_from(app, "sabnzbd"))
    addresses = [settings.INSIDE["sabnzbd"], os.environ.get("SABNZBD_URL") or "http://none",
                 f"http://{os.environ.get('HOST')}:{os.environ.get('SABNZBD_PORT') or 80}"]
    ours = {(f["host"], f["port"]) for f in map(sab_fields, addresses)}
    if settings.own(app) and not any((value_of(c, "host"), value_of(c, "port")) in ours for c in web.app(app, "downloadclient")) \
            and web.app(app, "downloadclient"):
        print(f"  {name_of(app)}: already has a download app, so nothing was changed")
        return
    made = join(app, "downloadclient", "Sabnzbd", {**fields, "apiKey": settings.key("sabnzbd"), field: category},
                ("host", "port"), ours, renew=bool(settings.own("sabnzbd")), name="SABnzbd", enable=True)
    if not made:
        print(f"  {name_of(app)}: keeps the SABnzbd you set up in it")
        return
    print(f"  {name_of(app)}: downloads with {name_of('sabnzbd')}")
    if settings.own(app) or settings.own("sabnzbd"):
        share_folders(app, fields["host"], os.environ.get("MEDIA_HOST_DIR", "").rstrip("/"))


def link_prowlarr(app):
    """Let Prowlarr send its indexers to Sonarr or Radarr."""
    ours = {(settings.INSIDE[app],), ((os.environ.get(f"{app.upper()}_URL") or "").rstrip("/") or None,)} - {(None,)}
    made = join("prowlarr", "applications", app.capitalize(),
                {"prowlarrUrl": seen_from(app, "prowlarr"), "baseUrl": settings.address(app), "apiKey": settings.key(app)},
                ("baseUrl",), ours, renew=bool(settings.own(app)), name=app.capitalize(), syncLevel="fullSync")
    print("  Prowlarr: " + (f"sends its indexers to {name_of(app)}" if made else f"keeps the {app.capitalize()} you set up in it"))


def remove_old_links():
    """Take out links to apps that were switched off, or the other apps keep reporting errors about them."""
    sab = sab_fields(settings.INSIDE["sabnzbd"])
    links = [  # in which app, where, to which app, and what the link made here looks like
        ("prowlarr", "applications", "sonarr", {"baseUrl": settings.INSIDE["sonarr"]}),
        ("prowlarr", "applications", "radarr", {"baseUrl": settings.INSIDE["radarr"]}),
        ("sonarr", "downloadclient", "sabnzbd", {"host": sab["host"], "port": sab["port"]}),
        ("radarr", "downloadclient", "sabnzbd", {"host": sab["host"], "port": sab["port"]}),
    ]
    for app, path, other, values in links:
        if not settings.installed(app) or settings.available(other):
            continue
        for link in web.app(app, path):
            if all(value_of(link, name) == value for name, value in values.items()):
                web.app(app, f"{path}/{link['id']}", method="DELETE")
                print(f"  {name_of(app)}: link to {name_of(other)} removed, because that app is switched off")


def write_dashboard_keys():
    path = settings.DATA / "dashboard.env"
    lines = []
    for app in filter(settings.available, ("sonarr", "radarr", "prowlarr", "sabnzbd", "seerr")):
        try:
            lines.append(f"HOMEPAGE_VAR_{app.upper()}_KEY={settings.key(app)}")
        except settings.NotReady:
            print(f"  Dashboard: {app} has no key yet, run ./install.sh again later")
    with os.fdopen(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as f:
        f.write("\n".join(lines) + "\n")
    print("  Dashboard: keys filled in")


def main():
    end = time.monotonic() + WAIT  # shared, so several missing apps don't add up
    failed = 0

    def started(app):
        # Your own apps already run, so there is nothing to wait for
        return lambda: wait_for(lambda: web.app(app, "system/status"), 0 if settings.own(app) else end)

    steps = [  # name, the apps it needs, what to do
        *((app.capitalize(), (app,), started(app)) for app in ("sonarr", "radarr", "prowlarr")),
        ("SABnzbd", ("sabnzbd",), lambda: wait_for(lambda: web.sabnzbd("queue", sab_address()), 0 if settings.own("sabnzbd") else end)),
        ("Seerr", ("seerr",), lambda: wait_for(lambda: settings.key("seerr"), end)),
        ("SABnzbd", ("sabnzbd",), add_categories if settings.own("sabnzbd") else set_up_sabnzbd),
        ("Sonarr", ("sonarr",), lambda: set_up_library("sonarr", "/media/tv", "tv", "tvCategory")),
        ("Radarr", ("radarr",), lambda: set_up_library("radarr", "/media/movies", "movies", "movieCategory")),
        ("Prowlarr to Sonarr", ("prowlarr", "sonarr"), lambda: link_prowlarr("sonarr")),
        ("Prowlarr to Radarr", ("prowlarr", "radarr"), lambda: link_prowlarr("radarr")),
        ("Old links", (), remove_old_links),
        ("Dashboard", ("dashboard",), write_dashboard_keys),
    ]
    for name, needs, step in steps:
        if not all(map(settings.available, needs)):
            continue
        try:
            step()
        except Exception as e:
            failed += 1
            print(f"  {name}: FAILED: {problem(e)}")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
