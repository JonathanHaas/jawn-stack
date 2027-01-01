#!/usr/bin/env python3
"""The API behind the Popcorn page: search and request titles, show downloads.

The page has no login, so everything here must be safe for a stranger to call. It can only be
reached through nginx (config/nginx/popcorn.conf). Keys stay here and are never sent out.
"""
import functools
import json
import os
import re
import sys
import threading
import time
import urllib.error
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

import settings
import shares_store
import web

PORT = 5401
PENDING_FILE = settings.DATA / "pending.json"
BODY_MAX = 16 * 1024
PENDING_MAX = 50
pending_lock = threading.Lock()
arrived_cache = (float("-inf"), set())


def whole_number(value):
    """Return value as an int if it is plain digits, else None. Safe to put in a URL."""
    text = str(value)
    return int(text) if re.fullmatch(r"[0-9]{1,9}", text) else None


def clean_pending(item):
    """Keep only the known fields of a pending request, checked. None if it isn't valid."""
    item_id = whole_number(item.get("id"))
    title = item.get("title")
    if not item_id or item.get("type") not in ("movie", "tv") or not isinstance(title, str) or not title.strip():
        return None
    year = str(item.get("year") or "")
    poster = str(item.get("posterPath") or "")
    label = str(item.get("seasonLabel") or "")
    out = {
        "id": item_id,
        "type": item["type"],
        "title": title.strip()[:200],
        "year": year if re.fullmatch(r"[0-9]{4}", year) else "",
        "posterPath": poster if re.fullmatch(r"/[A-Za-z0-9_-]{1,80}\.(jpg|jpeg|png|webp)", poster) else None,
    }
    if re.fullmatch(r"S[0-9]{2,4}|[0-9]{1,3} seasons", label):
        out["seasonLabel"] = label
    if isinstance(item.get("seasons"), list):
        out["seasons"] = [n for n in map(whole_number, item["seasons"][:100]) if n is not None]
    return out


def load_pending():
    try:
        return json.loads(PENDING_FILE.read_text())
    except (OSError, ValueError):
        return []


def save_pending(items):
    temp = PENDING_FILE.with_suffix(".tmp")
    temp.write_text(json.dumps(items))
    os.replace(temp, PENDING_FILE)


# --- What the page can ask for. Each returns (status, answer). ---

def bad(message, status=400):
    return status, {"ok": False, "error": message}


def health(query):
    return 200, {"ok": True}


def arrived():
    """(type, id) of titles whose newest request is complete or declined in Seerr. Asks at most once a minute."""
    global arrived_cache
    when, done = arrived_cache
    if time.monotonic() - when > 60:
        arrived_cache = (time.monotonic(), done)  # first, so a Seerr that doesn't answer isn't asked each time
        newest = {}
        for r in web.app("seerr", "request", take=100).get("results") or []:  # newest first
            media = r.get("media") or {}
            # Request: 3 = declined, 5 = completed. Title: 5 = available.
            newest.setdefault((r.get("type"), media.get("tmdbId")), r.get("status") in (3, 5) or media.get("status") == 5)
        done = {title for title, complete in newest.items() if complete}
        arrived_cache = (time.monotonic(), done)
    return done


def pending(query):
    try:
        done = arrived()
    except Exception as e:
        print(f"finished requests: {type(e).__name__}", flush=True)
        done = set()
    with pending_lock:
        items = load_pending()
        waiting = [p for p in items if (p["type"], p["id"]) not in done]
        if len(waiting) < len(items):
            save_pending(waiting)
    return 200, waiting


def search(query):
    text = query.get("q", "").strip()[:200]
    if not text:
        return bad("missing q")
    results = []
    for r in web.app("seerr", "search", query=text).get("results") or []:
        if r.get("adult") or r.get("mediaType") not in ("movie", "tv"):
            continue
        results.append({
            "id": r.get("id"),
            "mediaType": r["mediaType"],
            "title": r.get("title") or r.get("name", ""),
            "year": (r.get("releaseDate") or r.get("firstAirDate") or "")[:4],
            "overview": (r.get("overview") or "")[:200],
            "posterPath": r.get("posterPath"),
            "status": (r.get("mediaInfo") or {}).get("status", 0),
        })
    return 200, {"ok": True, "results": results[:8]}


@functools.lru_cache(maxsize=1000)
def omdb(imdb_id):
    """Remembered, because a free key only allows 1,000 questions a day. Failures are not."""
    answer = web.fetch(f"https://www.omdbapi.com/?i={imdb_id}&apikey={settings.OMDB_API_KEY}")
    return [(r.get("Source"), r.get("Value", "")) for r in answer.get("Ratings") or []]


