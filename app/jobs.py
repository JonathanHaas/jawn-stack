#!/usr/bin/env python3
"""Popcorn's scheduled jobs: refresh the page after midnight, share new downloads every 30 minutes."""
import signal
import subprocess
import sys
import time
from datetime import date

import render_page
import settings
import shares_store

UPLOAD_EVERY = 30 * 60


def main():
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    rendered, upload, next_upload = None, None, 0
    print("Uploads to gofile.io are " + ("ON" if settings.SHARE_UPLOADS else "off"), flush=True)
    while True:
        if rendered != date.today():
            render_page.main()
            shares_store.create()
            rendered = date.today()
        # Uploads run on their own, so a long one never holds up the page. Never two at once.
        idle = upload is None or upload.poll() is not None
        if settings.SHARE_UPLOADS and idle and time.monotonic() >= next_upload:
            upload = subprocess.Popen([sys.executable, str(settings.APP / "sync.py")])
            next_upload = time.monotonic() + UPLOAD_EVERY
        time.sleep(20)


if __name__ == "__main__":
    main()
