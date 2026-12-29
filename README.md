# MacRemote

Control your Mac from Safari or a Home Screen web app on iPhone, iPad or another Mac. MacRemote uses macOS Screen Sharing. On your home network, you need only the Mac app and a browser. [Tailscale](#away-from-home) is optional.

## First connection

1. **Build the Mac app.** Use Xcode 26 or later. Open `MacRemote.xcodeproj` and press **Run**, or run `make build` and open `dist/MacRemote.app`. MacRemote checks for macOS 14.8.9+, 15.7.9+, 26.6.1+ or a later major release.
2. **Enable Screen Sharing** in **System Settings → General → Sharing**. Limit access to the users who need it and leave the separate VNC password disabled.
3. **Switch on MacRemote → Add a Device**. AirDrop the certificate to your phone. Install the profile in Settings, then [enable full trust](https://support.apple.com/102390) in **General → About → Certificate Trust Settings**. Only trust a certificate received directly from your Mac.
4. **Scan the QR code** on the same network and sign in with your Mac username and password. The pairing link is private, works once and expires after five minutes. Keep the code screen open until connected.

Next time, open the bookmarked page or scan **Reconnect**. Only one device can be connected. A new connection replaces the previous one.

### Connect from another Mac

On the host, choose **Add a Device**. On the other Mac, open the certificate in Keychain Access, verify its source and set [trust for SSL](https://support.apple.com/guide/keychain-access/kyca11871/mac). On the host, choose **Copy Pairing Link**. Open the private link in Safari or Chrome on the other Mac. Use the mouse or trackpad and physical keyboard. The toolbar keeps **Mac keys** for shortcuts.

For a standalone client on macOS Sonoma or later, open the host address in Safari and choose [File → Add to Dock](https://support.apple.com/104996). Launch it from the Dock. If prompted, paste a fresh pairing link and choose **Pair and Connect**. The browser and Dock app can have separate pairings.

### Add to Home Screen

In Safari, choose **Share → Add to Home Screen**, enable **Open as Web App** if offered and tap **Add**. Launch MacRemote from the new icon.

If the web app asks to pair, open **Add a Device** on the Mac and skip to the code. Choose the same network address, select **Copy Pairing Link**, then paste it into **Pair and Connect** on the phone. Use Universal Clipboard or copy the QR link with the phone’s camera. Safari and the web app may have separate device entries.

### If the Mac is offline

Open the web app once while the Mac is reachable to save its offline screen. If you see **MacRemote unavailable**, wake the Mac, check the network and tap **Try Again**. Returning to the foreground also retries. Your pairing stays saved. If the Mac ended the session, reconnect manually.

On a first launch or after site data is cleared, Safari may show its own error until the Mac is reachable.

## Displays

| Mac setting | What you see |
|---|---|
| **Extended Desktop** (default) | A second monitor that stays attached between connections. Its size follows the available browser area as you rotate, fold or unfold the phone. |
| **Mirror Mac** | The whole Mac desktop scales automatically. Different screen proportions can leave black margins. |

The toolbar stays on the right. On the Duo, it sits below the right-hand status icons. In unfolded landscape, the desktop fills the screen behind it. Drag the toolbar button up or down to reposition it.

In Extended Desktop, tap **↔** above the floating toolbar to reach a window on the main display. Blue means the main display is selected. Tap again to return. The Mac pointer appears when it enters the selected screen.

For the Dock, choose **Bottom** and enable **Displays have separate Spaces** in System Settings → Desktop & Dock. Switching screens nudges the idle pointer to the bottom center once. If macOS keeps the Dock on the other screen, slide down against the bottom edge and pause.

**Both screens share one session.** The browser receives the combined desktop. Switching views gives no privacy isolation. Switching to Mirror Mac, turning off MacRemote or quitting removes the extra monitor. Apps stay open, but macOS may rearrange windows. Use Mission Control to find them.

## Live metrics

Under **Connected**, the Mac shows round-trip latency (ms), incoming VNC data across all displays (kb/s), and completed updates to the selected screen (fps). A static desktop can show 0 fps.

## Touch controls

| Action | Gesture |
|---|---|
| Move the pointer | Slide one finger like a trackpad. Taps click at the pointer. |
| Click, double-click or right-click | Tap once, twice or with two fingers |
| Drag | Tap, then immediately touch again and slide |
| Scroll | Slide two fingers |
| Mission Control or app windows | Swipe up or down with three fingers |
| Switch Spaces | Swipe left or right with three fingers |
| Keyboard, Mac keys, clipboard or settings | Tap the round display button. Choose ⌘ for Tab, Enter, Command, Option, Shift, Control and the four arrows. Tap a modifier to hold it, then tap again to release. |

## Troubleshooting

| Symptom | What to check |
|---|---|
| Cannot connect | Keep the Mac awake, check Screen Sharing and use the same local network. After a rename, scan the new address. |
| Certificate warning | Check the address and repeat the trust step. A replacement Mac needs its own certificate. |
| Pairing fails | Scan a fresh code. If browser data was cleared, remove the old device entry and pair again. |
| Both displays appear together | Choose **Settings → Retry Extended Desktop** on the phone. If the Mac reports an unavailable display, click **Retry** on the Mac. |
| Three-finger gestures do nothing | Check **Keyboard → Keyboard Shortcuts → Mission Control** or use ⌃ and an arrow in the toolbar. |

## Away from home

Install Tailscale on both devices, sign in and enable [tailnet HTTPS](https://tailscale.com/kb/1153/enabling-https). Certificate issuance makes the machine’s DNS name public. On the Mac, run [Tailscale Serve](https://tailscale.com/docs/reference/tailscale-cli/serve) in the background.

```sh
tailscale serve --bg --https=443 https+insecure://localhost:8443
```

Serve terminates HTTPS and skips certificate verification on the local hop to MacRemote. In **Add a Device**, skip to the code, choose **Tailscale**, enter the Mac’s `.ts.net` name and pair. Stop sharing through Serve with `tailscale serve --bg --https=443 off`. Avoid public Funnel access and router port forwarding.

## Access and removal

- **⋯ → Rename** changes the name shown on the Mac. The pairing and current connection stay active.
- **Disconnect** ends a session. **⋯ → Remove** revokes a device. Remove each Safari, Home Screen and Tailscale entry you want to revoke.
- **Closing the window** leaves MacRemote in the menu bar. Switching off or quitting leaves macOS Screen Sharing running independently on port 5900. Disable it in Sharing settings when no longer needed.
- **Reset** by quitting and deleting the [local app data](MacRemote-Swift-SPEC-3.0-draft.md#local-data). This clears pairings and certificates. For removal, also delete the app and remove the phone’s certificate profile under **Settings → General → VPN & Device Management**.

[Architecture and testing](MacRemote-Swift-SPEC-3.0-draft.md) · [Third-party components](THIRD_PARTY_NOTICES.md)
