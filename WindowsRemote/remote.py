"""Interactive NetScan remote. Run on Windows with Python 3.10+ and cryptography."""
import ctypes
import datetime
import hashlib
import ipaddress
import hmac
import json
import os
import queue
import secrets
import socket
import ssl
import subprocess
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

COMMANDS = {"left", "right", "move", "type", "previous", "next", "start", "end",
            "shutdown", "restart", "sleep", "disconnect"}
POWER = {"shutdown", "restart", "sleep"}


def valid(obj):
    if not isinstance(obj, dict) or not isinstance(obj.get("action"), str):
        return False
    action = obj["action"]
    if action not in COMMANDS:
        return False
    if action == "move":
        return all(type(obj.get(k)) is int and abs(obj[k]) <= 200 for k in ("x", "y"))
    if action == "type":
        text = obj.get("text")
        return isinstance(text, str) and 0 < len(text) <= 500 and text.isprintable()
    return True


def execute(obj):
    user = ctypes.windll.user32
    action = obj["action"]
    if action == "move":
        user.mouse_event(1, obj["x"], obj["y"], 0, 0)
    elif action in ("left", "right"):
        flag = 2 if action == "left" else 8
        user.mouse_event(flag, 0, 0, 0, 0)
        user.mouse_event(flag * 2, 0, 0, 0, 0)
    elif action == "type":
        class Keyboard(ctypes.Structure):
            _fields_ = [("vk", ctypes.c_ushort), ("scan", ctypes.c_ushort),
                        ("flags", ctypes.c_uint), ("time", ctypes.c_uint), ("extra", ctypes.c_size_t)]

        class Payload(ctypes.Union):
            _fields_ = [("key", Keyboard), ("padding", ctypes.c_byte * (32 if ctypes.sizeof(ctypes.c_void_p) == 8 else 24))]

        class Input(ctypes.Structure):
            _fields_ = [("kind", ctypes.c_uint), ("payload", Payload)]

        raw = obj["text"].encode("utf-16-le")
        for i in range(0, len(raw), 2):
            for flag in (4, 6):
                event = Input()
                event.kind = 1
                event.payload.key = Keyboard(0, int.from_bytes(raw[i:i+2], "little"), flag, 0, 0)
                if not user.SendInput(1, ctypes.byref(event), ctypes.sizeof(event)):
                    raise OSError("Input not accepted")
    elif action in POWER:
        if action == "sleep":
            if not ctypes.windll.powrprof.SetSuspendState(False, False, False):
                raise OSError("Sleep unavailable")
        else:
            subprocess.run([str(Path(os.environ["SystemRoot"]) / "System32" / "shutdown.exe"),
                            "/s" if action == "shutdown" else "/r", "/t", "0"], check=True)
    else:
        vk = {"previous": 0x25, "next": 0x27, "start": 0x74, "end": 0x1B}[action]
        user.keybd_event(vk, 0, 0, 0)
        user.keybd_event(vk, 0, 2, 0)


def certificate(folder, address):
    from cryptography import x509
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.hazmat.primitives.asymmetric import ec
    key = ec.generate_private_key(ec.SECP256R1())
    name = x509.Name([x509.NameAttribute(x509.NameOID.COMMON_NAME, "NetScan Remote")])
    now = datetime.datetime.now(datetime.timezone.utc)
    cert = (x509.CertificateBuilder().subject_name(name).issuer_name(name).public_key(key.public_key())
            .serial_number(x509.random_serial_number()).not_valid_before(now-datetime.timedelta(minutes=5))
            .not_valid_after(now+datetime.timedelta(days=1))
            .add_extension(x509.SubjectAlternativeName([x509.IPAddress(ipaddress.ip_address(address))]), False)
            .sign(key, hashes.SHA256()))
    pem = folder / "session.pem"
    pem.write_bytes(cert.public_bytes(serialization.Encoding.PEM) +
                    key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                                      serialization.NoEncryption()))
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(str(pem))
    pem.unlink()
    return context, hashlib.sha256(cert.public_bytes(serialization.Encoding.DER)).hexdigest()[:16]


