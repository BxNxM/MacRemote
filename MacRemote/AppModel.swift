import Foundation
import NIOPosix
import Observation
import SystemConfiguration

/// On/off state, the certificate and the allowed devices. Runs one change at a time.
@MainActor @Observable
final class AppModel {
    enum State: Equatable {
        case off, ready, connected(Device.ID), failed(Problem)
    }

    enum Problem: Error, Equatable {
        case outdatedSystem, screenSharingOff, listenerStopped, other(String)
    }

    static let port = 8443

    private(set) var state = State.off
    private(set) var isBusy = false
    private(set) var isScreenSharingOn = false
    /// macOS is set to accept Screen Sharing connections from this Mac only. Nil if unreadable.
    private(set) var isVNCProtected: Bool?
    private(set) var identity: Identity?
    private(set) var devices = DeviceList()
    private var gateway: Gateway?
    private var display = DisplaySession()
    var stream: StreamSample? { display.metrics.sample }

    enum DisplayMode: String { case mirror, extended }
    private static let displayKey = "displayMode"
    var displayMode: DisplayMode {
        didSet {
            UserDefaults.standard.set(displayMode.rawValue, forKey: Self.displayKey)
            applyDisplayMode()
        }
    }
    private(set) var displayUnavailable = false

    // Temporary fallback must not overwrite the user's preference.
    func applyDisplayMode() {
        displayUnavailable = isOn && !display.setExtended(displayMode == .extended)
    }

    var isOn: Bool { gateway != nil }
    /// A device that was added before can use the address alone.
    var canReconnect: Bool { isOn && !devices.devices.isEmpty }

    init() {
        let savedMode = UserDefaults.standard.string(forKey: Self.displayKey)
        displayMode = savedMode.flatMap(DisplayMode.init(rawValue:)) ?? .extended
        if let data = try? Data(contentsOf: Self.devicesFile),
           let saved = try? JSONDecoder().decode([Device].self, from: data) {
            devices = DeviceList(devices: saved)
        }
    }

    func setOn(_ on: Bool) async {
        guard !isBusy, on != isOn else { return }
        isBusy = true
        await on ? start() : stop()
        isBusy = false
    }

    /// macOS lets only the user switch Screen Sharing, so the app can just point it out.
    func checkScreenSharing() async {
        isScreenSharingOn = (try? await Gateway.checkScreenSharing()) != nil
        isVNCProtected = Self.vncProtection()
    }

    /// Reads the undocumented macOS setting. Only an administrator can change it.
    nonisolated static func vncProtection(
        in file: URL = URL(fileURLWithPath: "/Library/Preferences/com.apple.RemoteManagement.plist")
    ) -> Bool? {
        do {
            let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil)
            guard let settings = plist as? [String: Any] else { return nil }
            guard let value = settings["VNCOnlyLocalConnections"] else { return false }
            return value as? Bool
        } catch CocoaError.fileReadNoSuchFile {
            return false
        } catch {
            return nil
        }
    }

    // MARK: - Devices

    /// Makes the one-time code that a new device needs.
    func makeCode() -> String { devices.makeCode() }

    func cancelCode() { devices.cancelCode() }

    /// Ends the session. The device stays allowed and may connect again.
    func disconnect() async {
        await gateway?.closeSession()
    }

    func rename(_ id: Device.ID, to name: String) throws {
        let previous = devices
        try devices.rename(id, to: name)
        guard saveDevices() else {
            devices = previous
            throw DeviceList.RenameError.saveFailed
        }
    }

    /// Locks the device out until it scans a new code.
    func remove(_ device: Device) async {
        devices.remove(device.id)
        guard saveDevices() else {
            await stop()
            state = .failed(.other("The device list could not be saved. \(device.displayName) may still be allowed."))
            return
        }
        if state == .connected(device.id) { await disconnect() }
    }

    private func authorize(_ request: AccessRequest) -> Device.ID? {
        let previous = devices
        guard let device = devices.authorize(request) else { return nil }
        guard saveDevices() else {
            devices = previous
            return nil
        }
        return device.id
    }

    private func saveDevices() -> Bool {
        do {
            try JSONEncoder().encode(devices.devices).write(to: Self.devicesFile, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    // MARK: - On and off

    private func start() async {
        do {
            guard Self.isPatched(ProcessInfo.processInfo.operatingSystemVersion) else {
                throw Problem.outdatedSystem
            }
            guard let name = SCDynamicStoreCopyLocalHostName(nil) as String? else {
                throw Problem.other("This Mac has no local network name.")
            }
            try FileManager.default.createDirectory(
                at: Self.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let identity = try Identity.loadOrCreate(host: name.lowercased() + ".local", in: Self.folder)
            display = DisplaySession()
            gateway = try await Gateway.start(
                .init(port: Self.port,
                      identity: identity.serverFile,
                      webRoot: Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/Web"),
                      display: display),
                authorize: { [weak self] request in await self?.authorize(request) },
                onEvent: { [weak self, display] event in
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.display === display else { return }
                        self.handle(event)
                    }
                })
            applyDisplayMode()
            self.identity = identity
            state = .ready
        } catch let problem as Problem {
            state = .failed(problem)
        } catch is NIOConnectionError {
            state = .failed(.screenSharingOff)
        } catch {
            state = .failed(.other("Could not start: \(error.localizedDescription)"))
        }
    }

    private func stop() async {
        let stopping = gateway
        gateway = nil
        state = .off
        devices.cancelCode()
        display.stop()
        displayUnavailable = false
        await stopping?.stop()
    }

    private func handle(_ event: Gateway.Event) {
        guard isOn else { return }
        switch event {
        case .connected(let id):
            state = .connected(id)
            // It may have been removed while it was connecting.
            if !devices.devices.contains(where: { $0.id == id }) { Task { await disconnect() } }
        case .disconnected:
            state = .ready
        case .failed:
            let failedGateway = gateway
            display.stop()
            displayUnavailable = false
            devices.cancelCode()
            gateway = nil
            Task { await failedGateway?.stop() }
            state = .failed(.listenerStopped)
        }
    }

    /// CVE-2026-65400 lets anyone on the network past the Screen Sharing login.
    nonisolated static func isPatched(_ version: OperatingSystemVersion) -> Bool {
        let fixed = [14: (8, 9), 15: (7, 9), 26: (6, 1)]
        guard let minimum = fixed[version.majorVersion] else { return version.majorVersion > 26 }
        return (version.minorVersion, version.patchVersion) >= minimum
    }

    /// Inside the app's sandbox container, which macOS keeps private to MacRemote.
    private static let folder = URL.applicationSupportDirectory.appendingPathComponent("MacRemote")
    private static let devicesFile = folder.appendingPathComponent("devices.json")
}
