#!/usr/bin/env python3
"""Upload new downloads to gofile.io and list them on Popcorn. Runs only if SHARE_UPLOADS=true.

gofile.io is a public file host: anyone with a link can download the file.
"""
import json
import os
import subprocess
from datetime import datetime, timedelta, timezone

import settings
import shares_store
import web

IMPORTED = "downloadFolderImported"


def upload(path):
    servers = web.fetch("https://api.gofile.io/servers")["data"]["servers"]
    name = os.path.basename(path).replace("\\", "_").replace('"', "'")
    # Allow for 1 MB/s, so big files have time to finish
    timeout = max(7200, os.path.getsize(path) // 1_000_000)
    with open(path, "rb") as f:
        result = subprocess.run(
            ["curl", "-sS", "-F", f'file=@-;filename="{name}"', f"https://{servers[0]['name']}.gofile.io/contents/uploadfile"],
            stdin=f, capture_output=True, text=True, timeout=timeout)
    if result.returncode:
        raise RuntimeError(result.stderr.strip())
    answer = json.loads(result.stdout)
    if answer.get("status") != "ok":
        raise RuntimeError(f"gofile said {answer.get('status')}")
    return answer["data"]["downloadPage"]


def new_imports(app, since, **params):
    """Files the app imported since sharing was turned on, newest first."""
    history = web.app(app, "history", pageSize=200, sortKey="date", sortDirection="descending", **params)
    for record in history.get("records", []):
        path = (record.get("data") or {}).get("importedPath")
        when = datetime.fromisoformat(record["date"].replace("Z", "+00:00"))
        if record.get("eventType") == IMPORTED and when >= since and path and os.path.exists(path):
            yield record, path


def movie_entry(record):
    movie = record.get("movie") or {}
    poster = next((i.get("remoteUrl") for i in movie.get("images", []) if i.get("coverType") == "poster"), None)
    return {
        "radarr_history_id": record["id"], "radarr_movie_id": record["movieId"],
        "title": movie.get("title", "Unknown"), "year": movie.get("year", ""),
        "tmdbId": movie.get("tmdbId"), "posterPath": poster,
    }


def episode_entry(record):
    series, episode = record.get("series") or {}, record.get("episode") or {}
    poster = next((i.get("remoteUrl") for i in series.get("images", []) if i.get("coverType") == "poster"), None)
    return {
        "sonarr_history_id": record["id"], "sonarr_series_id": record.get("seriesId"),
        "sonarr_episode_id": record.get("episodeId"), "media_type": "tv",
        "title": series.get("title", "Unknown"), "season": episode.get("seasonNumber", 0),
        "episode": episode.get("episodeNumber", 0), "episode_title": episode.get("title", ""),
        "episode_overview": episode.get("overview", ""), "posterPath": poster,
    }


def share(entry, path):
    size = os.path.getsize(path)
    print(f"Uploading {entry['title']} ({size / 1e9:.1f} GB)...", flush=True)
    link = upload(path)
    now = datetime.now(timezone.utc)
    added = shares_store.add_share({
        **entry, "gofile_link": link, "filepath": path, "size_bytes": size,
        "size_human": f"{size / 1e9:.1f}G" if size >= 1e9 else f"{size / 1e6:.0f}M",
        "created": now.isoformat(), "expires": (now + timedelta(days=settings.SHARE_DAYS)).isoformat(),
    })
    print("  Shared." if added else "  Deleted while uploading, not shared.", flush=True)


def trim(data):
    """Take titles that expired over 30 days ago off the page. Their markers stay."""
    cutoff = datetime.now(timezone.utc) - timedelta(days=30)
    data["shares"] = [shares_store.marker(s) if datetime.fromisoformat(s["expires"]) < cutoff else s for s in data["shares"]]


def main():
    shares_store.update(trim)
    data = shares_store.load()
    since = datetime.fromisoformat(data["sync_since"])
    jobs = [
        ("radarr", "radarr_movie_id", "movieId", movie_entry, {"includeMovie": "true"}),
        ("sonarr", "sonarr_history_id", "id", episode_entry, {"includeSeries": "true", "includeEpisode": "true"}),
    ]
    for app, name, field, entry, params in jobs:
        if not settings.installed(app):
            continue
        known = {s.get(name) for s in data["shares"]}
        try:
            found = list(new_imports(app, since, **params))
        except Exception as e:
            print(f"{app}: {e}", flush=True)
            continue
        for record, path in found:
            if record[field] in known:
                continue
            known.add(record[field])
            try:
                share(entry(record), path)
            except Exception as e:
                print(f"  Upload failed, will try again next time: {e}", flush=True)


if __name__ == "__main__":
    main()
