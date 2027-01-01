#!/usr/bin/env python3
"""Checks Popcorn's API, uploads and page settings with made-up data. Touches nothing real."""
import io
import json
import multiprocessing as mp
import os
import shutil
import sys
import tempfile
import threading
import urllib.error
import urllib.request
from datetime import datetime, timezone
from http.server import ThreadingHTTPServer
from pathlib import Path

home = Path(tempfile.mkdtemp(prefix="jawn-test-"))
os.environ.update(POPCORN_DATA=str(home / "data"), POPCORN_APPS=str(home / "apps"), POPCORN_URL="https://example.com/", JELLYFIN_URL='http://x"><script>')
sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "app"))
import api
import connect
import render_page
import settings
import shares_store
import sync
import web

failed = 0


def check(name, ok, detail=""):
    global failed
    failed += not ok
    print(("  ok   " if ok else " FAIL  ") + name + ("" if ok else f" -> {detail}"))


print("Keys")
for app, text in {"sonarr/config.xml": "<Config><ApiKey>k1</ApiKey></Config>", "sabnzbd/sabnzbd.ini": "__version__ = 19\n[misc]\napi_key = k2\nx = 50%\n[servers]\n", "seerr/settings.json": '{"main": {"apiKey": "k3"}}'}.items():
    (home / "apps" / app).parent.mkdir(parents=True)
    (home / "apps" / app).write_text(text)
check("keys are read from each app's own file", [settings.key(a) for a in ("sonarr", "sabnzbd", "seerr")] == ["k1", "k2", "k3"])
try:
    settings.key("radarr")
    check("an app without a key is reported", False)
except settings.NotReady:
    check("an app without a key is reported", True)
check("without a list of apps, every app counts", settings.installed("sonarr"))
os.environ["APPS"] = "seerr,popcorn"
empty = api.downloads({})[1]
check("without SABnzbd and Sonarr, downloads are empty instead of an error", empty["active"] == [] and empty["tv_queue"] == [])
del os.environ["APPS"]

print("Page")
render_page.main()
page = (settings.PUBLIC / "index.html").read_text()
check("no placeholders are left", "__" not in page.replace("__pwned", ""), [l for l in page.splitlines() if "__" in l][:2])
check("your address is in the preview tags", 'property="og:url" content="https://example.com/"' in page)
check("a bad address is ignored", "x\"><script>" not in page and "const JELLYFIN = '' ||" in page)
check("the delete button is off", "const CAN_DELETE = 'false' === 'true'" in page)
themes = render_page.themes()
days = {(10, 15): "halloween", (11, 15): "thanksgiving", (12, 15): "hanukkah", (12, 31): "newyears", (1, 2): "newyears", (1, 5): "christmas", (6, 1): "default"}
found = {d: render_page.season(themes, datetime(2027, *d)) for d in days}
check("each date gets its season", found == days, found)
check("the share image is there", (settings.PUBLIC / "share-image.png").exists() and "https://example.com/share-image.png" in page)
check("the standard name is Popcorn", themes["default"]["title"] == "Popcorn" and themes["halloween"]["title"] == "Ghoulish Popcorn")
os.environ["POPCORN_NAME"] = "Sam's Café"
settings.SEASONAL_THEMES = False
render_page.main()
plain = (settings.PUBLIC / "index.html").read_text()
check("your own name is used, without holidays", "<title>Sam's Café</title>" in plain and "halloween" not in json.dumps(render_page.themes()) and "{name}" not in plain)
os.environ["POPCORN_NAME"] = '"><script>alert(1)</script>'
check("a name with code in it is ignored", render_page.site_name() == "Popcorn")

root = Path(__file__).resolve().parent.parent
check("the version is the same everywhere", f"image: jawn-stack-popcorn:{(root / 'VERSION').read_text().strip()}\n" in (root / "compose.yml").read_text())

print("API")
asked = []
seerr_requests = []


def fake_app(name, path, data=None, method=None, timeout=10, **params):
    asked.append((name, path, data, method))
    if path == "search":
        return {"results": [{"id": 1, "mediaType": "movie", "title": "Film", "releaseDate": "2001-01-01"}, {"id": 2, "mediaType": "movie", "adult": True}, {"id": 3, "mediaType": "person"}]}
    if path == "request" and data is None:
        return {"results": seerr_requests}
    if path == "request" and data["mediaId"] == 409:
        raise urllib.error.HTTPError("http://seerr", 409, "Conflict", {}, io.BytesIO(b"{}"))
    if path == "movie/66":
        return {"adult": True}
    if path == "movie/500":
        raise urllib.error.URLError("secret-address")
    return {}


web.app = fake_app
shares_store.create()
server = ThreadingHTTPServer(("127.0.0.1", 0), api.Handler)
threading.Thread(target=server.serve_forever, daemon=True).start()


