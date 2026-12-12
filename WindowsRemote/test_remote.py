import hashlib
import http.client
import json
import queue
import ssl
import tempfile
import threading
import unittest
from pathlib import Path
import remote


class RemoteTests(unittest.TestCase):
    def test_allowed_input(self):
        for bad in [None, {"action":"shell"}, {"action":"type","text":"a\nb"},
                    {"action":"type","text":"a"*501}, {"action":"move","x":201,"y":0},
                    {"action":"move","x":False,"y":0}, {"action":[]}, {"action":"pair"}]:
            self.assertFalse(remote.valid(bad))
        self.assertTrue(remote.valid({"action":"type","text":"Hello 世界"}))
        self.assertTrue(remote.valid({"action":"move","x":-12,"y":9}))

    def test_pinned_loopback_transport(self):
        requests = queue.Queue()
        with tempfile.TemporaryDirectory() as folder:
            ctx, fingerprint = remote.certificate(Path(folder), "127.0.0.1")
            self.assertEqual(list(Path(folder).iterdir()), [])
        with remote.make_server("127.0.0.1", 0, ctx, requests) as server:
            worker = threading.Thread(target=server.serve_forever, daemon=True)
            worker.start()
            try:
                for path, status in [("/other",400), ("/control",403)]:
                    client = http.client.HTTPSConnection(*server.server_address, timeout=4,
                                                         context=ssl._create_unverified_context())
                    client.connect()
                    cert = client.sock.getpeercert(binary_form=True)
                    self.assertEqual(hashlib.sha256(cert).hexdigest()[:16], fingerprint)
                    client.request("POST", path, json.dumps({"action":"pair","code":"123456"}))
                    if path == "/control":
                        peer, obj, answer, _ = requests.get(timeout=3)
                        self.assertEqual(peer, "127.0.0.1")
                        self.assertEqual(obj["action"], "pair")
                        answer.put((403, {}))
                    response = client.getresponse()
                    self.assertEqual(response.status, status)
                    response.read()
                    client.close()
                self.assertTrue(requests.empty())
            finally:
                server.shutdown()
                worker.join()


if __name__ == "__main__":
    unittest.main()
