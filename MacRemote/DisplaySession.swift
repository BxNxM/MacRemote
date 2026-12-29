import CoreGraphics
import Foundation
import NIOCore

/// Only a successful Apple Remote Desktop login permits resizing.
struct DisplayLogin {
    private static let version = Array("RFB 003.008\n".utf8)
    private static let appleVersion = Array("RFB 003.889\n".utf8)
    private static let ard: UInt8 = 30
    private static let clientHeader = version + [ard]
    private static let maxKeyLength = 512
    // Version, security types, ARD header, two parameters and the result.
    private static let serverLimit = 12 + 256 + 4 + 2 * maxKeyLength + 4

    private var client: [UInt8] = []
    private var server: [UInt8] = []
    private var result: Bool?
    var authenticated: Bool { result == true }

    mutating func receive(_ bytes: ByteBuffer, fromServer: Bool) {
        guard result == nil else { return }
        if fromServer {
            server += bytes.readableBytesView.prefix(Self.serverLimit - server.count)
        } else {
            // Stop before any credentials.
            client += bytes.readableBytesView.prefix(Self.clientHeader.count - client.count)
        }
        result = loginResult()
        if result != nil { server.removeAll() }
    }

    // nil means the next fragment is still needed.
    private func loginResult() -> Bool? {
        guard client.count == Self.clientHeader.count, server.count >= 13 else { return nil }
        guard client == Self.clientHeader,
              server.starts(with: Self.appleVersion) || server.starts(with: Self.version) else { return false }

        let parameters = 13 + Int(server[12])
        guard server.count >= parameters + 4 else { return nil }
        let length = Int(server[parameters + 2]) << 8 | Int(server[parameters + 3])
        guard (1...Self.maxKeyLength).contains(length), server[13..<parameters].contains(Self.ard) else { return false }

        let offset = parameters + 4 + 2 * length
        guard server.count >= offset + 4 else { return nil }
        return server[offset..<offset + 4].allSatisfy { $0 == 0 }
    }
}

struct DisplayRequest: Decodable, Sendable {
    let id: UInt32
    let width: UInt32
    let height: UInt32

    var trackPointer: Bool?

    // Request zero subscribes to Mac-side mode changes.
    var subscribe: Bool { id == 0 }
    var valid: Bool {
        if subscribe { return width == 0 && height == 0 }
        return (480...4096).contains(width) && (480...4096).contains(height) && width * height <= 8_294_400
    }

    static func decode(_ bytes: ByteBuffer) -> Self? {
        let request = try? JSONDecoder().decode(Self.self, from: Data(bytes.readableBytesView))
        guard let request, request.valid else { return nil }
        return request
    }
}

struct DisplayRegion: Encodable, Sendable {
    let x, y, width, height, desktopWidth, desktopHeight: Int

    init?(monitor: CGRect, desktop: CGRect) {
        guard !monitor.isEmpty, desktop.contains(monitor) else { return nil }
        x = Int(monitor.minX - desktop.minX)
        y = Int(monitor.minY - desktop.minY)
        width = Int(monitor.width)
        height = Int(monitor.height)
        desktopWidth = Int(desktop.width)
        desktopHeight = Int(desktop.height)
    }

    // Screen Sharing can pack a Retina panel and a 1× monitor edge to edge
    // in pixels, even though CoreGraphics arranged them in points.
    static func pixelLayout(monitor: CGRect, other: CGRect, otherPixels: CGSize) -> (extended: Self, main: Self)? {
        guard otherPixels != other.size, otherPixels.width > 0, otherPixels.height > 0 else { return nil }
        let panel = CGRect(origin: .zero, size: otherPixels)
        var frame = monitor.offsetBy(dx: -other.minX, dy: -other.minY)
        if monitor.minX == other.maxX || monitor.maxX == other.minX {
            frame.origin.x = monitor.minX == other.maxX ? panel.width : -monitor.width
            if monitor.maxY == other.maxY && monitor.minY != other.minY {
                frame.origin.y = panel.height - monitor.height
            }
        } else if monitor.minY == other.maxY || monitor.maxY == other.minY {
            frame.origin.y = monitor.minY == other.maxY ? panel.height : -monitor.height
            if monitor.maxX == other.maxX && monitor.minX != other.minX {
                frame.origin.x = panel.width - monitor.width
            }
        } else {
            return nil
        }
        let desktop = panel.union(frame)
        guard let extended = Self(monitor: frame, desktop: desktop),
              let main = Self(monitor: panel, desktop: desktop) else { return nil }
        return (extended, main)
    }
}

struct DisplayPointer: Encodable, Equatable, Sendable {
    let x, y: Int

    init(location: CGPoint, desktop: CGRect) {
        x = Int(floor(location.x - desktop.minX))
        y = Int(floor(location.y - desktop.minY))
    }
}

