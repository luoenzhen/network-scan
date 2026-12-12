# NetScan: iOS Local Network Diagnostics

**Install from [GitHub Actions](https://github.com/luoenzhen/network-scan/actions/workflows/build-ipa.yml)**: select a successful run and extract its versioned IPA artifact. The repository root IPA and example AltStore feed are v1, not updates. For build 502, open Network analysis directly on Dashboard.

A native iOS network audit and diagnostic application designed for iPhone and sideloadable via **AltStore**, **Sideloadly**, or **Xcode**.

NetScan discovers reachable IPv4 devices on a local network and provides TCP port scans, TCP response-time checks, and Wake-on-LAN. It measures this device's interface traffic in **KB/second**. Other devices' traffic and MAC addresses are unavailable through the current iOS implementation. The packet inspector displays clearly labeled generated examples, not captured traffic.

**Build status:** source changes do not update the checked-in `NetScan.ipa`. Rebuild with Xcode or download a newly built GitHub Actions artifact before testing these fixes. The tracked `build/` directory is also an old artifact. The Python packager requires an existing compiled iPhoneOS `.app`; it cannot compile an iOS app on Windows. The AltStore feed and source URL are templates and must be configured for your own repository before use.

---

## Version 5.0 (source, build 500) - Network analysis

Open Health > Network analysis. Find bottlenecks compares the local gateway, public TCP replies, DNS and a destination HTTPS HEAD request. The public checks contact Cloudflare, Google and Akamai. The DNS observation is resolver egress, not a reliable test for encryption or leaks. Save an in-memory VPN-off baseline, enable your VPN and repeat on the same connection. Mesh walk uses room labels and TCP checks. Access point identity may be unavailable without iOS entitlements and permission; latency alone cannot establish a handoff.

Edit the 800/40 Mbps example plan to match your service. Test against plan compares throughput against those numbers. Loaded TCP samples are collected during each timed transfer attempt, not during the initial sizing request. Missing results mean the transfer failed or no probe completed in time. Compare multiple runs near the router and over Ethernet before attributing a slowdown to the ISP.

### Router reports

Health > Network analysis > Router data & configuration accepts normalized JSON up to 2 MB. Use Explore example report for the format. No vendor login or live router polling is implemented. Device counters, service relationships, channel activity, regional hops and router settings come from the report, not from the phone. Only import data from your own network. Do not import router configuration backups.

To calculate device rates, export two snapshots from a gateway that supplies cumulative per-device byte counters. Normalize both to CSV as below. Time must be identical within each file. Name must be unique and stable. Directions are from the device perspective. Services is optional and should list known dependencies only.

~~~csv
time,name,downloadBytes,uploadBytes,services
2026-12-12T09:00:00+10:00,TV,1000000,30000,DNS;Media server
2026-12-12T09:00:00+10:00,Laptop,300000,90000,DNS
~~~

Run python3 Companion/router_report.py before.csv after.csv home.json --network Home and open the new JSON in the importer. Missing devices and counter resets are omitted. Use the template to add measured radios, ordered route region labels and known boolean settings. Empty arrays or an empty settings object mean no data. Reported radio airtime cannot distinguish your own traffic from neighboring networks.

## Version 4.0 (build 400) - Share

Settings is now the gear on Share. Use **Add documents** or **Add photo** to copy files into the private drive. Tap checkmarks to change visibility. Start a session, then scan the QR code or enter the full link including its trailing slash in a browser on the same Wi-Fi. No internet account or cloud relay is needed. Test the following before distributing a build:

1. Download a selected document from another device. Uncheck it and verify it disappears. Enable uploads, send a file from the browser, and export the received copy with the iPhone share sheet. Uploaded files are private until selected. Swipe to delete a local copy. Files are limited to 16 MiB each; inbound sessions accept up to 100 files or 64 MiB.
2. Paste text into the iPhone clipboard field and tap Send. In the browser choose Load latest, then Copy or Ctrl+C. Share text in reverse and tap Copy on the phone. Clipboard transfer is manual. Chat keeps the latest 60 messages in memory. Guests share a single identity.
3. Start the rear camera explicitly. Check that a guest sees updated JPEG frames (approximately 2 fps, no audio), then stop and verify the image clears. Keep the phone unlocked and Share visible while broadcasting.
4. End sharing, background NetScan or wait 15 minutes. The old link should fail, shared text and chat clear, and drive copies remain. The link is a bearer credential over unencrypted HTTP: use trusted private Wi-Fi only. No router port forwarding. Expiry cannot remove copies already downloaded.
5. For network movies first use Apple Files > Browse > More > Connect to Server to add your SMB share. Choose Play from Files or NAS and select a compatible video. Provider caching and AVPlayer codec support apply. This picker is independent of the 16 MiB drive limit.
6. Follow the [Windows pairing guide](WindowsRemote/README.md) for pointer, text, presentation, power and wake controls. These controls use a separate HTTPS connection.

Run node Scripts/test_share_page.js for the browser fixture. The UI, network permissions, camera and Windows input still need a real device smoke test.

## Version 3.0 (build 300)

- **2.0:** Tap the dashboard health ring to check once or run the adaptive Cloudflare download/upload test (up to 52 MB of payload, cellular disabled). The short 5 MB Diagnose check remains separate. The extra latency probe may fall outside very fast transfers.
- **2.1:** Foreground checks repeat 30 seconds after each measurement. Compare profiles over 24 hours, 7 or 30 days. Review jitter, sampled traffic, missed checks and share a report without network identifiers. When a monitored connection drops, offline checks stay with its previous profile until another path appears. Cellular has its own profile. Hidden network names can make similar networks indistinguishable. Retention: up to 12,000 recent observations within 30 days.
- **2.2:** Health > Device map groups discovered devices by room or type. Tap a bell to watch an inventory entry; enable Watch in Devices for repeated foreground scans. Room map stores one local floor plan with measured points. Replacing the image clears the points.
- **2.3:** Smart home & IPv6 compares vendor HTTPS, DNS, IPv6 and router responses on manually selected connections. Generated packets now live in Health > Learn.
- **3.0:** [Pi monitor setup](Companion/README.md). The Pi logs independently and provides the last 24 hours on demand.

For a signed widget build, configure a unique shared App Group for both targets in Xcode, replace group.com.netscan.app in Shared.entitlements, HealthMonitor.swift and HealthWidget.swift together, and sign both bundle IDs. If your sideloading profile cannot preserve App Groups, use the CI no-widget IPA.

## 📱 Features

1. **Subnet Device Discovery & Identification**
   - Probes local subnet addresses on TCP ports 80, 443, 22, 445, 8080 and 62078 (iPhone/iPad sync) in parallel within one host timeout. Concurrent hosts are limited so that at most 128 sockets are open at once. Explicit connection refusals also establish reachability; devices that filter all probes may still be missed.
   - Unresolved devices without a reverse DNS name get a unicast NetBIOS name query (UDP 137), which names many Windows PCs, Samba servers and NAS boxes. Unicast does not need the multicast entitlement.
   - Respects the subnet mask. Large networks are limited to a 4096-address window containing this device.
   - Combines hostname and HTTP identity lookup, an embedded IEEE OUI database when a MAC is supplied, and bounded Bonjour service resolution. Advertisements are recorded as self-reported evidence, not as proof that a service is reachable.
   - Categorizes devices automatically (Smartphones, Computers, Routers, Smart Home/IoT, Printers, Gaming consoles, Smart TVs).
   - Automatically resolves unidentified devices after discovery, with one retry after 15 seconds. Hostnames remain visible when iOS hides the MAC address. Rescanning, changing networks, or entering the background cancels pending updates.
   - HTTP identification first requests headers with HEAD, then reads at most 2,048 bytes with GET if needed. Each request has a 1.5-second timeout; an unsuccessful two-stage probe can take up to roughly three seconds.
   - Distinguishes the default gateway router and the local iPhone.

2. **Local Device Traffic Monitor (KB/second)**
   - Reads upload/download counters for this device's active interface.
   - Displays remote device traffic as unavailable.
   - Tracks local session totals and resets rate baselines after network changes or counter resets.

3. **Sample Packet Inspector**
   - Generated demonstration stream showing example inbound/outbound packets.
   - Examples cover **TCP**, **UDP**, **DNS**, **HTTP**, **HTTPS / TLS**, **ICMP**, **mDNS / Bonjour**, and **ARP**.
   - Displays endpoints (Source IP:Port → Destination IP:Port), packet length, and protocol summaries.
   - Full packet detail inspector with **16-byte aligned Hex Dump** and **printable ASCII representation**.
   - Filter by protocol, search by keyword or IP, and view JSON for copying. JSON records include `isSample` to identify generated packets.

4. **Network Diagnostic Toolbox**
   - **Device and Service Risk Checks**: After discovery, checks TCP ports 21, 23, 139, 445, and 3389 with at most two devices checked concurrently. Flags reachable FTP/Telnet and file-sharing/remote-desktop services for review, and shows unresolved identity as information. These observations do not prove malicious activity or unauthorized presence; packet examples are never used as evidence. The detail view distinguishes unchecked, checking, and checked services.
   - **Network Troubleshooter (Diagnose)**: Runs ordered checks and names the first one that fails: router reachable (TCP 80/443/53), DNS resolution time, internet reachable (TCP 443 to 1.1.1.1 without DNS), captive-portal check (captive.apple.com), public IP (Cloudflare trace) and a 5 MB download speed test (speed.cloudflare.com). Steps that depend on a failed step are skipped. These checks contact Apple and Cloudflare.
   - **Continuous TCP Probe**: Measures TCP response time on a port you choose (default 80), including explicit refusals, with min/avg/max latency, failed-probe percentage and a response-time chart over the last 50 results. This is not ICMP ping.
   - **Multi-Threaded Port Scanner**: Audits common TCP ports (HTTP 80, HTTPS 443, SSH 22, DNS 53, SMB 445, RTSP 554, IPP 631, etc.) or a custom list such as `22, 80, 8000-8100` (up to 1,024 ports). Open ports show the banner the service sends (SSH, FTP, SMTP…) or the web server's `Server` header, web ports get an **Open** link to the admin page, and TLS ports 443/8443 get a certificate check: subject, expiry date, self-signed and whether iOS trusts it. The TLS handshake is cancelled after the certificate arrives.
   - **DNS Lookup**: Resolves a hostname to IPv4/IPv6 addresses, or an IP address to its reverse DNS name, through the system resolver, with the lookup time.
   - **Wake-on-LAN (WOL)**: Sends a UDP magic packet on the selected LAN interface. On iOS, broadcast delivery requires Local Network access and a signing profile with Apple's managed Multicast Networking entitlement; ordinary free AltStore signing does not provide it. Sending a packet does not confirm that a device woke up.

5. **Saved Device Labels, History, and Reports**
   - Edit a device to save a name, location, notes, and your recognition of it. Labels remain separate from manufacturer estimates and do not suppress service risks.
   - Stores a versioned inventory file locally in Application Support and the latest 20 (configurable up to 200) completed discovery snapshots. Cancelled discovery does not become a completed scan; cancelled identity/service work leaves explicit incomplete coverage on a completed discovery.
   - Matches supplied MAC addresses first, then unique hostnames, then addresses within a network profile. MAC conflicts create separate records. Hostname/address associations are clearly marked for verification and do not inherit recognition. An unavailable network name also makes the association tentative. iOS privacy limits mean networks with identical visible addressing can be indistinguishable; these associations are not proof of identity.
   - History shows new observations, devices not seen, matching-device address changes, and port changes only where both scans received definite responses. Unanswered probes are inconclusive, not evidence that a service closed.
   - Identification evidence shows source and observation time, distinguishes inferred classifications and self-reported names/headers, and warns that an OUI can identify a module rather than an appliance.
   - iOS hides the Wi-Fi name without a special entitlement, so NetScan also fingerprints the network by its router: subnet and gateway (already part of the profile) plus the router's hostname, manufacturer estimate and web `Server` header. The first scan stores the router identity; later scans whose router matches it treat saved labels as certain. A different router never replaces the stored identity. Routers of the same model can look alike, so this is not proof.
   - **Watch mode** (Devices → Watch for new devices) rescans every 2–30 minutes (Settings) while NetScan is open and sends a local notification when a device appears that none of this network profile's saved scans recorded. Recognized devices and this iPhone are skipped, and the first scan is a baseline. Scheduled rescans wait while a device page or the report is open. iOS does not allow LAN scans in the background, so watch mode pauses when the app leaves the foreground.
   - Devices → History and reports provides scan history and a dated report as plain text, CSV or JSON, with Share and Save File. CSV values that start with formula characters are prefixed with `'` so spreadsheets show them as text. Redaction defaults on and structurally omits aliases, notes, locations, IP/MAC addresses, hostnames, network identifiers, and raw evidence. Disabling it includes personal notes: review the preview before sharing.
   - Suggested risk actions are advisory. No default-password attempts, automatic device blocking, router integration, or actual remote-traffic capture are performed.

6. **Siri and Shortcuts**
   - **Scan Network** opens NetScan on Devices and starts a scan.
   - **Probe Host** checks a host's TCP port and reports the response time without opening the app.
   - The optional NetScanHealth widget shows the latest iPhone score and check time.

7. **AltStore & Sideloading Ready**
   - Pre-configured `Info.plist` with required iOS network privacy keys (`NSLocalNetworkUsageDescription` and `NSBonjourServices`).
   - Builds using Xcode (`build_ipa.sh`) and packages a compiled `.app` (`package_ipa.py`).
   - AltStore source template (`AltStore/altstore-source.json`).

---

## 🏗️ Architecture & Project Structure

The project strictly follows Apple Human Interface Guidelines (HIG) and the **MVVM (Model-View-ViewModel)** architectural pattern with Combine reactive data binding:

```
network-scan/
├── NetScan/                                # Native iOS Xcode App Project
│   ├── App/
│   │   ├── NetScanApp.swift                # App entry point (@main)
│   │   └── AppDelegate.swift               # Application lifecycle & background tasks
│   ├── Models/
│   │   ├── NetworkDevice.swift             # Discovered LAN host & live KB/s traffic model
│   │   ├── NetworkPacket.swift             # Inspected packet model & protocol enum
│   │   ├── NetworkInterface.swift          # Wi-Fi IP, subnet mask, gateway, broadcast
│   │   ├── PortScanResult.swift            # Port audit result & KnownPorts database
│   │   ├── TrafficMetric.swift             # Bandwidth metrics & data points
│   │   └── OUIVendorDatabase.swift         # IEEE MAC OUI vendor resolution database
│   ├── Services/
│   │   ├── NetworkInterfaceService.swift   # Reads local IP, subnet, gateway, broadcast
│   │   ├── SubnetScannerService.swift      # Asynchronous LAN subnet scanner
│   │   ├── BonjourDiscoveryService.swift   # NWBrowser mDNS service discovery
│   │   ├── TrafficMonitorService.swift     # Real-time upload/download KB/s throughput tracker
│   │   ├── PacketInspectorService.swift    # Network packet inspector & protocol parser
│   │   ├── PortScannerService.swift        # TCP port scanner for diagnostic audit
│   │   ├── PingDiagnosticService.swift     # ICMP/TCP ping latency measurement
│   │   ├── WakeOnLANService.swift          # WOL magic packet utility
│   │   ├── NetworkTroubleshooterService.swift # Ordered router/DNS/internet/captive/speed checks
│   │   ├── DNSLookupService.swift          # Forward and reverse DNS lookups
│   │   ├── TLSInspectorService.swift       # TLS certificate expiry, self-signing and trust
│   │   ├── NetBIOSNameService.swift        # Unicast NetBIOS node-status name query
│   │   └── NewDeviceNotifier.swift         # Watch-mode local notifications
│   ├── ViewModels/
│   ├── Views/
│   └── Resources/
│       ├── Info.plist                      # Local Network permissions & Bonjour services
├── AltStore/
│   ├── altstore-source.json                # AltStore repository source feed
│   └── exportOptions.plist                 # IPA export options
├── Scripts/
│   ├── build_ipa.sh                        # Bash script to package NetScan.ipa
│   └── package_ipa.py                      # Cross-platform packager for compiled iPhoneOS .app
└── NetScan.ipa                             # Existing binary; rebuild after source changes
```

---

## 🚀 Installation & Sideloading via AltStore

### Step 1: Install AltServer
1. Download **AltServer** on your Windows PC or Mac from [altstore.io](https://altstore.io).
2. On Windows, ensure iTunes and iCloud (non-Microsoft Store versions) are installed.

### Step 2: Install AltStore on your iPhone
1. Connect your iPhone to your computer via USB.
2. In the system tray or menu bar, click **AltServer** -> **Install AltStore** -> select your iPhone.
3. Enter your Apple ID and password (used by Apple to sign the sideloaded certificate).

### Step 3: Trust the Developer Certificate
1. On your iPhone, open **Settings** -> **General** -> **VPN & Device Management**.
2. Tap your Apple ID profile and select **Trust**.

### Step 4: Install NetScan.ipa
1. Transfer `NetScan.ipa` (found in the root of this project) to your iPhone via iCloud Drive, AirDrop, or local file sharing.
2. Open **AltStore** on your iPhone.
3. Go to the **My Apps** tab and tap the **"+"** icon in the top-left corner.
4. Select `NetScan.ipa`. AltStore will sign and install the app onto your home screen!

---

## 🛠️ Building with Xcode (macOS)

1. Open `NetScan/NetScan.xcodeproj` in Xcode 15 or 16.
2. Select your connected iPhone or an iOS Simulator target.
3. In the project settings under **Signing & Capabilities**, select your Apple Developer Team.
4. Press `Cmd + R` to build and run directly.

To build and package without signing for AltStore, run `bash Scripts/build_ipa.sh` on macOS with Xcode. To package a previously compiled app on any platform:

```sh
python3 Scripts/package_ipa.py /path/to/NetScan.app --output /path/to/NetScan.ipa
```

## Verification

Portable checks: `python3 Scripts/test_project.py`. On macOS, run `swift test`, `swift test -c release`, and `swift test --sanitize=thread --scratch-path .build/tsan` for networking/model regressions. Run `bash Scripts/run_ui_tests.sh` to test the real device-detail navigation and vendor lookup in an installed iOS simulator. The UI fixture is enabled only in Debug builds with the `NETSCAN_UI_TESTING=1` launch environment; CI also checks that it is absent from the Release executable. The GitHub Actions workflow runs these checks before archiving and packaging.

Wake-on-LAN uses the BSD UDP socket API with `SO_BROADCAST` and binds to the selected interface. Apple documents why broadcast requires this API and the managed entitlement in [TN3151](https://developer.apple.com/documentation/technotes/tn3151-choosing-the-right-networking-api) and [TN3179](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy). After Apple approves the capability for your App ID, configure `com.apple.developer.networking.multicast` in the app's signing entitlements and provisioning profile. The repository does not enable this managed entitlement by default, so normal builds remain usable for unicast diagnostics with ordinary signing.

Device smoke test after installing a fresh build:

1. Allow Local Network access; scan and open several device details, including an unknown device and this iPhone.
2. Use **Find Online**, return while it runs, and reopen the device. Try unavailable hosts as well as a known HTTP device.
3. Start a port scan and a TCP probe; navigate away and use the tools screen. Check that screens keep independent results and remain responsive.
4. Stop/restart discovery, change Wi-Fi networks, and switch to cellular/background during a scan. Old results must not reappear.
5. Verify `/25` and `/23` networks, local traffic during a download, remote traffic marked unavailable, sample packet labels/JSON, and Wake-on-LAN success/failure feedback.
6. Run Tools → Diagnose on Wi-Fi, on cellular, and with the router unplugged from the internet. Scan custom ports on the router, open its admin page, and check its certificate. Look up a hostname and an IPv4 address.
7. Turn on watch mode with a short interval, allow notifications, then join a new device and confirm the alert. Stay on a device page across an interval and confirm it isn't replaced. Run the Scan Network and Probe Host shortcuts, and export CSV and JSON with hiding on and off.

The Windows development environment cannot compile Apple frameworks or run an iOS simulator. Passing portable checks alone does not confirm an iOS build or device behavior.