def call(path, body=None, method=None, kind="application/json"):
    data = body if isinstance(body, (bytes, type(None))) else json.dumps(body).encode()
    request = urllib.request.Request(f"http://127.0.0.1:{server.server_port}/arr-control/{path}", data=data, method=method, headers={"Content-Type": kind} if data else {})
    try:
        with urllib.request.urlopen(request, timeout=5) as r:
            return r.status, json.load(r)
    except urllib.error.HTTPError as e:
        return e.code, json.load(e)


check("search hides adult titles and people", [r["id"] for r in call("seerr/search?q=x")[1]["results"]] == [1])
check("a request is passed on", call("seerr/request", {"mediaId": 5, "mediaType": "movie"})[0] == 200 and asked[-1][1:3] == ("request", {"mediaType": "movie", "mediaId": 5}))
check("TV seasons are checked", call("seerr/request", {"mediaId": 5, "mediaType": "tv", "seasons": [1, "x", 2]})[0] == 200 and asked[-1][2]["seasons"] == [1, 2])
check("a title that was already requested says so", call("seerr/request", {"mediaId": 409})[0] == 409)
check("adult titles can't be requested", call("seerr/request", {"mediaId": 66})[0] == 403)
check("bad ids are refused", [call("seerr/request", {"mediaId": "1/../x"})[0], call("seerr/details?id=1/x")[0]] == [400, 400])
check("errors don't reveal details", "secret" not in json.dumps(call("seerr/details?id=500")[1]))
check("other websites can't post", call("seerr/request", b"{}", kind="text/plain")[0] == 415)
check("huge requests are refused", call("pending", b"x" * 20000)[0] == 413)
check("unknown addresses are refused", [call("restart/sonarr")[0], call("status")[0]] == [404, 404])
call("pending", {"id": 7, "type": "movie", "title": "Wait", "posterPath": "https://evil/x.jpg"})
check("pending requests are cleaned", call("pending")[1][0]["posterPath"] is None)
call("pending?id=7", method="DELETE")
check("pending requests can be removed", call("pending")[1] == [])
for i, kind in ((1, "movie"), (2, "movie"), (3, "tv"), (4, "tv")):
    call("pending", {"id": i, "type": kind, "title": "T"})
# Newest first. Title 3 has an old complete request and a new one that is still waiting.
seerr_requests[:] = [{"type": t, "status": s, "media": {"tmdbId": i, "status": m}} for t, i, s, m in
                     (("tv", 3, 2, 4), ("movie", 1, 5, 5), ("tv", 4, 5, 4), ("tv", 3, 5, 4), ("tv", 2, 5, 5))]
api.arrived_cache = (float("-inf"), set())
check("finished requests leave the page, others stay", sorted(p["id"] for p in call("pending")[1]) == [2, 3], call("pending"))

seerr_requests[:] = [{"type": "tv", "status": 3, "media": {"tmdbId": 3, "status": 1}}]
api.arrived_cache = (float("-inf"), set())
check("declined requests leave the page too", [p["id"] for p in call("pending")[1]] == [2])
call("pending", {"id": 2, "type": "tv", "title": "Show with the same number"})
check("a movie and a show with the same number both stay", sorted(p["type"] for p in call("pending")[1]) == ["movie", "tv"])
seerr_requests[:] = [None]  # makes the check fail
api.arrived_cache = (float("-inf"), set())
call("pending"), call("pending")
before = len(asked)
call("pending")
check("a failing Seerr is not asked again each time", len(asked) == before)

print("Scores and setup")
settings.OMDB_API_KEY, real_fetch, fetched = "made-up", web.fetch, []
web.fetch = lambda url, **k: fetched.append(url) or {"Ratings": [{"Source": "Rotten Tomatoes", "Value": "91%"}, {"Source": "Internet Movie Database", "Value": "8.1/10"}]}
scores = [api.outside_scores("tt1"), api.outside_scores("tt1")]
check("scores are read, and asked only once", scores[0] == scores[1] == {"rtScore": "91%", "metacriticScore": None, "imdbScore": "8.1"} and len(fetched) == 1, scores)
settings.OMDB_API_KEY, web.fetch = "", real_fetch
refused = urllib.error.HTTPError("http://radarr", 400, "Bad Request", {}, io.BytesIO(b'[{"errorMessage": "Key is wrong", "attemptedValue": "hidden-key"}]'))
shown = connect.problem(refused)
check("setup errors never repeat a key", "Key is wrong" in shown and "hidden-key" not in shown, shown)

print("Your own apps")


