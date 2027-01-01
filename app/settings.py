"""Popcorn's settings, from the environment, and the apps' keys, read from their own files."""
import configparser
import json
import os
import re
import xml.etree.ElementTree as ET
from pathlib import Path

APP = Path(__file__).resolve().parent
DATA = Path(os.environ.get("POPCORN_DATA", "/data"))
APPS = Path(os.environ.get("POPCORN_APPS", "/apps"))
PUBLIC = DATA / "public"

# Where the apps that jawn-stack installs find each other
INSIDE = {
    "sonarr": "http://sonarr:8989",
    "radarr": "http://radarr:7878",
    "prowlarr": "http://prowlarr:9696",
    "sabnzbd": "http://sabnzbd:8080",
    "seerr": "http://seerr:5055",
}


def on(name, default=""):
    return (os.environ.get(name, "").strip() or default).lower() in ("true", "yes", "1")


def installed(app):
    """Whether the user chose this app. Without a list, every app counts."""
    chosen = os.environ.get("APPS", "")
    return not chosen or app in chosen.split(",")


def own(app):
    """The address of an app the user already had, like SONARR_URL. Empty if jawn-stack runs the app itself."""
    value = os.environ.get(f"{app.upper()}_URL", "").strip().rstrip("/")
    return value if not installed(app) and re.fullmatch(r"https?://[A-Za-z0-9.:/_-]+", value) else ""


def available(app):
    return installed(app) or bool(own(app))


def address(app):
    return own(app) or INSIDE[app]


SHARE_UPLOADS = on("SHARE_UPLOADS")
ALLOW_DELETE = on("ALLOW_DELETE")
SEASONAL_THEMES = on("SEASONAL_THEMES", "true")
SHARE_DAYS = int(os.environ.get("SHARE_DAYS") or 10)
OMDB_API_KEY = os.environ.get("OMDB_API_KEY", "").strip()


class NotReady(Exception):
    """The app has not started yet, so it has no key."""


def key(app):
    """The app's API key. Read each time, so a changed key works right away."""
    if own(app):
        value = os.environ.get(f"{app.upper()}_KEY", "").strip()
        if not value:
            raise NotReady(f"{app} has no key in .env")
        return value
    try:
        if app == "sabnzbd":
            # sabnzbd.ini starts with lines outside any section
            ini = configparser.RawConfigParser(strict=False)
            ini.read_string("[top]\n" + (APPS / app / "sabnzbd.ini").read_text())
            value = ini.get("misc", "api_key").strip('"')
        elif app == "seerr":
            value = json.loads((APPS / app / "settings.json").read_text())["main"]["apiKey"]
        else:
            value = ET.parse(APPS / app / "config.xml").getroot().findtext("ApiKey")
    except (OSError, ValueError, LookupError, ET.ParseError, configparser.Error):
        value = None
    if not value:
        raise NotReady(f"{app} is not set up yet")
    return value
