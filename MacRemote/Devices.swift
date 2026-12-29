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
            else if agent.contains("Macintosh") && protocols.contains("mac-desktop") { "Mac" }
            else if agent.contains("iPad") || agent.contains("Macintosh") { "iPad" }
            else { "Device" }
        let client = protocols.contains("home-screen") ? kind + " Web App" : kind
        deviceName = hosts[0].lowercased().hasSuffix(".ts.net") ? client + " (Tailscale)" : client
    }
}

struct Device: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var name: String
    let keyHash: Data
    var lastUsed: Date
    var customName: String?

    var displayName: String { customName ?? name }
    var symbolName: String {
        if name.hasPrefix("Mac") { return "desktopcomputer" }
        return name.hasPrefix("iPad") ? "ipad" : "iphone"
    }
}

/// The devices that may connect, and the one-time code that adds another.
/// Only hashes are kept, so the saved list cannot be used to connect.
struct DeviceList: Sendable {
    private(set) var devices: [Device] = []
    static let codeLifetime = 300
    private var pairing: (hash: Data, expires: Date)?

    init(devices: [Device] = []) {
        self.devices = devices
    }

    /// Replaces any earlier code.
    mutating func makeCode(now: Date = .now) -> String {
        let code = SymmetricKey(size: .bits128).withUnsafeBytes { bytes in
            bytes.map { String(format: "%02x", $0) }.joined()
        }
        pairing = (Self.hash(code), now.addingTimeInterval(TimeInterval(Self.codeLifetime)))
        return code
    }

    mutating func cancelCode() {
        pairing = nil
    }

    /// Returns the device that may connect. A valid code adds a new device, once.
    mutating func authorize(_ request: AccessRequest, now: Date = .now) -> Device? {
        if let pairing, now >= pairing.expires { cancelCode() }
        let hasCode = pairing != nil && request.code.map(Self.hash) == pairing?.hash
        if hasCode { pairing = nil }

        let keyHash = Self.hash(request.deviceKey)
        if let index = devices.firstIndex(where: { $0.keyHash == keyHash }) {
            // Older clients identified desktop Safari as iPad. Keep any user-supplied label.
            if devices[index].name.hasPrefix("iPad"), request.deviceName.hasPrefix("Mac") {
                devices[index].name = unusedName(request.deviceName)
            }
            devices[index].lastUsed = now
            return devices[index]
        }
        guard hasCode else { return nil }
        let device = Device(id: UUID(), name: unusedName(request.deviceName), keyHash: keyHash, lastUsed: now)
        devices.append(device)
        return device
    }

    enum RenameError: LocalizedError {
        case missing, invalid, duplicate, saveFailed

        var errorDescription: String? {
            switch self {
            case .missing: "This device is no longer paired."
            case .invalid: "Enter a device name on one line."
            case .duplicate: "Another device already uses this name."
            case .saveFailed: "Couldn’t save the name. Try again."
            }
        }
    }

    mutating func rename(_ id: Device.ID, to proposedName: String) throws {
        guard let index = devices.firstIndex(where: { $0.id == id }) else { throw RenameError.missing }
        let name = proposedName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains(where: { $0.isNewline }) else { throw RenameError.invalid }
        guard !nameTaken(name, excluding: id) else { throw RenameError.duplicate }
        devices[index].customName = name == devices[index].name ? nil : name
    }

    mutating func remove(_ id: Device.ID) {
        devices.removeAll { $0.id == id }
    }

    private func nameTaken(_ name: String, excluding id: Device.ID? = nil) -> Bool {
        devices.contains { $0.id != id && $0.displayName.caseInsensitiveCompare(name) == .orderedSame }
    }

    private func unusedName(_ name: String) -> String {
        let names = [name] + (2...devices.count + 2).map { "\(name) \($0)" }
        return names.first { !nameTaken($0) } ?? name
    }

    private static func hash(_ secret: String) -> Data {
        Data(SHA256.hash(data: Data(secret.utf8)))
    }
}