def outside_scores(imdb_id):
    """Rotten Tomatoes, Metacritic and IMDb scores from OMDb, if there is a key."""
    scores = {"rtScore": None, "metacriticScore": None, "imdbScore": None}
    if not settings.OMDB_API_KEY or not re.fullmatch(r"tt[0-9]{1,12}", str(imdb_id or "")):
        return scores
    names = {"Rotten Tomatoes": "rtScore", "Metacritic": "metacriticScore", "Internet Movie Database": "imdbScore"}
    try:
        for source, value in omdb(imdb_id):
            if source in names:
                scores[names[source]] = value.split("/")[0]
    except Exception:
        pass  # scores are extra: show the title without them
    return scores


def details(query):
    tmdb_id = whole_number(query.get("id", ""))
    if not tmdb_id:
        return bad("missing id")
    d = web.app("seerr", f"{'movie' if query.get('type', 'movie') == 'movie' else 'tv'}/{tmdb_id}")
    keep = ("voteAverage", "voteCount", "imdbId", "runtime", "tagline", "backdropPath", "overview")
    genres = [g["name"] for g in d.get("genres") or [] if g.get("name")]
    return 200, {"ok": True, **{k: d.get(k) for k in keep}, "genres": genres[:3], **outside_scores(d.get("imdbId"))}


def seasons(query):
    tmdb_id = whole_number(query.get("id", ""))
    if not tmdb_id:
        return bad("missing id")
    found = web.app("seerr", f"tv/{tmdb_id}").get("seasons") or []
    return 200, {"ok": True, "seasons": [
        {"number": s["seasonNumber"], "name": s.get("name") or f"Season {s['seasonNumber']}", "episodeCount": s.get("episodeCount", 0)}
        for s in found if s.get("seasonNumber")]}


def episodes(query):
    tmdb_id, season = whole_number(query.get("id", "")), whole_number(query.get("season", ""))
    if not tmdb_id or season is None:
        return bad("missing id or season")
    found = web.app("seerr", f"tv/{tmdb_id}/season/{season}").get("episodes") or []
    return 200, {"ok": True, "episodes": [
        {"number": e["episodeNumber"], "name": e.get("name") or f"Episode {e['episodeNumber']}", "airDate": (e.get("airDate") or "")[:10]}
        for e in found if e.get("episodeNumber")]}


def tv_activity():
    """Episodes on their way, and shared episodes that arrived recently."""
    waiting = []
    for r in web.app("sonarr", "queue", pageSize=20, includeSeries="true", includeEpisode="true").get("records", []):
        episode, size = r.get("episode") or {}, r.get("size") or 0
        waiting.append({
            "show": (r.get("series") or {}).get("title", "?"),
            "season": episode.get("seasonNumber", 0),
            "episode": episode.get("episodeNumber", 0),
            "pct": round((1 - r.get("sizeleft", 0) / size) * 100) if size else 0,
            "eta": r.get("timeleft", "?"),
            "status": r.get("status", "?"),
        })
    shared = [s for s in shares_store.load()["shares"] if s.get("media_type") == "tv" and s.get("gofile_link")]
    shared.sort(key=lambda s: s.get("created", ""), reverse=True)
    recent = [{"show": s["title"], "season": s["season"], "episode": s["episode"],
               "date": s.get("created", "")[:10], "gofile_link": s["gofile_link"]} for s in shared[:10]]
    return waiting, recent


def downloads(query):
    waiting, history = {}, {}
    if settings.available("sabnzbd"):
        waiting = web.sabnzbd("queue").get("queue", {})
        history = web.sabnzbd("history", limit=8).get("history", {})
    is_tv = re.compile(r"\.S\d{2}(?:E\d+)?[._]", re.I)
    try:
        tv_queue, tv_recent = tv_activity() if settings.available("sonarr") else ([], [])
    except Exception as e:
        print(f"tv activity: {e}", flush=True)
        tv_queue, tv_recent = [], []
    return 200, {
        "ok": True,
        "speed": waiting.get("kbpersec", "0"),
        "paused": waiting.get("paused", False),
        "active": [{"name": s.get("filename", "?"), "pct": int(float(s.get("percentage") or 0)), "eta": s.get("timeleft", "?"),
                    "size": s.get("size", "?"), "status": s.get("status", "?")} for s in waiting.get("slots", [])],
        "recent": [{"name": s.get("name", "?"), "status": s.get("status", "?"), "size": s.get("size", "?")}
                   for s in history.get("slots", []) if not is_tv.search(s.get("name", ""))],
        "tv_queue": tv_queue,
        "tv_recent": tv_recent,
    }


def add_pending(body):
    item = clean_pending(body)
    if not item:
        return bad("bad request")
    with pending_lock:
        others = [p for p in load_pending() if (p.get("type"), p.get("id")) != (item["type"], item["id"])]
        save_pending([{**item, "requestedAt": int(time.time())}, *others][:PENDING_MAX])
    return 200, {"ok": True}


def remove_pending(query):
    item_id = whole_number(query.get("id", ""))
    if not item_id:
        return bad("missing id")
    with pending_lock:
        save_pending([p for p in load_pending() if p.get("id") != item_id])
    return 200, {"ok": True}


