<p align="center">
  <img src="Web/macremote.png" width="82" alt="">
</p>

<h1 align="center">MacRemote</h1>

<p align="center"><strong>v0.9.0 · Release candidate</strong></p>

<p align="center">
  <strong>Control your Mac or give it a second screen.</strong><br>
  Run MacRemote on your Mac. Connect from a browser on your iPhone, iPad or another Mac.
</p>

<p align="center">
  <img src="media/mac-app.png" width="416" alt="Host Mac running MacRemote with Extended Desktop selected and an iPad connected">
  <img src="media/client-open.png" width="416" alt="Client device showing a note on the remote Mac desktop with the touch toolbar open">
</p>

<p align="center">
  <strong>Host Mac</strong> · Manage devices and displays.<br>
  <strong>Client device</strong> · Control the Mac from your browser.
</p>

> [!NOTE]
> MacRemote is a human-directed, AI-assisted project, designed and developed in collaboration with OpenAI Codex. Security and privacy are core design priorities. As with any remote access software, review the source code and use at your own risk.

<p align="center">
  <a href="#first-connection">Setup</a> ·
  <a href="#displays">Displays</a> ·
  <a href="#touch-controls">Gestures</a> ·
  <a href="#away-from-home">Tailscale</a>
</p>

## First connection

MacRemote uses built-in macOS Screen Sharing. Start on the **host Mac**, the computer you want to control.

