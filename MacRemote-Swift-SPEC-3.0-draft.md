# MacRemote: Native macOS Remote Desktop
## Technical and Product Specification · 3.0 draft

### 1. Goal and principles
Control a Mac from Safari on an iPhone or iPad, using a small Mac app and the Screen Sharing service built into macOS.

- **LAN first.** Everything works on the local network, with no account or external service.
- **Tailscale is optional.** It only adds access from outside. The app contains no Tailscale code.
- **One security path.** LAN and Tailscale use the same listener and the same checks.
- **No scripts.** Everything is set up in the app and in macOS or iOS settings.
- **Least code.** Add a feature, module or protocol only when something real needs it.

Minimum: macOS 14, on a patched release (section 6).

### 2. Behavior
- **Main window:** On/Off, the devices with their state, and Add a Device, which opens the setup steps as a sheet. The app has a Dock icon. Closing the window keeps it running in the menu bar.
- **Menu bar:** the same switch and devices for quick control, Reconnect, Add a Device and Open MacRemote, which lead to the window, and Quit.
- **Both:** a problem is shown with a button to the setting that fixes it. The toggle is disabled while a change is in progress.
- **Add a Device, steps 1 and 2:** AirDrop the certificate, then install and trust it on the phone. Once per device; both can be skipped, and are not needed for Tailscale.
- **Add a Device, step 3:** scan the QR code. It holds `https://<mac>.local:8443/#<one-time code>`. The page removes the code from the address bar and makes its own device key, which it saves in `localStorage` once the Mac accepts it.
- **Device control:** Disconnect ends the session. Remove also locks that device out until it scans a new code. Other devices are not affected.
- **Touch controls:** noVNC's own interface, with a small style sheet on top: touch keyboard, Mac modifier keys, clipboard and scaling. The ⌥ button sends Meta, because macOS reads VNC's Alt as Command. Settings that do nothing on a Mac are hidden. The screen works like a trackpad: one finger slides the pointer from where it is, and every tap clicks at the pointer, because things on the Mac are small on a phone. A tap followed at once by a slide holds the button. Two fingers right-click and scroll. `finger.js` does this, because noVNC itself clicks under the finger. Three-finger swipes press Control and an arrow key, the macOS shortcuts for Mission Control and switching desktops, because VNC cannot send trackpad gestures. If the Mac sends no pointer image, `pointer.js` provides an arrow.
- **Later connections:** open the bookmark, or scan the code under Reconnect. That code holds only the address, so it can be shown at any time: a device that was not added cannot use it. If Safari has cleared its storage, add the device again.
- **Login:** noVNC asks for the macOS user name and password every time. MacRemote does not store them. The form is marked up so that Safari can fill it from the Passwords app with Face ID or Touch ID.
- **One session:** a new authorized connection replaces the old one, so a dropped phone can always reconnect.
- **Off:** closes the listener and the active session. It does not turn off macOS Screen Sharing, because macOS has no supported way for an app to do that. While MacRemote is off and Screen Sharing is on, the window and the menu say so, with a link to its settings.

Out of scope until needed: launch at login, custom gestures, custom streaming, App Store distribution.

### 3. Components
```mermaid
flowchart LR
  subgraph phone["iPhone or iPad"]
    web["Safari: index.html + noVNC"]
  end
  subgraph mac["Mac"]
    subgraph app["MacRemote.app"]
      ui["Window and menu bar"] --> model["AppModel"]
      model --> gateway["Gateway"]
      model --> identity["Identity"]
      model --> devices["Devices"]
      gateway --> devices
      gateway --> bridge["VNCBridge"]
    end
    files[("Certificate + device list")]
    vnc["macOS Screen Sharing"]
    serve["Tailscale Serve (optional)"]
  end
  web -->|"LAN: HTTPS/WSS :8443"| gateway
  web -.->|"External: HTTPS/WSS :443"| serve
  serve -.->|"HTTPS localhost:8443"| gateway
  model --> files
  bridge -->|"TCP 127.0.0.1:5900"| vnc
```

| File | Responsibility |
|---|---|
| `MacRemoteApp.swift` | App start and the menu bar control |
| `MainView.swift`, `AddDeviceView.swift` | Main window and the guided setup |
| `AppModel.swift` | On/off state, macOS version check, saved devices |
| `Identity.swift` | Makes the certificate authority and renews the server certificate |
| `Devices.swift` | Pure logic: may this upgrade request connect, and as which device? |
| `Gateway.swift` | TLS listener, static files, WebSocket upgrade, the single session |
| `VNCBridge.swift` | Byte relay with backpressure |