struct DisplayReply: Encodable, Sendable {
    let id: UInt32
    var metrics: Bool?
    var extended: Bool?
    var region: DisplayRegion?
    var pixelRegion: DisplayRegion?
    var mainRegion: DisplayRegion?
    var mainPixelRegion: DisplayRegion?
    var pointer: DisplayPointer?
    var error: String?
}

protocol DesktopMonitor: AnyObject {
    var displayID: UInt32 { get }
    func resize(toWidth width: UInt32, height: UInt32) -> Bool
}

extension MRVirtualMonitor: DesktopMonitor {}

/// The monitor belongs to the Mac and survives browser disconnects.
@MainActor final class DisplaySession {
    typealias Reply = @Sendable (DisplayReply) -> Void
    let metrics = StreamMetrics()
    private let create: () -> (any DesktopMonitor)?
    private var monitor: (any DesktopMonitor)?
    private var pending: Task<Void, Never>?
    private var client: UUID?
    private var notify: Reply?
    private var lastSize = CGSize.zero

    init(create: @escaping () -> (any DesktopMonitor)? = { MRVirtualMonitor(width: 1920, height: 1080) }) {
        self.create = create
    }

    @discardableResult
    func setExtended(_ enabled: Bool) -> Bool {
        guard enabled != (monitor != nil) else { return true }
        pending?.cancel()
        if enabled {
            guard let display = create() else { return false }
            monitor = display
            lastSize = CGSize(width: 1920, height: 1080)
        } else {
            monitor = nil
            lastSize = .zero
        }
        notify?(DisplayReply(id: 0, extended: enabled))
        return true
    }

    func record(_ sample: StreamSample, from source: UUID) {
        guard source == client else { return }
        metrics.update(sample)
    }

    func disconnect(_ id: UUID) {
        guard id == client else { return }
        pending?.cancel()
        pending = nil
        metrics.update(nil)
        client = nil
        notify = nil
    }

    func stop() {
        if let client { disconnect(client) }
        setExtended(false)
    }

    func apply(_ request: DisplayRequest, from source: UUID, reply: @escaping Reply) {
        if request.subscribe {
            pending?.cancel()
            metrics.update(nil)
            client = source
            notify = reply
            reply(DisplayReply(id: 0, metrics: true, extended: monitor != nil))
            return
        }
        guard client == source, let monitor else {
            reply(DisplayReply(id: request.id, extended: false))
            return
        }
        pending?.cancel()
        let size = CGSize(width: Int(request.width), height: Int(request.height))
        let id = monitor.displayID
        let accepted = lastSize == size || monitor.resize(toWidth: request.width, height: request.height)
        if accepted { lastSize = size }
        pending = Task { [weak self] in
            // WindowServer can briefly report the previous mode after applySettings.
            if accepted {
                for _ in 0..<20 {
                    try? await Task.sleep(for: .milliseconds(100))
                    guard !Task.isCancelled else { return }
                    if CGDisplayBounds(id).size == size { break }
                }
            }
            guard !Task.isCancelled else { return }
            if CGDisplayBounds(id).size != size { self?.lastSize = .zero }
            guard let (layout, desktop) = Self.layout(id, requestID: request.id) else {
                reply(DisplayReply(id: request.id, error: "The extended desktop is unavailable. Showing all displays."))
                return
            }
            reply(layout)
            guard request.trackPointer == true else { return }
            var previous: DisplayPointer?
            while !Task.isCancelled, self != nil {
                if let location = CGEvent(source: nil)?.location {
                    let pointer = DisplayPointer(location: location, desktop: desktop)
                    if pointer != previous {
                        reply(DisplayReply(id: request.id, pointer: pointer))
                        previous = pointer
                    }
                }
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
    }

    private static func layout(_ id: CGDirectDisplayID, requestID: UInt32) -> (DisplayReply, CGRect)? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 32)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(UInt32(ids.count), &ids, &count) == .success,
              ids.prefix(Int(count)).contains(id), CGDisplayIsInMirrorSet(id) == 0 else { return nil }
        let rect = CGDisplayBounds(id)
        guard !rect.isEmpty else { return nil }
        let others = ids.prefix(Int(count)).filter { $0 != id }
        let desktop = others.reduce(rect) { $0.union(CGDisplayBounds($1)) }
        var result = DisplayReply(id: requestID, region: DisplayRegion(monitor: rect, desktop: desktop))
        let primary = CGMainDisplayID()
        if let panel = others.first(where: { $0 == primary }) ?? others.first {
            let bounds = CGDisplayBounds(panel)
            result.mainRegion = DisplayRegion(monitor: bounds, desktop: desktop)
            if others.count == 1, let mode = CGDisplayCopyDisplayMode(panel) {
                let pixels = CGSize(width: mode.pixelWidth, height: mode.pixelHeight)
                let pair = DisplayRegion.pixelLayout(monitor: rect, other: bounds, otherPixels: pixels)
                result.pixelRegion = pair?.extended
                result.mainPixelRegion = pair?.main
            }
        }
        return (result, desktop)
    }
}