1. **Build the app.** Open `MacRemote.xcodeproj` in Xcode 26 or later. Select the MacRemote app target and choose your team under **Signing & Capabilities**. Press **Run**, or run `make build` and open `dist/MacRemote.app`. MacRemote checks for macOS 14.8.9+, 15.7.9+, 26.6.1+ or a later major release.
2. **Enable Screen Sharing** in **System Settings → General → Sharing**. Limit access to the users who need it and leave the separate VNC password disabled. If you only use MacRemote, enable [VNC Protection](#vnc-protection) to restrict direct connections that bypass pairing.
3. **Switch on MacRemote** and choose **Add a Device**. AirDrop the certificate to your client device. Only trust a certificate received directly from your host Mac.

On an **iPhone or iPad**, install the profile in Settings, then [enable full trust](https://support.apple.com/102390) in **General → About → Certificate Trust Settings**. Scan the QR code on the same network and sign in with your host Mac username and password. To use a **Mac** as the client, [open the pairing link instead](#connect-from-another-mac).

The pairing link is private, works once and expires after five minutes. Keep the code screen open until connected. Next time, open the bookmarked page or use **Reconnect**. Only one device can be connected. A new connection replaces the previous one.

### Connect from another Mac

On the client Mac, open the certificate in Keychain Access, verify its source and set [trust for SSL](https://support.apple.com/guide/keychain-access/kyca11871/mac). On the host, choose **Copy Pairing Link**. Open the private link in Safari or Chrome on the other Mac. Use the mouse or trackpad and physical keyboard. The toolbar keeps **Mac keys** for shortcuts.

For a standalone client on macOS Sonoma or later, open the host address in Safari and choose [File → Add to Dock](https://support.apple.com/104996). Launch it from the Dock. If prompted, paste a fresh pairing link and choose **Pair and Connect**. The browser and Dock app can have separate pairings.

### Add to Home Screen

In Safari, choose **Share → Add to Home Screen**, enable **Open as Web App** if offered and tap **Add**. Launch MacRemote from the new icon.

If the web app asks to pair, open **Add a Device** on the Mac and skip to the code. Choose the same network address, select **Copy Pairing Link**, then paste it into **Pair and Connect** on the phone. Use Universal Clipboard or copy the QR link with the phone’s camera. Safari and the web app may have separate device entries.

### If the Mac is offline

Open the web app once while the Mac is reachable to save its offline screen. If you see **MacRemote unavailable**, wake the Mac, check the network and tap **Try Again**. Returning to the foreground also retries. Your pairing stays saved. If the Mac ended the session, reconnect manually.

On a first launch or after site data is cleared, Safari may show its own error until the Mac is reachable.

## Displays

| Host Mac setting | What the client sees |
|---|---|
| **Extended Desktop** (default) | The second display stays attached between sessions while MacRemote is on. Its size follows the available browser area as you rotate, fold or unfold the phone. |
| **Mirror Mac** | The whole Mac desktop scales automatically. Different screen proportions can leave black margins. |

**Both screens share one session.** The browser receives the combined desktop. Switching views does not hide the other display from the client. Switching to Mirror Mac, turning off MacRemote or quitting removes the extra monitor. Apps stay open, but macOS may rearrange windows. Use Mission Control to find them.

### Virtual display technology

Extended Desktop uses a small [Objective-C bridge](MacRemote/VirtualMonitor.m) to create and resize a virtual monitor on the host Mac through Apple’s CoreGraphics `CGVirtualDisplay` API. No third-party display driver is required.

> [!IMPORTANT]
> Apple does not document `CGVirtualDisplay`, so future macOS updates could affect Extended Desktop. If it becomes unavailable, select **Mirror Mac**. It uses built-in macOS Screen Sharing and does not depend on the virtual display API.

### Laptop mode on iPhone Duo

Partially fold the phone with the hinge horizontal. When Safari reports two stacked screen regions, the desktop fits above the hinge and the lower half becomes a trackpad. Tap **Keyboard** to type or **Mac keys** for shortcuts. Unfold to return to the full view.

For automatic fold detection, enable **Device Posture API** and **Viewport Segments API** in **Settings → Apps → Safari → Advanced → Feature Flags** ([Safari 27.1](https://webkit.org/blog/18486/)).

Without fold detection, open the Home Screen web app full screen on the Duo’s inner display in portrait and tap **Keyboard** in the toolbar. The desktop fits in the upper half until you dismiss the keyboard, even when the phone is flat. iOS controls the keyboard’s size and position.

## Client toolbar

Tap the round **↓** display button on the right to open or close the toolbar. It turns blue when open. Drag it up or down to reposition it. On the Duo, it sits below the right-hand status icons.

In Extended Desktop, the **↔** display switch sits above the toolbar. Tap it to reach a window on the main display. **A blue ↔ means you’re viewing the main display.** Tap again to return to the extended desktop. The Mac pointer appears when it enters the selected screen.

<p align="center">
  <img src="media/client-closed.png" width="560" alt="Client device with the toolbar closed. The display switch remains above the toolbar button on the right.">
</p>

**Dock placement** depends on macOS. On the host, choose **Bottom** and enable **Displays have separate Spaces** in **System Settings → Desktop & Dock**. When you switch displays, MacRemote tries to reveal the Dock by moving the idle pointer to the bottom center once. If the Dock stays on the other screen, slide down against the bottom edge and pause.

## Touch controls

On an iPhone or iPad, use the screen like a trackpad. Slide one finger to move the pointer, then tap anywhere to click where the pointer is.

**Pinch to zoom** from 100% to 300% around your fingers. The Mac’s resolution stays the same. Move the pointer toward an edge to pan, or double-tap with two fingers to return to full view. Switching displays or resizing the viewing area also resets zoom.

<p align="center">
  <img src="media/gestures.png" width="720" alt="Client touch gestures for pointer control, scrolling, zooming in and out, resetting zoom, and switching windows and Spaces. Text instructions follow.">
</p>

<details>
<summary>Gesture instructions and Mac keyboard shortcuts</summary>

| Action | Gesture |
|---|---|
| Move the pointer | Slide one finger like a trackpad. Taps click at the pointer. |
| Click, double-click or right-click | Tap once, twice or with two fingers |
| Drag | Tap, then immediately touch again and slide |
| Scroll | Slide two fingers |
| Zoom in or out | Spread or pinch two fingers on the desktop or laptop trackpad |
| Reset zoom | Double-tap with two fingers |
| Mission Control or app windows | Swipe up with three fingers for Mission Control or down for app windows |
| Switch Spaces | Swipe left or right with three fingers |
| Keyboard, Mac keys, clipboard or settings | Tap the round display button. Choose ⌘ for Tab, Enter, Command, Option, Shift, Control and the four arrows. Tap a modifier to hold it, then tap again to release. |

</details>

## Host controls and live metrics

On the host Mac, open MacRemote in the menu bar to check the connection, disconnect a device or pair another one.

<p align="center">
  <img src="media/mac-menu.png" width="460" alt="Host Mac menu bar showing paired devices, live metrics and VNC Protection set to On">
</p>

Under **Connected**, the Mac shows round-trip latency (ms), VNC data received by the client across all displays (kb/s), and completed updates to the selected screen (fps). A static desktop can show 0 fps.

## Away from home

Install Tailscale on both devices, sign in and enable [tailnet HTTPS](https://tailscale.com/kb/1153/enabling-https). Certificate issuance makes the machine’s DNS name public. On the Mac, run [Tailscale Serve](https://tailscale.com/docs/reference/tailscale-cli/serve) in the background.

```sh
tailscale serve --bg --https=443 https+insecure://localhost:8443
```

Serve terminates HTTPS and skips certificate verification on the local hop to MacRemote. In **Add a Device**, skip to the code, choose **Tailscale**, enter the Mac’s `.ts.net` name and pair. Stop sharing through Serve with `tailscale serve --bg --https=443 off`. Avoid public Funnel access and router port forwarding.

## VNC Protection

Direct Screen Sharing connections bypass MacRemote’s pairing. VNC Protection asks macOS to accept them only from the Mac itself. MacRemote already connects this way.

| TCP port | Purpose |
|---|---|
| 8443 | MacRemote serves the browser client and carries encrypted sessions. |
| 5900 | MacRemote connects to macOS Screen Sharing at `127.0.0.1`. |
| 443 | Optional [Tailscale Serve](#away-from-home) forwards tailnet connections to port 8443. |

While Screen Sharing is on, the window and menu bar show **VNC Protection: On**, **Off** or **Unknown**. This reports the saved setting. To change it, click the status, copy the desired command and run it in Terminal with an administrator password.

```sh
# Turn on
sudo defaults write /Library/Preferences/com.apple.RemoteManagement.plist VNCOnlyLocalConnections -bool yes

# Turn off
sudo defaults write /Library/Preferences/com.apple.RemoteManagement.plist VNCOnlyLocalConnections -bool no
```

Allow a few seconds for the change, then return to MacRemote to refresh the status. The setting belongs to macOS, so it stays when MacRemote is off, quit or deleted.

- **What it restricts.** Direct VNC connections from other devices, including over Tailscale. MacRemote over Tailscale Serve uses the local connection.
- **What stays open.** Apps on the Mac and tunnels such as SSH can still reach Screen Sharing.
- **Check it.** The status shows the setting, not a test of the block. Try a VNC app from another device after turning it on and after macOS updates. Apple does not document this setting, but [Edovia describes it](https://help.edovia.com/en/screens-5/how-to/disable-remote-screen-sharing) for its Screens app.

## Troubleshooting

| Symptom | What to check |
|---|---|
| Cannot connect | Keep the Mac awake, check Screen Sharing and use the same local network. If you renamed the host Mac, use its new address. |
| Another VNC app cannot connect | [VNC Protection](#vnc-protection) may be on. |
| VNC Protection is Unknown | MacRemote could not determine the setting. The popover offers both commands. Verify the result from another device. |
| Certificate warning | Check the address and repeat the trust step. A replacement Mac needs its own certificate. |
| Pairing fails | Scan a fresh code. If browser data was cleared, remove the old device entry and pair again. |
| Both displays appear together | Choose **Settings → Retry Extended Desktop** on the phone. If the Mac reports an unavailable display, click **Retry** on the Mac. |
| Three-finger gestures do nothing | Check **Keyboard → Keyboard Shortcuts → Mission Control** or use ⌃ and an arrow in the toolbar. |

## Access and removal

- **⋯ → Rename** changes the name shown on the Mac. The pairing and current connection stay active.
- **Disconnect** ends a session. **⋯ → Remove** revokes a device. Remove each browser, web app and Tailscale entry you want to revoke.
- **Closing the window** leaves MacRemote in the menu bar. Switching off or quitting leaves macOS Screen Sharing running independently on port 5900. Disable it in Sharing settings when no longer needed, or [block direct access](#vnc-protection).
- **Reset the host** by quitting and deleting the [local app data](ARCHITECTURE.md#local-data). This clears host pairings and certificates. Pair again and trust the new certificate for local connections.
- **Uninstall** by deleting the app and its local data. Stop [Tailscale Serve](#away-from-home) if configured for MacRemote. macOS keeps the VNC Protection setting. Turn it off only if you want to restore direct VNC access.
- **Remove client trust.** On iPhone or iPad, remove the MacRemote profile under **Settings → General → VPN & Device Management**. On a client Mac, use Keychain Access to delete the MacRemote certificate for that host.

[Architecture and testing](ARCHITECTURE.md) · [Third-party components](THIRD_PARTY_NOTICES.md)
