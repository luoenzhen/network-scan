# Pi monitor · NetScan 3

Copy this directory to a Pi running Raspberry Pi OS Bullseye or newer. Run the following from that directory. The service uses Python 3.9+ and SQLite, no pip packages. The token command creates a new secret only if one doesn't exist.

```sh
python3 -m unittest -v test_monitor
sudo install -D -m 644 monitor.py /opt/netscan/monitor.py
sudo install -m 644 netscan.service /etc/systemd/system/netscan.service
sudo python3 - <<'PY'
import os, secrets
os.umask(0o077)
with open('/etc/netscan.env', 'x') as f:
    f.write('NETSCAN_TOKEN=' + secrets.token_hex(32) + '\n')
PY
sudo systemctl daemon-reload
sudo systemctl enable --now netscan
sudo systemctl status netscan
```

The service only listens on 127.0.0.1:8787. To read it from your phone, put it behind a trusted HTTPS reverse proxy on your LAN or private VPN. Example Caddy configuration, replacing the hostname with one you control and using a certificate trusted by your phone:

```
pi.example.com {
    reverse_proxy /v1/history 127.0.0.1:8787
}
```

Keep access private; don't forward the port from the internet. Alternatively run monitor.py with --bind YOUR_LAN_IP --cert fullchain.pem --key key.pem and NETSCAN_TOKEN set, using the matching HTTPS hostname and port 8787. The example systemd service uses the proxy setup.

On the Pi, read the token privately with `sudo cat /etc/netscan.env`. In Health → Raspberry Pi history enter the HTTPS origin without a path and the value after the equals sign. Fetch to view or share the last day. The token is cleared when you leave the screen. The app doesn't automatically fetch history or send push alerts from the Pi.

The database at /var/lib/netscan/health.sqlite retains 90 days. About once per minute the Pi measures TCP connection time to 1.1.1.1:443 and resolves www.apple.com independently. The Pi needs an accurate clock. A blocked endpoint, slow resolver or network change can affect results. The samples describe the Pi's connection, not the phone's. Use `journalctl -u netscan` for errors. Stop with `sudo systemctl disable --now netscan`.
