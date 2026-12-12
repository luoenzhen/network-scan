import json
import tempfile
import threading
import time
import unittest
import http.client
from pathlib import Path
from unittest.mock import patch
import monitor


class CompanionTests(unittest.TestCase):
    def test_history_auth_and_retention(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "health.sqlite"
            now = int(time.time())
            for age in (91, 2, 0):
                monitor.record(path, (now-age*86400, None, False))
            monitor.record(path, (now-60, 12.3, True))
            with monitor.closing(monitor.sqlite3.connect(path)) as db:
                self.assertEqual(db.execute("SELECT count(*) FROM checks").fetchone()[0], 3)
            with monitor.ThreadingHTTPServer(("127.0.0.1", 0), monitor.endpoint(path, "a"*40)) as server:
                thread = threading.Thread(target=server.serve_forever, daemon=True)
                thread.start()
                try:
                    for token, expected in [("",401), ("a"*40,200)]:
                        conn = http.client.HTTPConnection(*server.server_address, timeout=3)
                        conn.request("GET", "/v1/history", headers={"Authorization":"Bearer "+token})
                        response = conn.getresponse()
                        self.assertEqual(response.status, expected)
                        data = response.read()
                        conn.close()
                        if expected == 200:
                            self.assertEqual(json.loads(data), [
                                {"time":now-60,"latency":12.3,"dns":True},
                                {"time":now,"latency":None,"dns":False}])
                finally:
                    server.shutdown()
                    thread.join()

    def test_tcp_failure_does_not_skip_dns(self):
        with patch("socket.create_connection", side_effect=TimeoutError), patch("socket.getaddrinfo", return_value=[1]):
            self.assertEqual(monitor.sample()[1:], (None, True))


if __name__ == "__main__":
    unittest.main()