Dependencies point one way. There are no protocols, because each part has one implementation.

### 4. Integration: connecting
```mermaid
sequenceDiagram
  actor User
  participant Web as Safari + noVNC
  participant GW as Gateway
  participant AP as Devices
  participant VB as VNCBridge
  participant VNC as Screen Sharing

  User->>Web: Scan QR code or open bookmark
  Web->>GW: GET / over HTTPS
  GW-->>Web: index.html + noVNC
  Web->>GW: WebSocket upgrade /ws with device key
  GW->>AP: Check Origin, Host, device key or one-time code
  alt Rejected
    AP-->>GW: Deny
    GW-->>Web: 403, port 5900 never contacted
  else Allowed
    AP-->>GW: Allow
    GW->>GW: Close previous session, if any
    GW-->>Web: 101 Switching Protocols
    GW->>VB: Start relay
    VB->>VNC: TCP connect 127.0.0.1:5900
    VNC-->>Web: Login challenge, via bridge
    User->>Web: macOS user name and password
    Web->>VNC: Login response, via bridge
    loop Until either side closes
      Web->>VNC: Input, via bridge
      VNC-->>Web: Screen updates, via bridge
    end
  end
```
The Tailscale path is identical. Serve only forwards the same requests to the Gateway.

### 5. State
```mermaid
stateDiagram-v2
  direction LR
  [*] --> Off
  Off --> On: turn on, checks pass
  Off --> Failed: checks fail
  On --> Off: turn off
  On --> Failed: listener error
  Failed --> Off: dismiss
  state On {
    direction LR
    [*] --> Ready
    Ready --> Connected: session starts
    Connected --> Ready: session ends
  }
```
`AppModel` is `@MainActor` and runs one change at a time. A new session that replaces an old one stays in Connected.

### 6. Security
**TLS.** On first start the app creates a certificate authority (CA) that lasts 20 years, and the phone trusts it once. The CA signs a server certificate for this Mac's `.local` name, valid for 825 days, the longest iOS accepts. The app replaces the server certificate when less than a year is left or when the Mac's name changes. The phone does not notice, because the CA stays the same.

The CA key must therefore stay on the Mac. It is limited in two ways:
- A critical name constraint allows only names ending in `.local`, so it cannot vouch for a website. It is not limited to one name, so that renaming the Mac does not mean trusting it again. A program that could use the key could imitate other `.local` devices to phones that trust it.
- The Secure Enclave creates and holds the key, so it cannot be copied to another computer. Macs without a Secure Enclave use a key file (mode 0600) in the app's container.

A separate Bonjour name for MacRemote was rejected: it would need the Local Network permission.

**Devices.** Each device makes its own 256-bit key. The Mac stores only its SHA-256 hash. A new device also needs the one-time code from the QR code: 128 random bits, kept in memory, replaced every 5 minutes, and dropped when it is used, when the step closes, or when MacRemote is switched off. noVNC sends both as WebSocket subprotocols: `["binary", "key.<device key>", "code.<code>"]`. `Web/main.js` adds them, because noVNC's interface has no setting for it. The server replies with `binary` only. The key never appears in a request URL, and because the browser does not attach it automatically, other sites cannot use it.

**Upgrade check.** All must pass before port 5900 is contacted:
1. The path is `/ws`.
2. `Origin` equals `https://` + `Host`.
3. The device key is known, or the request also has the current one-time code.

**Fixed rules**
- The bridge target is always `127.0.0.1:5900`.
- Never log keys, codes, headers or VNC data.
- Static files are loaded once from the app bundle, so a request can only match a known path. They are sent with a same-origin CSP, `frame-ancestors 'none'` and `no-referrer`.
- `main.js` fixes the host, port and path, so a link cannot point noVNC at another server.
- Buffers are bounded, and at most 64 connections are open. A connection that sends nothing for 30 seconds is closed; a ping every 10 seconds keeps live sessions open.
- No internet port forwarding.

**App permissions.** The app runs as the user in the App Sandbox, and never as root. `MacRemote.entitlements` lists everything it may do:

| Entitlement | Why |
|---|---|
| `network.server` | Accept phones on port 8443 |
| `network.client` | Connect to Screen Sharing on `127.0.0.1:5900` |

Its files are in its own sandbox container, which needs no entitlement, and neither does the Secure Enclave. Accepting connections does not need the Local Network permission. The app needs no Screen Recording, Accessibility or Full Disk Access permission, because Screen Sharing does that work.

