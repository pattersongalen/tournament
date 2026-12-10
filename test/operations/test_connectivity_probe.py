import http.server
import json
import pathlib
import subprocess
import sys
import threading
import time
import unittest

PROBE = pathlib.Path(__file__).resolve().parents[2] / 'bin' / 'connectivity_probe.py'


class Fixture(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == '/slow':
            time.sleep(.3)
        if self.path == '/hang':
            time.sleep(2)
            return
        self.send_response(503 if self.path == '/fail' else 200)
        self.end_headers()
        self.wfile.write(b'not the health endpoint\n' if self.path == '/wrong' else b'ok\n')

    def log_message(self, *_args):
        pass


class ProbeTest(unittest.TestCase):
    def test_probe_distinguishes_slow_http_failure_timeout_and_wrong_body(self):
        with http.server.ThreadingHTTPServer(('127.0.0.1', 0), Fixture) as server:
            threading.Thread(target=server.serve_forever, daemon=True).start()
            base = f'http://127.0.0.1:{server.server_port}'
            for path, outcome, status in [('ok', 'ok', 200), ('slow', 'slow', 200),
                                          ('fail', 'http_error', 503), ('hang', 'timeout', None),
                                          ('wrong', 'unexpected_body', 200)]:
                with self.subTest(path=path):
                    result = subprocess.run([sys.executable, str(PROBE), '--once', '--slow-after', '.15',
                                             '--timeout', '1', 'test', f'{base}/{path}'],
                                            capture_output=True, text=True, check=True)
                    event = json.loads(result.stdout)
                    self.assertEqual((event['outcome'], event['status']), (outcome, status))
                    self.assertTrue(event['at'].endswith('Z'))
                    if outcome == 'slow':
                        self.assertGreaterEqual(event['ttfb_ms'], 250)
            server.shutdown()


if __name__ == '__main__':
    unittest.main()
