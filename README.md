# MacRemote

Use your Mac from Safari on an iPhone or iPad. Switch it on, scan a code, and log in. There is no app to install on the phone, and no script to run on the Mac.

It works on your home network by itself. [Tailscale](https://tailscale.com) is optional, for reaching your Mac when you are away.

## How it works

```text
Safari on the phone ──HTTPS──▶ MacRemote ──▶ macOS Screen Sharing
```

macOS already includes a screen sharing server. MacRemote adds what a phone needs to use it safely:

- a web page with touch controls, based on [noVNC](https://github.com/novnc/noVNC)
- encryption, using a certificate made on your Mac that each phone trusts once
- a list of allowed devices, checked before anything reaches Screen Sharing

A device needs to be on that list, and you still log in with your macOS user name and password.

## Requirements

- A Mac on macOS 14.8.9, 15.7.9, 26.6.1 or later. Older releases have a serious Screen Sharing flaw (CVE-2026-65400), so MacRemote will not start on them.
- Xcode 26 or later, to build the app.
- An iPhone or iPad with a current version of Safari.

## Set up

1. **Build the app.** Run `make build`, move `dist/MacRemote.app` to your Applications folder, and open it. Or open `MacRemote.xcodeproj` in Xcode and press **Run**. Its window opens, and a display icon appears in the menu bar for quick control.
2. **Switch it on.** If Screen Sharing is off, MacRemote offers a button to its settings. Allow only the users who need it, and leave the VNC password option off.
3. **Choose Add a Device** in the window and follow the three steps:
   - **Send the certificate** to the phone with AirDrop.
   - **Trust this Mac.** In Settings on the phone, install the certificate, then switch it on under **General > About > Certificate Trust Settings**.
   - **Scan to connect.** Scan the code with the phone's camera, and log in with your macOS user name and password.

You trust the certificate once per phone. MacRemote renews what is behind it by itself, and renaming the Mac does not affect it. It only works for names on your home network that end in `.local`, never for websites.

## Use it

Next time, choose **Reconnect** in MacRemote and scan the code, or bookmark the page on the phone and open that. Then log in. If Safari offers to save the login, accept, and Face ID or Touch ID can fill it in from then on. You can also add it yourself in the Passwords app.

| To do this | Do this |
|---|---|
| Move the pointer | Move one finger. The pointer stays visible above and to the left of it |
| Click, right-click | Tap with one finger, tap with two fingers. In the place where you just moved the pointer, this clicks at the pointer; anywhere else, where you tap |
| Select text, or move windows and files | Tap, then touch again right away and drag |
| Scroll | Move two fingers |
| See all windows (Mission Control), or the current app's windows | Swipe up or down with three fingers |
| Switch between desktops | Swipe left or right with three fingers |
| Type, or use ⌘ ⌥ ⌃ ⇥ ⎋, the arrow keys and the clipboard | Open the toolbar at the edge of the phone's screen. Tap ⌘, ⌥ or ⌃ to hold it, and again to let go |
| See who is connected | Open the window, or click the menu bar icon; the icon also changes while a device is connected |
| End a session | **Disconnect**, next to the device. It may connect again |
| Lock a device out, for example if it is lost | **⋯ > Remove**, next to the device |
| Switch to another device | Connect with it; it replaces the first one |
| Stop all access through MacRemote | Switch it off, or quit it. Closing the window keeps it running in the menu bar |

## Away from home (optional)

1. Install Tailscale on the Mac and the phone, and sign in on both.
2. Turn on [HTTPS certificates](https://tailscale.com/kb/1153/enabling-https) for your tailnet. This lists the Mac's Tailscale name in a public log.
3. On the Mac, run:
   ```sh
   tailscale serve --bg --https=443 https+insecure://localhost:8443
   ```
   `https+insecure` only affects the hop inside your Mac. The connection from the phone is still fully checked.
4. In **Add a Device**, skip to the code, choose **Tailscale**, enter the Mac's `ts.net` name, and scan the code.

To stop it, run `tailscale serve --bg --https=443 off`. Do not use Tailscale Funnel: it is open to the whole internet.

## Security

- **Each device has its own key.** It is made on the device, and the Mac keeps only a fingerprint of it.
- **The code works once** and changes every 5 minutes. Do not show it to others.
- **The certificate's key cannot leave your Mac.** The Secure Enclave protects it, on every Mac that has one.
- **MacRemote has few permissions.** It runs in the macOS App Sandbox, without administrator rights. It can use the network and its own folder, and cannot read your other files.
- **Never forward ports** on your router to MacRemote or Screen Sharing.
- **Screen Sharing is a separate way in.** While it is on, other devices on your network can reach its login on port 5900, even when MacRemote is off. macOS lets only you switch it, so MacRemote reminds you when it is still on. Use a strong macOS password, and turn Screen Sharing off on networks you do not trust.

## Files and removal

MacRemote keeps its certificate, keys and device list in one private folder:

`~/Library/Containers/local.macremote.MacRemote/Data/Library/Application Support/MacRemote/`

Do not share `server.pem` or `authority.key`. `MacRemote Certificate.crt` is public.

- **Start over:** quit MacRemote, delete that folder, and add your devices again.
- **Remove completely:** also delete the app, and turn off Screen Sharing if you do not need it.
- **On each phone:** delete the old certificate in **Settings > General > VPN & Device Management**.

## If something goes wrong

| Problem | Try this |
|---|---|
| "Turn on Screen Sharing" | Turn it on in Sharing settings, then switch MacRemote on again |
| Safari says the connection is not private | Repeat **Trust this Mac**, including Certificate Trust Settings |
| Three-finger swipes do nothing | On the Mac, check **Keyboard > Keyboard Shortcuts > Mission Control** in System Settings. If the phone takes the swipe for itself, tap ⌃ and then an arrow in the toolbar |
| The phone cannot find the Mac | Use the same network, not a guest network, and keep the Mac awake |
| "This code no longer works" | Scan the code that MacRemote shows now |
| The phone asks you to add it again | Safari cleared its data. Remove the old entry, then add the device |
| It stopped working after renaming the Mac | The address has changed. Choose **Add a Device**, skip to the code, and scan it. There is no need to trust the certificate again |
| It stopped working after moving to a new Mac | The new Mac has its own certificate; add the device from the start |

## For developers

Press **⌘U** in Xcode to run the tests, or run `make test`. GitHub runs them for every pull request and every push to `main`. The design and security decisions are in [the specification](MacRemote-Swift-SPEC-3.0-draft.md).

| Part | What it does |
|---|---|
| `MacRemoteApp.swift` | App start and the menu bar control |
| `MainView.swift`, `AddDeviceView.swift` | Main window and the guided setup |
| `AppModel.swift` | On/off state, startup checks, saved devices |
| `Identity.swift` | Makes and renews the certificates |
| `Devices.swift` | Decides who may connect |
| `Gateway.swift` | HTTPS server and the single session |
| `VNCBridge.swift` | Passes data between the phone and Screen Sharing |
| `MacRemote.entitlements` | Everything the app is allowed to do |
| `Web/` | The page, its style, and an unmodified copy of noVNC |

To update noVNC, replace the contents of `Web/novnc` with `app`, `core`, `vendor`, `package.json` and `LICENSE.txt` from the new release. Then compare its `vnc.html` with `Web/index.html`, which differs only in the title, the `<base>` line, `style.css`, `main.js`, the login form, the Mac keys and the hidden settings. Check that the pointer is still an arrow: `pointer.js` replaces an image inside noVNC.

Third-party licenses are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