**macOS Screen Sharing.** It listens on port 5900 on every interface, and macOS has no setting to limit it to the Mac itself. Blocking the port needs root, and a sandboxed app cannot install a helper that has it. So this is an accepted risk, reduced by:
- Refuse to start below macOS 14.8.9, 15.7.9 or 26.6.1 on those release lines. These fix CVE-2026-65400, an authentication bypass.
- Limit Screen Sharing to the required users, and turn off the separate VNC password.
- Turn Screen Sharing off on networks that are not trusted.

**Accepted risk.** A person who has an unlocked paired phone has its device key, but still needs the macOS login.

### 7. Optional external access
Install Tailscale on both devices, enable HTTPS certificates for the tailnet, then run once:
```sh
tailscale serve --bg --https=443 https+insecure://localhost:8443
```
`https+insecure` skips certificate validation only for the hop inside the Mac. Then scan the Tailscale QR code from the menu once. Do not use Tailscale Funnel, which is public.

To remove it:
```sh
tailscale serve --bg --https=443 off
```

### 8. Project structure
```text
MacRemote/
  MacRemote.xcodeproj
  MacRemote/
    MacRemoteApp.swift
    MainView.swift
    AddDeviceView.swift
    AppModel.swift
    Identity.swift
    Devices.swift
    Gateway.swift
    VNCBridge.swift
    Assets.xcassets       # app icon
    MacRemote.entitlements
  MacRemoteTests/
    DevicesTests.swift
    GatewayTests.swift
    VNCBridgeTests.swift
    WebPageTests.swift
  Web/
    index.html            # noVNC's page, slightly changed
    style.css             # the look, on top of noVNC's styles
    main.js               # device key and fixed settings
    arrows.js             # arrow keys and three-finger swipes
    finger.js             # one finger as a trackpad
    pointer.js            # the pointer, if the Mac sends none
    novnc/                # pinned release, unmodified
  .github/workflows/test.yml  # runs the tests on GitHub
  Makefile
  README.md
  THIRD_PARTY_NOTICES.md
```
Swift packages: `swift-nio`, `swift-nio-ssl` and `swift-certificates`. Commit the `Package.resolved` file that Xcode creates, which pins their versions. No Node and no web build step.

### 9. Files
In the app's container, at `~/Library/Containers/local.macremote.MacRemote/Data/Library/Application Support/MacRemote/`: `MacRemote Certificate.crt` for the phone, `authority.key` with the CA key as protected by the Secure Enclave, `server.pem` with the server certificate and its key (both mode 0600), and `devices.json`.

### 10. Acceptance
- **Device tests:** an unknown key, a used, replaced or cancelled code, a removed device, a wrong or missing Origin, and a wrong path are all rejected.
- **Gateway tests:** the real server with its real certificate, in front of a fake Screen Sharing.
- **Certificate tests:** renewing and renaming change the server certificate but not the CA.
- **Page tests:** `main.js` with a fake browser: pairing, reconnecting, a dead code, moving the pointer and three-finger swipes.
- **Bridge tests against a mock server:** bytes match in both directions, a slow client does not grow memory, and closing either side closes both.
- **Without Tailscale installed:** setup, connecting and reconnecting all work on the LAN.
- **Rejected requests** never open a connection to port 5900.
- **Off, Disconnect and Remove** end the active session within 1 second.
- **Real devices:** login, typing, drag, lock screen, multiple displays, and Safari going to the background and back.

### 11. Build order
1. **Spike, no Swift:** noVNC, an off-the-shelf bridge and a test certificate on a real iPhone. Confirm Safari accepts the certificate for both HTTPS and WSS, and that macOS login works. Test with temporary settings and switch it off afterwards, because it has no device check.
2. `Devices`, `Identity` and `VNCBridge`, with tests.
3. `Gateway` and the web page.
4. Main window, menu bar control and QR code.
5. Optional: check the Tailscale path, including that Serve keeps the original `Host` header.
6. Signing, Hardened Runtime and notarization, only if the app will be distributed.

### 12. References
- https://github.com/novnc/noVNC
- https://github.com/apple/swift-nio
- https://github.com/apple/swift-nio-ssl
- https://github.com/apple/swift-certificates
- https://support.apple.com/102390 (trusting a certificate on iOS)
- https://support.apple.com/103769 (iOS certificate requirements)
- https://tailscale.com/docs/reference/tailscale-cli/serve
