import Foundation
import NIOHTTP1
import Testing

struct DevicesTests {
    private let phoneKey = String(repeating: "a1", count: 32)
    private let otherKey = String(repeating: "b2", count: 32)

    private func request(
        path: String = "/ws",
        host: String? = "mac.local:8443",
        origin: String? = "https://mac.local:8443",
        key: String? = String(repeating: "a1", count: 32),
        code: String? = nil,
        homeScreen: Bool = false,
        desktopMac: Bool = false,
        agent: String = "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X)"
    ) -> AccessRequest? {
        var headers = HTTPHeaders([("User-Agent", agent)])
        if let host { headers.add(name: "Host", value: host) }
        if let origin { headers.add(name: "Origin", value: origin) }
        var protocols = ["binary", key.map { "key." + $0 }, code.map { "code." + $0 }].compactMap { $0 }
        if homeScreen { protocols.append("home-screen") }
        if desktopMac { protocols.append("mac-desktop") }
        headers.add(name: "Sec-WebSocket-Protocol", value: protocols.joined(separator: ", "))
        return AccessRequest(path: path, headers: headers)
    }

    private func connect(_ list: inout DeviceList, key: String? = nil, code: String? = nil) -> Device? {
        request(key: key ?? phoneKey, code: code).flatMap { list.authorize($0) }
    }

    @Test func acceptsHomeAndTailscaleAddresses() {
        #expect(request()?.deviceName == "iPhone")
        #expect(request(homeScreen: true)?.deviceName == "iPhone Web App")
        #expect(request(key: nil, homeScreen: true) == nil)
        #expect(request(host: "mac.tail.ts.net", origin: "https://mac.tail.ts.net")?.deviceName == "iPhone (Tailscale)")
        #expect(request(agent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)")?.deviceName == "iPad")
    }

