"""NetScan companion. Python 3.9+, no third-party dependencies."""
import argparse
import hmac
import json
import os
import socket
import sqlite3
import ssl
import threading
import time
from contextlib import closing
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


def sample():
    start = time.monotonic()
    try:
        with socket.create_connection(("1.1.1.1", 443), timeout=4):
            latency = round((time.monotonic() - start) * 1000, 2)
    except OSError:
        latency = None
    try:
        dns = bool(socket.getaddrinfo("www.apple.com", 443))
    except OSError:
        dns = False
    return int(time.time()), latency, dns


def record(path, row):
    with closing(sqlite3.connect(path)) as db, db:
        db.execute("CREATE TABLE IF NOT EXISTS checks(ts INTEGER PRIMARY KEY, ms REAL, dns INTEGER)")
        db.execute("INSERT OR REPLACE INTO checks VALUES(?,?,?)", row)
        db.execute("DELETE FROM checks WHERE ts < ?", (row[0] - 90 * 86400,))


def history(path):
    with closing(sqlite3.connect(path)) as db:
        data = db.execute("SELECT ts,ms,dns FROM checks WHERE ts >= ? ORDER BY ts",
                          (int(time.time()) - 86400,)).fetchall()
    return [{"time": t, "latency": ms, "dns": bool(d)} for t, ms, d in data]


def endpoint(path, token):
    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            if self.path != "/v1/history":
                return self.send_error(404)
            if not hmac.compare_digest(self.headers.get("Authorization", "").encode(),
                                       ("Bearer " + token).encode()):
                return self.send_error(401)
            payload = json.dumps(history(path)).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)

        def log_message(self, *args):
            pass
    return Handler


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--db", default="health.sqlite")
    parser.add_argument("--bind", default="127.0.0.1")
    parser.add_argument("--port", default=8787, type=int)
    parser.add_argument("--cert")
    parser.add_argument("--key")
    args = parser.parse_args()
    token = os.environ.get("NETSCAN_TOKEN", "")
    if len(token) < 32 or not token.isascii() or not token.isalnum():
        parser.error("Set NETSCAN_TOKEN to at least 32 ASCII letters/digits.")
    if args.bind != "127.0.0.1" and not (args.cert and args.key):
        parser.error("A non-loopback listener requires --cert and --key.")
    server = ThreadingHTTPServer((args.bind, args.port), endpoint(args.db, token))
    if args.cert or args.key:
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(args.cert, args.key)
        server.socket = context.wrap_socket(server.socket, server_side=True)
    record(args.db, sample())
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        while True:
            time.sleep(60)
            record(args.db, sample())
    finally:
        server.shutdown()
        server.server_close()


if __name__ == "__main__":
    main()
