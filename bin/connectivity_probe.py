#!/usr/bin/env python3
"""Emit one JSON record per health check. Run separately at each vantage point."""
import argparse
from datetime import datetime, timezone
import json
import math
import shutil
import subprocess
import tempfile
import time
from urllib.parse import urlsplit


def check(label, url, slow_after, timeout):
    event = dict(at=datetime.now(timezone.utc).isoformat(timespec='milliseconds').replace('+00:00', 'Z'),
                 target=label, status=None, ttfb_ms=None, total_ms=None)
    with tempfile.TemporaryFile() as body:
        result = subprocess.run([
            'curl', '--disable', '--silent', '--proxy', '', '--proto', '=http,https',
            '--max-time', str(timeout), '--max-filesize', '4096',
            '--header', 'Cache-Control: no-cache', '--output', f'/dev/fd/{body.fileno()}',
            '--write-out', '%{http_code} %{time_starttransfer} %{time_total}', '--', url,
        ], stdout=subprocess.PIPE, text=True, pass_fds=(body.fileno(),))
        # Curl can emit timing even when the HTTP request fails.
        timing = result.stdout.split()
        if len(timing) != 3:
            return dict(event, outcome='probe_error', curl_code=result.returncode)
        status, ttfb, total = timing
        event.update(status=int(status) or None, ttfb_ms=round(float(ttfb) * 1000) if float(ttfb) else None,
                     total_ms=round(float(total) * 1000))
        if result.returncode:
            event.update(outcome='timeout' if result.returncode == 28 else 'transport_error', curl_code=result.returncode)
        elif status != '200':
            event['outcome'] = 'http_error'
        else:
            body.seek(0)
            event['outcome'] = ('unexpected_body' if body.read(4097) != b'ok\n' else
                                'slow' if float(ttfb) >= slow_after else 'ok')
    return event


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('label')
    parser.add_argument('url')
    parser.add_argument('--interval', type=float, default=15)
    parser.add_argument('--timeout', type=float, default=6)
    parser.add_argument('--slow-after', type=float, default=2)
    parser.add_argument('--once', action='store_true')
    args = parser.parse_args()
    if not all(math.isfinite(n) and n > 0 for n in (args.interval, args.timeout, args.slow_after)):
        parser.error('interval, timeout and slow-after must be positive and finite')
    url = urlsplit(args.url)
    if url.scheme not in ('http', 'https') or not url.hostname or url.username or url.password or url.query or url.fragment:
        parser.error('use an HTTP(S) endpoint without credentials, query parameters or fragment')
    if not shutil.which('curl'):
        parser.error('curl is required')

    while True:
        started = time.monotonic()
        print(json.dumps(check(args.label, args.url, args.slow_after, args.timeout)), flush=True)
        if args.once:
            break
        time.sleep(max(0, args.interval - (time.monotonic() - started)))


if __name__ == '__main__':
    main()