def make_server(address, port, ctx, requests):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def do_POST(self):
            try:
                size = int(self.headers.get("Content-Length", "0"))
                if not 0 < size <= 4096 or self.path != "/control":
                    return self.send_error(400)
                obj = json.loads(self.rfile.read(size))
                if not isinstance(obj, dict) or not isinstance(obj.get("action"), str):
                    return self.send_error(400)
                answer = queue.Queue()
                requests.put_nowait((self.client_address[0], obj, answer, time.monotonic()))
                status, result = answer.get(timeout=25)
            except (ValueError, queue.Full, queue.Empty):
                return self.send_error(400)
            body = json.dumps(result).encode()
            self.send_response(status)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(body)

    class Server(HTTPServer):
        def get_request(self):
            sock, peer = super().get_request()
            sock.settimeout(8)
            return self.context.wrap_socket(sock, server_side=True), peer

    server = Server((address, port), Handler)
    server.context = ctx
    return server


def main():
    import tkinter as tk
    from tkinter import messagebox
    root = tk.Tk()
    root.title("NetScan · Windows Remote")
    root.geometry("490x335")
    addresses = sorted({ip for ip in socket.gethostbyname_ex(socket.gethostname())[2]
                        if ipaddress.ip_address(ip).is_private and not ip.startswith("127.")})
    if not addresses:
        messagebox.showerror("NetScan", "Connect to your home LAN first.")
        root.destroy()
        return
    addr = tk.StringVar(value=addresses[0])
    label = tk.StringVar(value="Select the PC address on your trusted LAN.")
    tk.Label(root, textvariable=label, wraplength=455, font=("Segoe UI", 12)).pack(pady=18)
    menu = tk.OptionMenu(root, addr, *addresses)
    menu.pack()
    requests = queue.Queue(maxsize=4)
    state = {"until": 0, "peer": None, "failures": 0, "busy": False}
    code = str(secrets.randbelow(1000000)).zfill(6)
    token = secrets.token_hex(32)

    def stop():
        if state["until"] == -1:
            return
        state["until"] = -1
        root.destroy()

    root.protocol("WM_DELETE_WINDOW", stop)

    def tick():
        if time.monotonic() >= state["until"]:
            stop()
            return
        root.after(50, tick)
        if state["busy"] or requests.empty():
            return
        peer, obj, answer, when = requests.get_nowait()
        state["busy"] = True
        try:
            if time.monotonic() - when > 4:
                answer.put((408, {}))
            elif obj.get("action") == "pair" and not state["peer"]:
                if not isinstance(obj.get("code"), str) or not hmac.compare_digest(obj["code"].encode(), code.encode()):
                    state["failures"] += 1
                    if state["failures"] >= 5:
                        root.after(100, stop)
                    answer.put((403, {}))
                    return
                approved = messagebox.askyesno("Allow remote control?",
                    f"Allow {peer} to move the mouse, click, type and control slides for this session?",
                    default="no")
                if approved and time.monotonic() - when < 22 and time.monotonic() < state["until"]:
                    state["peer"] = peer
                    label.set(f"Remote control active: {peer}\nKeep this window open. Close to revoke access.")
                    answer.put((200, {"token": token}))
                else:
                    answer.put((403, {}))
            elif peer != state["peer"] or not isinstance(obj.get("token"), str) or not hmac.compare_digest(obj["token"].encode(), token.encode()) or not valid(obj):
                answer.put((403, {}))
            elif obj["action"] == "disconnect":
                answer.put((200, {}))
                root.after(200, stop)
            else:
                if obj["action"] in POWER:
                    if not messagebox.askyesno("Power action", f"Allow {obj['action']} now? Save your work first.", default="no"):
                        answer.put((403, {}))
                        return
                if time.monotonic() - when >= 22 or time.monotonic() >= state["until"]:
                    answer.put((408, {}))
                    return
                execute(obj)
                answer.put((200, {}))
        except (OSError, subprocess.SubprocessError):
            answer.put((500, {}))
        finally:
            state["busy"] = False

    def start():
        try:
            with tempfile.TemporaryDirectory() as tmp:
                ctx, fingerprint = certificate(Path(tmp), addr.get())
            server = make_server(addr.get(), 8789, ctx, requests)
        except Exception as exc:
            messagebox.showerror("Cannot start", str(exc))
            return
        menu.pack_forget()
        button.pack_forget()
        label.set(f"PC: {addr.get()}\nCertificate: {fingerprint}\nPairing code: {code}\nExpires in 15 minutes")
        state["until"] = time.monotonic() + 900
        threading.Thread(target=server.serve_forever, daemon=True).start()
        tick()

    button = tk.Button(root, text="Start 15-minute session", command=start)
    button.pack(pady=10)
    tk.Button(root, text="Stop and close", command=stop).pack(pady=12)
    root.mainloop()


if __name__ == "__main__":
    main()
