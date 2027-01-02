# MacRemote architecture

MacRemote is a sandboxed Swift 6 app that connects a browser to the Mac’s built-in Screen Sharing service. One paired client controls the current desktop at a time.

## Components

| Layer | Technology and responsibility |
|---|---|
| Mac interface | SwiftUI and Observation drive the window, menu bar and device list. Core Image creates QR codes. |
| Access | `AppModel` coordinates startup and shutdown. `DeviceList` checks pairing. `Identity` uses CryptoKit and Swift Certificates for local trust. |
| Transport | `Gateway` serves bundled files over HTTPS. SwiftNIO and NIOSSL handle TLS and WebSockets. `VNCBridge` relays bytes with backpressure. |
| Displays | `DisplaySession` owns the monitor and tracks the pointer. `VirtualMonitor.m` isolates the undocumented CoreGraphics API behind an Objective-C bridge. |
| Browser | HTML, CSS and JavaScript wrap noVNC. Canvas renders the desktop. Touch gestures, a floating toolbar and a web manifest support Safari and Home Screen use. |

[Dependencies and licenses](THIRD_PARTY_NOTICES.md) · [Setup and controls](README.md)

## Connection sequence

```mermaid
sequenceDiagram
    participant B as Browser
    participant G as MacRemote
    participant S as Screen Sharing
    B->>G: HTTPS GET / on port 8443
    G-->>B: Bundled client
    B->>G: WSS /ws with device key and optional code
    alt Device accepted
        G->>S: Open loopback connection on port 5900
        B->>G: Mac login and input
        G->>S: Relay VNC messages
        S-->>G: Login result and framebuffer
        G-->>B: Forward VNC responses
        opt Extended Desktop after login
            B->>G: Request viewport size
            G-->>B: Display regions and pointer updates
        end
    else Device rejected
        G-->>B: Refuse upgrade
    end
```

The startup check separately probes Screen Sharing. A successful WebSocket upgrade replaces the previous connection, before macOS authenticates the user. **Connected** describes the transport. The Mac login remains a separate step.

- **Pairing.** The page removes the QR fragment and sends the one-time code and device key as WebSocket subprotocols. The gateway checks the path, HTTPS origin against Host and device authorization. Codes expire after five minutes, on use, on replacement or when the setup step closes.
- **Reconnect.** The browser saves a random 256-bit key in local storage after the upgrade. The Mac stores a SHA-256 digest. Different origins and standalone web apps can have separate keys.
- **Session.** Binary frames carry VNC. Text frames carry display controls after successful Apple Remote Desktop authentication. Request zero subscribes to mode changes. Later IDs associate replies with the current resize.
- **Metrics.** The host measures WebSocket ping round trips every three seconds. The client reports incoming VNC payload bits per second across all displays and completed framebuffer updates intersecting the selected viewport, roughly once a second. These readings do not change compression or image quality.

## Offline recovery

`service-worker.js` tries the network first for app launches. After six seconds, a network failure or a 5xx response, it serves the saved recovery page. Only `offline.html`, `offline.css` and `offline.js` enter its cache. Bump the worker’s cache version when changing those files.

Retry checks the live manifest without caching. A cold launch reloads the client, while an existing page reconnects through noVNC. A reachable Mac that ended a session requires a manual retry so switching devices does not trigger a competing connection.

## Display lifecycle

Extended Desktop starts at 1920 × 1080 when MacRemote switches on. The browser requests twice its usable CSS dimensions, preserving aspect ratio within 480–4096 pixels per side and 8,294,400 pixels total. Resize events settle for 450 ms. Hidden pages defer requests. Text input also defers resizing except during laptop mode and when leaving it.

The client matches the combined framebuffer against logical bounds, uniform 2× bounds or a Retina panel beside a 1× virtual monitor. The selected noVNC viewport drives both drawing and input. The Mac samples pointer position at up to 30 Hz and sends changes in logical desktop coordinates.

