"""The one safe way to change public/shares.json.

The upload job and the API both change the list. Each change takes a short lock, reads the
newest list, changes it, and swaps the file in one step. Never keep a loaded list and save
it later: that would undo whatever changed in between.
"""
import fcntl
import json
import os
from datetime import datetime, timezone

from settings import DATA, PUBLIC

ROOT = DATA
DATA_FILE = PUBLIC / "shares.json"
LOCK_FILE = DATA / "shares.lock"


def create():
    """Start an empty list. Only downloads from now on will be shared."""
    if not DATA_FILE.exists():
        now = datetime.now(timezone.utc).isoformat()
        DATA_FILE.write_text(json.dumps({"sync_since": now, "shares": []}))
        os.chmod(DATA_FILE, 0o664)


def marker(share):
    """A hidden entry without a title, so the upload job never shares this again."""
    ids = {k: share[k] for k in ("radarr_movie_id", "radarr_history_id", "sonarr_history_id") if share.get(k)}
    return {**ids, "expires": "2000-01-01T00:00:00+00:00", "gofile_link": None}


def load():
    return json.loads(DATA_FILE.read_text())


def update(change):
    """Call change(data) on the newest list and save the result. Returns what change returned."""
    with open(LOCK_FILE, "a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        data = load()
        result = change(data)
        temp = ROOT / ".shares.json.tmp"
        temp.write_text(json.dumps(data, indent=2))
        os.chmod(temp, 0o664)
        os.replace(temp, DATA_FILE)
        return result


def add_share(entry):
    """Add a finished upload, unless its file was deleted while it was uploading."""
    if not os.path.exists(entry["filepath"]):
        return False
    update(lambda data: data["shares"].append(entry))
    return True
