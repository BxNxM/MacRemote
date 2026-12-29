# Third-party components

MacRemote ships its browser client locally. Xcode resolves the native packages using [Package.resolved](MacRemote.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved). No separate display driver or VNC server is required.

## Browser

| Component | Purpose | License |
|---|---|---|
| [noVNC 1.7.0](https://github.com/novnc/noVNC) | VNC protocol, Canvas display, keyboard and pointer input | [MPL 2.0 core and component notices](Web/novnc/LICENSE.txt) |
| pako, included with noVNC | Compressed framebuffer updates | [MIT](Web/novnc/vendor/pako/LICENSE) |

The noVNC notice lists BSD terms for HTML and CSS, SIL OFL for Orbitron and CC BY-SA for images. MacRemote’s page adapts the noVNC HTML. Local scripts and styles live outside `Web/novnc`.

## Swift packages

The following packages use Apache 2.0 at the package level. Links point to the upstream license files.

| Direct dependency | Purpose |
|---|---|
| [SwiftNIO 2.106.1](https://github.com/apple/swift-nio/blob/2.106.1/LICENSE.txt) | TCP connections, HTTP, WebSockets and test channels |
| [SwiftNIO SSL 2.39.1](https://github.com/apple/swift-nio-ssl/blob/2.39.1/LICENSE.txt) | TLS for HTTPS and secure WebSockets |
| [Swift Certificates 1.23.1](https://github.com/apple/swift-certificates/blob/1.23.1/LICENSE.txt) | X.509 certificate creation and validation |

Transitive packages provide cryptography and certificate encoding ([Swift Crypto 5.4.0](https://github.com/apple/swift-crypto/blob/5.4.0/LICENSE.txt), [Swift ASN.1 1.8.1](https://github.com/apple/swift-asn1/blob/1.8.1/LICENSE.txt)) and runtime utilities ([Atomics 1.3.1](https://github.com/apple/swift-atomics/blob/1.3.1/LICENSE.txt), [Collections 1.7.8](https://github.com/apple/swift-collections/blob/1.7.8/LICENSE.txt), [System 1.9.1](https://github.com/apple/swift-system/blob/1.9.1/LICENSE.txt)).

SwiftNIO SSL and Swift Crypto include [BoringSSL](https://boringssl.googlesource.com/boringssl/+/HEAD/LICENSE) source. Swift Crypto also credits [XKCP](https://github.com/XKCP/XKCP). Preserve the applicable upstream notices when distributing builds.

## Optional service

[Tailscale Serve](https://tailscale.com/docs/reference/tailscale-cli/serve) provides remote access through a tailnet. Users install and configure it separately. The app includes no Tailscale SDK.