    @Test func macBrowserAndDockUseDesktopNamesAndIcons() throws {
        let agent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)"
        var list = DeviceList()
        let browser = try #require(request(code: list.makeCode(), desktopMac: true, agent: agent))
        let browserDevice = list.authorize(browser)
        let mac = try #require(browserDevice)
        #expect(mac.displayName == "Mac" && mac.symbolName == "desktopcomputer")
        let app = try #require(request(host: "mac.tail.ts.net", origin: "https://mac.tail.ts.net",
                                       key: otherKey, code: list.makeCode(), homeScreen: true,
                                       desktopMac: true, agent: agent))
        let appDevice = list.authorize(app)
        let dock = try #require(appDevice)
        #expect(dock.displayName == "Mac Web App (Tailscale)")
        #expect(dock.symbolName == "desktopcomputer")
        #expect(list.devices.count == 2)
    }

    @Test(arguments: [true, false])
    func previousMacPairingKeepsItsKeyAndOptionalLabel(renamed: Bool) throws {
        let agent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)"
        var list = DeviceList()
        let old = try #require(request(code: list.makeCode(), agent: agent))
        let oldDevice = list.authorize(old)
        let original = try #require(oldDevice)
        #expect(original.symbolName == "ipad")
        if renamed { try list.rename(original.id, to: "Desk") }
        let current = try #require(request(desktopMac: true, agent: agent))
        let currentDevice = list.authorize(current)
        let mac = try #require(currentDevice)
        #expect(mac.id == original.id && mac.keyHash == original.keyHash)
        #expect(mac.displayName == (renamed ? "Desk" : "Mac"))
        #expect(mac.symbolName == "desktopcomputer")
        #expect(list.devices.count == 1)
    }

    @Test func rejectsOtherPagesAndPaths() {
        #expect(request(origin: nil) == nil)
        #expect(request(host: nil) == nil)
        #expect(request(origin: "https://evil.example") == nil)
        #expect(request(origin: "http://mac.local:8443") == nil)
        #expect(request(origin: "null") == nil)
        #expect(request(path: "/") == nil)
        #expect(request(path: "/ws/x") == nil)
        #expect(request(key: nil) == nil)
        #expect(request(key: "short") == nil)
    }

    @Test func aCodeAddsOneDevice() throws {
        var list = DeviceList()
        let code = list.makeCode()
        #expect(code.utf8.count == 32)
        let phone = try #require(connect(&list, code: code))
        #expect(connect(&list, key: otherKey, code: code) == nil)
        #expect(connect(&list)?.id == phone.id)
        #expect(list.devices.count == 1)
    }

    @Test func codeExpiresEvenIfTheSetupWindowHasNotRefreshed() throws {
        var list = DeviceList()
        let start = Date.now
        let expired = try #require(request(code: list.makeCode(now: start)))
        #expect(list.authorize(expired, now: start.addingTimeInterval(300)) == nil)
        let fresh = try #require(request(code: list.makeCode(now: start)))
        #expect(list.authorize(fresh, now: start.addingTimeInterval(299)) != nil)
    }

    @Test func rejectsUnknownDevicesAndDeadCodes() {
        var list = DeviceList()
        #expect(connect(&list) == nil)
        let replaced = list.makeCode()
        let cancelled = list.makeCode()
        #expect(connect(&list, code: replaced) == nil)
        list.cancelCode()
        #expect(connect(&list, code: cancelled) == nil)
        #expect(list.devices.isEmpty)
    }

    @Test func renameSurvivesReloadAndReconnectWithoutChangingPairing() throws {
        var list = DeviceList()
        let code = list.makeCode()
        let phone = try #require(connect(&list, code: code))
        let original = try JSONEncoder().encode(list.devices)
        #expect(!String(decoding: original, as: UTF8.self).contains("customName"))
        list = DeviceList(devices: try JSONDecoder().decode([Device].self, from: original))
        try list.rename(phone.id, to: "  Marcell’s Duo  ")
        #expect(list.devices.first?.lastUsed == phone.lastUsed)
        let saved = try JSONEncoder().encode(list.devices)
        var restored = DeviceList(devices: try JSONDecoder().decode([Device].self, from: saved))
        let returning = try #require(connect(&restored))
        #expect(returning.displayName == "Marcell’s Duo")
        #expect(returning.id == phone.id && returning.keyHash == phone.keyHash)
        #expect(returning.name == "iPhone")
        let nextCode = restored.makeCode()
        #expect(connect(&restored, key: otherKey, code: nextCode)?.displayName == "iPhone")
    }

    @Test func renameKeepsDeviceNamesDistinct() throws {
        var list = DeviceList()
        let first = list.makeCode()
        let phone = try #require(connect(&list, code: first))
        try list.rename(phone.id, to: "IPHONE 2")
        let second = list.makeCode()
        let other = try #require(connect(&list, key: otherKey, code: second))
        try list.rename(other.id, to: "iPhone")
        for invalid in ["  ", "First\nSecond", " iPhone 2 "] {
            #expect(throws: DeviceList.RenameError.self) { try list.rename(other.id, to: invalid) }
        }
        #expect(list.devices.map(\.displayName) == ["IPHONE 2", "iPhone"])
        list.remove(phone.id)
        #expect(throws: DeviceList.RenameError.self) { try list.rename(phone.id, to: "Removed") }
    }

    @Test func removingOneDeviceKeepsTheOthers() throws {
        var list = DeviceList()
        let firstCode = list.makeCode()
        let first = try #require(connect(&list, code: firstCode))
        let secondCode = list.makeCode()
        let second = try #require(connect(&list, key: otherKey, code: secondCode))
        #expect(first.name == "iPhone" && second.name == "iPhone 2")
        list.remove(first.id)
        #expect(connect(&list) == nil)
        #expect(connect(&list, key: otherKey)?.id == second.id)
    }

    @Test func savesNoKeys() throws {
        var list = DeviceList()
        let code = list.makeCode()
        #expect(connect(&list, code: code) != nil)
        let saved = try JSONEncoder().encode(list.devices)
        #expect(!String(decoding: saved, as: UTF8.self).contains(phoneKey))
        var restored = DeviceList(devices: try JSONDecoder().decode([Device].self, from: saved))
        #expect(connect(&restored) != nil)
    }

    @Test func readsVNCProtectionFromMacOS() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).plist")
        defer { try? FileManager.default.removeItem(at: file) }
        func protection(_ settings: [String: Any]) throws -> Bool? {
            try PropertyListSerialization.data(fromPropertyList: settings, format: .binary, options: 0).write(to: file)
            return AppModel.vncProtection(in: file)
        }
        #expect(AppModel.vncProtection(in: file) == false)
        #expect(try protection([:]) == false)
        #expect(try protection(["VNCOnlyLocalConnections": true]) == true)
        #expect(try protection(["VNCOnlyLocalConnections": false]) == false)
        try Data("unreadable".utf8).write(to: file)
        #expect(AppModel.vncProtection(in: file) == nil)
    }

    @Test func requiresPatchedMacOS() {
        func patched(_ major: Int, _ minor: Int, _ patch: Int) -> Bool {
            AppModel.isPatched(.init(majorVersion: major, minorVersion: minor, patchVersion: patch))
        }
        #expect(!patched(14, 8, 8) && patched(14, 8, 9))
        #expect(!patched(15, 7, 8) && patched(15, 7, 9) && patched(15, 8, 0))
        #expect(!patched(26, 6, 0) && patched(26, 6, 1))
        #expect(!patched(13, 9, 9) && patched(27, 0, 0))
    }
}
