# NetScan 4 · Windows remote

Use Windows 10/11 with a desktop installation of Python 3.10+ including Tk. Run these commands from the repository root in PowerShell. No administrator access or background service is needed.

```powershell
py -3 -m venv "$env:LOCALAPPDATA\NetScanRemote"
& "$env:LOCALAPPDATA\NetScanRemote\Scripts\python.exe" -m pip install cryptography
& "$env:LOCALAPPDATA\NetScanRemote\Scripts\python.exe" WindowsRemote/test_remote.py
& "$env:LOCALAPPDATA\NetScanRemote\Scripts\python.exe" WindowsRemote/remote.py
```

1. Select the Windows PC's private LAN IPv4 address. Click **Start 15-minute session**. If prompted, allow access only on the private home network. No port forwarding is needed.
2. On the same Wi-Fi, open **Share → Windows remote**. Enter the PC address, 16-character certificate ID and 6-digit code displayed in the companion. The certificate ID is checked before the phone sends the code.
3. Approve the matching phone address on Windows within 22 seconds. Only one phone is accepted. Five incorrect codes end the session.
4. Focus the target window on Windows. Drag to move the pointer, use the click buttons or send printable text. In PowerPoint, Start sends F5, Previous/Next send arrow keys and End sends Escape. No arbitrary shell commands are supported.
5. Sleep, restart and shutdown require a second approval on the PC. Save work before accepting. Sleep can break the connection before the response arrives. Wake uses the separate Wake-on-LAN screen, which needs compatible hardware, network settings and iOS signing permissions.
6. Tap **Disconnect** or close the Windows window to revoke access. Leaving the remote screen clears the iPhone credentials. If you leave without disconnecting, close and reopen the companion to pair again. Keys and tokens are generated per session and are not saved.

The Windows control channel uses HTTPS on TCP 8789. The separate browser share link never grants PC control. For troubleshooting, check both devices use the same private network, the PC's chosen adapter is correct, the phone has Local Network permission and guest network isolation is off.
