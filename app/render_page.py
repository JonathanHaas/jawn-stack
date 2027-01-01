#!/usr/bin/env python3
"""Put the finished Popcorn page in /data/public: this season's title, your name and addresses."""
import json
import os
import re
import shutil
from datetime import datetime

import settings


def season(all_themes, today=None):
    """The first theme whose dates include today. Ranges may run past New Year."""
    now = today or datetime.now()
    day = [now.month, now.day]
    for name, theme in all_themes.items():
        if theme["range"]:
            start, end = theme["range"]
            if (start <= day <= end) if start <= end else (day >= start or day <= end):
                return name
    return "default"


def address(name, fallback=""):
    """A web address from the settings, or the fallback if it is missing or not a plain http(s) address."""
    value = os.environ.get(name, "").strip().rstrip("/")
    return value if re.fullmatch(r"https?://[A-Za-z0-9.:/_-]+", value) else fallback


def site_name():
    """The name from the settings. Only plain characters, so it is safe anywhere in the page."""
    name = os.environ.get("POPCORN_NAME", "").strip()
    return name if re.fullmatch(r"[\w .,!'-]{1,40}", name) else "Popcorn"


def themes():
    """All themes, or only the default one, with the site's name in the titles."""
    found = json.loads((settings.APP / "themes.json").read_text())
    if not settings.SEASONAL_THEMES:
        found = {"default": found["default"]}
    for theme in found.values():
        theme["title"] = theme["title"].replace("{name}", site_name())
    return found


def render(html, all_themes, title):
    port = (os.environ.get("JELLYFIN_PORT") or "8096") if settings.installed("jellyfin") else ""
    values = {
        "__THEMES__": json.dumps(all_themes, ensure_ascii=False).replace("</", "<\\/"),
        "__TITLE__": title,
        "__SITE_NAME__": site_name(),
        "__SITE_URL__": address("POPCORN_URL", f"http://localhost:{os.environ.get('POPCORN_PORT') or 8088}"),
        "__JELLYFIN_URL__": address("JELLYFIN_URL"),
        "__JELLYFIN_PORT__": port if port.isdigit() else "",
        "__ALLOW_DELETE__": "true" if settings.ALLOW_DELETE else "false",
    }
    for placeholder, value in values.items():
        html = html.replace(placeholder, value)
    return html


def main():
    source, target = settings.APP / "public", settings.PUBLIC
    target.mkdir(parents=True, exist_ok=True)
    shutil.copytree(source, target, dirs_exist_ok=True, ignore=shutil.ignore_patterns("index.html"))
    all_themes = themes()
    title = all_themes[season(all_themes)]["title"]
    temp = settings.DATA / ".index.html.tmp"
    temp.write_text(render((source / "index.html").read_text(), all_themes, title))
    os.chmod(temp, 0o644)
    os.replace(temp, target / "index.html")
    print(f"Page ready: {title}", flush=True)


if __name__ == "__main__":
    main()
