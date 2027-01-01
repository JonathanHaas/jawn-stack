"""Small helpers for talking to the apps."""
import json
import urllib.parse
import urllib.request

import settings


def fetch(url, headers=None, data=None, method=None, timeout=10):
    """Send a request and return the decoded JSON answer (None if empty)."""
    headers = dict(headers or {})
    if data is not None:
        data = json.dumps(data).encode()
        headers["Content-Type"] = "application/json"
    request = urllib.request.Request(url, headers=headers, data=data, method=method)
    with urllib.request.urlopen(request, timeout=timeout) as response:
        body = response.read()
    return json.loads(body) if body.strip() else None


def app(name, path, data=None, method=None, timeout=10, **params):
    """Call the API of sonarr, radarr, prowlarr or seerr with its own key."""
    version = {"sonarr": "v3", "radarr": "v3", "prowlarr": "v1", "seerr": "v1"}[name]
    base = settings.address(name)
    query = "?" + urllib.parse.urlencode(params, quote_via=urllib.parse.quote) if params else ""
    return fetch(f"{base}/api/{version}/{path}{query}", {"X-Api-Key": settings.key(name)}, data, method, timeout)


def sabnzbd(mode, base=None, **params):
    query = urllib.parse.urlencode({"mode": mode, "output": "json", "apikey": settings.key("sabnzbd"), **params})
    return fetch(f"{base or settings.address('sabnzbd')}/api?{query}")
