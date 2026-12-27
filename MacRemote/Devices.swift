import CryptoKit
import Foundation
import NIOHTTP1

/// A WebSocket upgrade request that comes from MacRemote's own page and carries a device key.
struct AccessRequest: Sendable {
    static let webSocketPath = "/ws"

    let deviceKey: String
    let code: String?
    let deviceName: String

    init?(path: String, headers: HTTPHeaders) {
        let hosts = headers["Host"]
        let origins = headers["Origin"]
        guard path == Self.webSocketPath,
              hosts.count == 1, origins.count == 1,
              origins[0].lowercased() == "https://" + hosts[0].lowercased()
        else { return nil }

        // Browsers cannot add headers to a WebSocket, so the page sends its secrets as subprotocols.
        let protocols = headers[canonicalForm: "Sec-WebSocket-Protocol"]
        func value(_ prefix: String) -> String? {
            protocols.first { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
        }
        guard let key = value("key."), key.utf8.count == 64 else { return nil }
        deviceKey = key
        code = value("code.")

        let agent = headers["User-Agent"].first ?? ""
        let kind = if agent.contains("iPhone") { "iPhone" }
            else if agent.contains("iPad") || agent.contains("Macintosh") { "iPad" }  // iPadOS says Macintosh
            else { "Device" }
        deviceName = hosts[0].lowercased().hasSuffix(".ts.net") ? kind + " (Tailscale)" : kind
    }
}

struct Device: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let name: String
    let keyHash: Data
    var lastUsed: Date
}

/// The devices that may connect, and the one-time code that adds another.
/// Only hashes are kept, so the saved list cannot be used to connect.
struct DeviceList: Sendable {
    private(set) var devices: [Device] = []
    private var codeHash: Data?

    init(devices: [Device] = []) {
        self.devices = devices
    }

    /// Replaces any earlier code.
    mutating func makeCode() -> String {
        let code = SymmetricKey(size: .bits128).withUnsafeBytes { bytes in
            bytes.map { String(format: "%02x", $0) }.joined()
        }
        codeHash = Self.hash(code)
        return code
    }

    mutating func cancelCode() {
        codeHash = nil
    }

    /// Returns the device that may connect. A valid code adds a new device, once.
    mutating func authorize(_ request: AccessRequest, now: Date = .now) -> Device? {
        let hasCode = codeHash != nil && request.code.map(Self.hash) == codeHash
        if hasCode { codeHash = nil }

        let keyHash = Self.hash(request.deviceKey)
        if let index = devices.firstIndex(where: { $0.keyHash == keyHash }) {
            devices[index].lastUsed = now
            return devices[index]
        }
        guard hasCode else { return nil }
        let device = Device(id: UUID(), name: unusedName(request.deviceName), keyHash: keyHash, lastUsed: now)
        devices.append(device)
        return device
    }

    mutating func remove(_ id: Device.ID) {
        devices.removeAll { $0.id == id }
    }

    private func unusedName(_ name: String) -> String {
        let names = [name] + (2...devices.count + 2).map { "\(name) \($0)" }
        return names.first { name in !devices.contains { $0.name == name } } ?? name
    }

    private static func hash(_ secret: String) -> Data {
        Data(SHA256.hash(data: Data(secret.utf8)))
    }
}