- **Switching displays** selects another region of the same stream and resets zoom. When the pointer has been idle, the client can send a short downward movement to request the Dock.
- **Laptop mode** uses two stacked viewport segments for the desktop and trackpad. Without fold data, the full-screen Home Screen client recognizes the Duo’s 669 × 951 portrait layout and fits the desktop above the midpoint while the remote keyboard has focus.
- **Touch input** distinguishes parallel two-finger scrolling from a pinch. Scrolling sends wheel steps with acceleration and optional momentum. Zoom scales the local canvas from 100% to 300% and pans near the pointer. It never requests a new Mac resolution.

| Event | Result |
|---|---|
| Client disconnects | Pointer updates stop. The extra monitor and its last size remain. |
| Creation fails | Mirror Mac remains available. The saved preference survives. |
| Resize fails | Fit the existing monitor. If no layout matches within six seconds, show all displays and offer retry. |
| Mirror Mac, shutdown or listener failure | Release the extra monitor. Window placement is up to macOS. |

**Compatibility limits.** The browser receives all displays. Mixed-density matching covers one physical panel and one virtual monitor. A macOS update can change the private display API. A noVNC update can change the internal clipping, scaling or cursor methods used by the client.

## VNC Protection

Direct connections to port 5900 bypass MacRemote’s pairing. The macOS preference `VNCOnlyLocalConnections` in `/Library/Preferences/com.apple.RemoteManagement.plist` requests loopback-only Screen Sharing. `VNCBridge` always connects to `127.0.0.1`. MacRemote reads the preference and copies a command for an administrator to run in Terminal.

| Stored value | Status |
|---|---|
| `true` or numeric `1` | On |
| `false`, numeric `0`, missing key or missing file | Off |
| Unreadable file or value that cannot be cast to Bool | Unknown. Both commands are offered. |

`AppModel` reads the file when the window or menu opens, MacRemote changes state or becomes active, and the VNC Protection popover opens. The status does not prove that the block works.

**Limits.** macOS handles enforcement. The sandboxed app has no privileged helper. Apple does not document the setting, so check direct access again after macOS updates. Local apps and tunnels can still reach Screen Sharing.

## Local data

The app has sandboxed network client and server entitlements, plus read-only access to the one macOS file that [VNC Protection](#vnc-protection) checks. It checks the macOS version before starting the listener. Screen Sharing remains independently accessible while enabled, unless [VNC Protection](#vnc-protection) is on. See [Apple’s Screen Sharing security update](https://support.apple.com/en-us/148170).

App data lives in `~/Library/Containers/local.macremote.MacRemote/Data/Library/Application Support/MacRemote/`. The display preference lives in UserDefaults.

| File | Contents |
|---|---|
| `MacRemote Certificate.crt` | Public local certificate authority with a DNS name constraint for `local` |
| `authority.key` | Secure Enclave key representation when available, otherwise a software signing key |
| `server.pem` | Host certificate and exportable server private key |
| `devices.json` | Device IDs, labels, key digests and last-use dates |

Keep both key files private. They use mode 0600. Startup checks certificate renewal and hostname changes. A replacement authority requires renewed trust on the phone.

## Verification

Run `make test` or **⌘U** in Xcode. Swift Testing covers access, certificate renewal, gateway connections, relay behavior and display geometry. JavaScriptCore tests client logic with a simulated browser. Gateway integration tests require local sockets.

Before release or a noVNC update, check the following on a Mac and phone.

1. Pair in Safari, from the Home Screen and from another Mac. Check offline recovery, reconnect, replace a session and revoke its key.
2. Test Pro and Pro Max in both orientations. On Duo, check laptop mode, keyboard fallback, unfolding and split view. Check the safe areas and toolbar.
3. Move the Mac pointer across displays. Switch views, click near each corner and drag a window. Check two-finger scrolling, pinch zoom and reset. Confirm zoom leaves the virtual resolution unchanged.
4. Check Mirror Mac, unavailable displays and recovery. If supporting Tailscale, verify Serve separately.
5. Turn VNC Protection on. From another device, check that a VNC app cannot connect directly over Wi-Fi, and over Tailscale if supported, while MacRemote can. Restart the Mac and repeat. Turn it off and check that direct access returns. Check that the status follows each change.