class Apps:
    """Stand-ins for the apps: they remember the links that are made in them."""

    def __init__(self):
        self.saved, self.writes = {}, 0

    def app(self, name, path, data=None, method=None, timeout=10, **params):
        path, _, number = path.partition("/")
        links = self.saved.setdefault((name, path), [])
        if number == "schema":
            fields = ["host", "port", "useSsl", "urlBase", "apiKey", "tvCategory", "movieCategory", "prowlarrUrl", "baseUrl"]
            return [{"implementation": kind, "fields": [{"name": f} for f in fields]} for kind in ("Sabnzbd", "Sonarr", "Radarr")]
        if data is None and method is None:
            return json.loads(json.dumps(links))
        self.writes += 1
        if method == "DELETE":
            links[:] = [link for link in links if link["id"] != int(number)]
        elif method == "PUT":
            links[int(number)] = data
        else:
            links.append({**data, "id": len(links)})

    def sabnzbd(self, mode, base=None, **params):
        if mode == "set_config":
            self.saved.setdefault("categories", []).append(params["name"])
        return {"config": {"categories": [{"name": "tv"}]}, "status": {"completedir": "/srv/films/done"}}

    def links(self, app, path, *names):
        return [tuple(connect.value_of(link, n) for n in names) for link in self.saved.get((app, path), [])]


def connected(apps, env, before=None):
    """What connect.py does for these chosen apps and settings."""
    fake = before or Apps()
    web.app, web.sabnzbd = fake.app, fake.sabnzbd
    os.environ.update({"APPS": apps, "HOST": "192.168.1.20", "SABNZBD_PORT": "8090", "PROWLARR_PORT": "9696", "MEDIA_HOST_DIR": "/srv/films", **env})
    try:
        if settings.own("sabnzbd"):
            connect.add_categories()
        for app, folder, kind, field in (("sonarr", "/media/tv", "tv", "tvCategory"), ("radarr", "/media/movies", "movies", "movieCategory")):
            if settings.available(app):
                connect.set_up_library(app, folder, kind, field)
                if settings.installed("prowlarr"):
                    connect.link_prowlarr(app)
        connect.remove_old_links()
    finally:
        for name in ("APPS", *env):
            del os.environ[name]
    return fake


real = web.app, web.sabnzbd, os.path.isdir
os.path.isdir = lambda path: path == "/media/done" or real[2](path)
(home / "apps/radarr").mkdir()
(home / "apps/radarr/config.xml").write_text("<Config><ApiKey>k4</ApiKey></Config>")
my_sonarr = {"SONARR_URL": "http://10.0.0.5:8989", "SONARR_KEY": "mine1"}
my_sab = {"SABNZBD_URL": "https://10.0.0.6/sab/", "SABNZBD_KEY": "mine2"}

fake = connected("sonarr,radarr,prowlarr,sabnzbd", {})
check("installed apps use their names inside Docker", fake.links("sonarr", "downloadclient", "host", "port", "apiKey") == [("sabnzbd", 8080, "k2")]
      and fake.links("prowlarr", "applications", "baseUrl", "prowlarrUrl") == [("http://sonarr:8989", "http://prowlarr:9696"), ("http://radarr:7878", "http://prowlarr:9696")])
before = fake.writes
connected("sonarr,radarr,prowlarr,sabnzbd", {}, fake)
check("connecting again changes nothing", fake.writes == before)
connected("radarr,prowlarr,sabnzbd", my_sonarr, fake)
check("switching to your own Sonarr corrects the link instead of adding one", fake.links("prowlarr", "applications", "baseUrl", "apiKey")[0] == ("http://10.0.0.5:8989", "mine1") and len(fake.links("prowlarr", "applications")) == 2)

fake = connected("sonarr,radarr,prowlarr,sabnzbd", {})
fake.saved[("prowlarr", "applications")].append({"id": 9, "implementation": "Sonarr", "fields": [{"name": "baseUrl", "value": "http://10.0.0.9:8989"}]})
connected("radarr,prowlarr", {}, fake)
check("links to apps that are switched off are removed, your own stay", fake.links("prowlarr", "applications", "baseUrl") == [("http://radarr:7878",), ("http://10.0.0.9:8989",)] and not fake.links("radarr", "downloadclient"))

fake = connected("radarr,prowlarr,sabnzbd", my_sonarr)
check("your own Sonarr gets this machine's address", fake.links("sonarr", "downloadclient", "host", "port") == [("192.168.1.20", 8090)] and ("http://10.0.0.5:8989", "http://192.168.1.20:9696") in fake.links("prowlarr", "applications", "baseUrl", "prowlarrUrl"))
check("its folders stay as they are", not fake.saved.get(("sonarr", "rootfolder")) and fake.saved[("radarr", "rootfolder")][0]["path"] == "/media/movies")
check("it learns where the downloads are", fake.saved[("sonarr", "remotepathmapping")][0]["localPath"] == "/srv/films/" and not fake.saved.get(("radarr", "remotepathmapping")))
fake = Apps()
fake.saved[("sonarr", "downloadclient")] = [{"id": 0, "implementation": "Nzbget", "fields": []}]
connected("radarr,prowlarr,sabnzbd", my_sonarr, fake)
check("a download app it already has is left alone", len(fake.saved[("sonarr", "downloadclient")]) == 1)