def request(body):
    media_id, media_type = whole_number(body.get("mediaId")), body.get("mediaType", "movie")
    if not media_id or media_type not in ("movie", "tv"):
        return bad("bad mediaId or mediaType")
    if web.app("seerr", f"{media_type}/{media_id}").get("adult"):
        return bad("adult content not allowed", 403)
    ask = {"mediaType": media_type, "mediaId": media_id}
    if media_type == "tv":
        wanted = body.get("seasons")
        wanted = [n for n in map(whole_number, wanted[:100]) if n is not None] if isinstance(wanted, list) else []
        ask["seasons"] = wanted or "all"
    try:
        web.app("seerr", "request", ask)
    except urllib.error.HTTPError as e:
        if e.code == 409:
            return bad("already requested", 409)
        raise
    global arrived_cache
    arrived_cache = (float("-inf"), set())  # a new request may ask for more of an old title
    return 200, {"ok": True}


def delete_share(body):
    """Delete a shared title and its file, through Radarr or Sonarr. Off unless ALLOW_DELETE=true."""
    if not settings.ALLOW_DELETE:
        return bad("deleting is turned off", 403)
    name = next((n for n in ("radarr_movie_id", "sonarr_history_id") if whole_number(body.get(n))), None)
    if not name:
        return bad("missing id")
    # The numbers on the page belong to the app jawn-stack installed. In your own app they'd be other titles.
    if not settings.installed(name.split("_")[0]):
        return bad("not found", 404)
    wanted = whole_number(body[name])
    share = next((s for s in shares_store.load()["shares"] if s.get(name) == wanted and s.get("filepath")), None)
    if not share:
        return bad("not found", 404)
    # Delete the file first: if that fails, the title stays on the page
    if name == "radarr_movie_id":
        try:
            web.app("radarr", f"movie/{wanted}", method="DELETE", deleteFiles="true")
        except urllib.error.HTTPError as e:
            if e.code != 404:  # already gone from Radarr
                raise
    else:
        files = web.app("sonarr", "episodefile", seriesId=share["sonarr_series_id"])
        for f in files:
            if f.get("path") == share["filepath"]:
                web.app("sonarr", f"episodefile/{f['id']}", method="DELETE")

    def remove(data):
        data["shares"] = [s for s in data["shares"] if s.get(name) != wanted]
        data["shares"].append(shares_store.marker(share))

    shares_store.update(remove)
    return 200, {"ok": True}


GET = {
    "/arr-control/health": health,
    "/arr-control/pending": pending,
    "/arr-control/downloads": downloads,
    "/arr-control/seerr/search": search,
    "/arr-control/seerr/details": details,
    "/arr-control/seerr/seasons": seasons,
    "/arr-control/seerr/episodes": episodes,
}
POST = {
    "/arr-control/pending": add_pending,
    "/arr-control/seerr/request": request,
    "/arr-control/shares/delete": delete_share,
}
DELETE = {"/arr-control/pending": remove_pending}


class Handler(BaseHTTPRequestHandler):
    timeout = 30  # seconds a visitor may take to send something

    def answer(self, action, argument):
        try:
            status, payload = action(argument)
        except settings.NotReady as e:
            status, payload = bad(str(e), 503)
        except Exception as e:
            # Details go to the log, not to the visitor
            print(f"{self.path.split('?')[0]}: {type(e).__name__}: {getattr(e, 'code', '') or getattr(e, 'reason', e)}", flush=True)
            status, payload = bad("the app behind this did not answer", 502)
        self.reply(status, payload)

    def reply(self, status, payload):
        body = json.dumps(payload).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def handle_query(self, actions):
        url = urlparse(self.path)
        if url.path not in actions:
            return self.reply(*bad("not found", 404))
        self.answer(actions[url.path], {k: v[0] for k, v in parse_qs(url.query).items()})

    def do_GET(self):
        self.handle_query(GET)

    def do_DELETE(self):
        self.handle_query(DELETE)

    def do_POST(self):
        action = POST.get(urlparse(self.path).path)
        length = whole_number(self.headers.get("Content-Length", ""))
        self.close_connection = True
        if not action:
            return self.reply(*bad("not found", 404))
        # Other websites can't send this type without asking first, so they can't use a visitor's browser
        if self.headers.get_content_type() != "application/json":
            return self.reply(*bad("send JSON", 415))
        if length is None or length > BODY_MAX:
            return self.reply(*bad("bad request size", 413 if length else 400))
        try:
            body = json.loads(self.rfile.read(length))
        except ValueError:
            body = None
        if not isinstance(body, dict):
            return self.reply(*bad("bad json"))
        self.answer(action, body)

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    shares_store.PUBLIC.mkdir(parents=True, exist_ok=True)
    shares_store.create()
    print(f"Popcorn API ready on port {PORT}", flush=True)
    try:
        ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
    except KeyboardInterrupt:
        sys.exit(0)