fake = connected("sonarr,radarr", my_sab)
check("your own SABnzbd is used by both", fake.links("sonarr", "downloadclient", "host", "port", "useSsl", "urlBase", "apiKey") == [("10.0.0.6", 443, True, "/sab", "mine2")] and len(fake.links("radarr", "downloadclient")) == 1)
check("only its missing categories are added", fake.saved["categories"] == ["movies"])
check("its folder is translated", fake.saved[("radarr", "remotepathmapping")][0] == {"host": "10.0.0.6", "remotePath": "/srv/films/", "localPath": "/media/", "id": 0})
connected("sonarr,radarr", {**my_sab, "SABNZBD_KEY": "newer"}, fake)
check("a new key is passed on", fake.links("radarr", "downloadclient", "apiKey") == [("newer",)])
fake = connected("radarr,prowlarr", {**my_sonarr, **my_sab})
check("links between your own apps are never touched", not fake.saved.get(("sonarr", "downloadclient")))
try:
    connected("radarr,sabnzbd", {**my_sonarr, "HOST": "localhost"})
    check("localhost is refused for your own apps", False)
except RuntimeError as e:
    check("localhost is refused for your own apps", "Set HOST" in str(e))
web.app, web.sabnzbd, os.path.isdir = real

print("Deleting")
os.environ.update(APPS="seerr,popcorn", RADARR_URL="http://10.0.0.7:7878", RADARR_KEY="mine3")
film = {"radarr_movie_id": 9, "radarr_history_id": 90, "title": "Old", "filepath": "/x", "gofile_link": "https://g/9", "expires": "2999-01-01T00:00:00+00:00"}
shares_store.update(lambda d: d["shares"].append(film))
settings.ALLOW_DELETE, before = True, len(asked)
check("nothing is ever deleted in your own Radarr", call("shares/delete", {"radarr_movie_id": "9"})[0] == 404 and len(asked) == before)
settings.ALLOW_DELETE = False
for name in ("APPS", "RADARR_URL", "RADARR_KEY"):
    del os.environ[name]
check("refused when turned off", call("shares/delete", {"radarr_movie_id": "9"})[0] == 403 and len(shares_store.load()["shares"]) == 1)
settings.ALLOW_DELETE = True
check("a title Popcorn doesn't list can't be deleted", call("shares/delete", {"radarr_movie_id": "8"})[0] == 404)
ok = call("shares/delete", {"radarr_movie_id": "9"})[0] == 200
left = shares_store.load()["shares"]
check("works when turned on, and leaves a marker", ok and asked[-1][3] == "DELETE" and len(left) == 1 and not left[0]["gofile_link"] and left[0]["radarr_movie_id"] == 9, left)

print("Uploads")
video = home / "new.mkv"
video.write_text("x")
now = datetime.now(timezone.utc).isoformat()


def record(i, date, event="downloadFolderImported"):
    return {"id": i, "movieId": i, "date": date, "eventType": event, "data": {"importedPath": str(video)}, "movie": {"title": f"Film {i}", "year": 2000}}


web.app = lambda name, path, **p: {"records": [record(1, now), record(2, "2001-01-01T00:00:00Z"), record(3, now, "grabbed"), record(9, now)] if name == "radarr" else []}
sync.upload = lambda path: "https://gofile.io/d/abc"
sync.main()
sync.main()
titles = [s["title"] for s in shares_store.load()["shares"] if s.get("title")]
check("only new imports are shared, once, and never deleted ones", titles == ["Film 1"], titles)
shares_store.update(lambda d: [s.update(expires="2020-01-01T00:00:00+00:00") for s in d["shares"]])
sync.main()
left = shares_store.load()["shares"]
check("an expired title leaves the page and is never uploaded again", not any(s.get("title") for s in left), left)
video.unlink()
check("a file deleted during its upload is not shared", not shares_store.add_share({"filepath": str(video)}))


def adder(start):
    for i in range(start, start + 40):
        shares_store.update(lambda d: d["shares"].append({"title": str(i)}))


shares_store.update(lambda d: d.update(shares=[]))
jobs = [mp.get_context("fork").Process(target=adder, args=(n * 100,)) for n in range(4)]
[j.start() for j in jobs]
[j.join() for j in jobs]
check("no saves are lost with 4 writers", len({s["title"] for s in shares_store.load()["shares"]}) == 160)

shutil.rmtree(home)
print(f"\n{failed} check(s) failed." if failed else "\nAll app checks passed.")
sys.exit(bool(failed))
