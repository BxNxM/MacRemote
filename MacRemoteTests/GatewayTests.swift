import Foundation
import NIOConcurrencyHelpers
import NIOCore
import NIOPosix
import NIOSSL
import Testing

/// Runs the real server, with a real certificate, in front of a fake Screen Sharing.
@Suite(.serialized)
struct GatewayTests {
    @Test func rejectedRequestsNeverReachScreenSharing() async throws {
        try await withServer { server in
            let phone = try await server.connect()
            phone.send(upgrade(key: "f"))
            try await phone.wait(for: "403 Forbidden")
            #expect(server.vnc.connections == 1)  // only the check when the server started
        }
    }

    @Test func relaysAndReplacesAndCloses() async throws {
        try await withServer { server in
            let first = try await server.connect()
            first.send(upgrade(key: "a"))
            try await first.wait(for: "101 Switching Protocols")
            try await first.wait(for: "RFB 003.889")
            first.send(maskedFrame("hello"))
            try await first.wait(for: "echo:hello")

            let second = try await server.connect()
            second.send(upgrade(key: "b"))
            try await second.wait(for: "RFB 003.889")
            try await first.waitUntilClosed()
            #expect(second.isOpen)

            await server.gateway.closeSession()
            try await second.waitUntilClosed()

            let third = try await server.connect()
            third.send(upgrade(key: "a"))
            try await third.wait(for: "RFB 003.889")
            await server.gateway.stop()
            try await third.waitUntilClosed()
        }
    }

    @Test func aPhonePairsThenReconnectsUntilRemoved() async throws {
        let devices = NIOLockedValueBox(DeviceList())
        try await withServer(devices: devices) { server in
            func connect(key: String, code: String? = nil, expecting reply: String) async throws {
                let phone = try await server.connect()
                phone.send(upgrade(key: key, code: code))
                try await phone.wait(for: reply)
            }
            let code = devices.withLockedValue { $0.makeCode() }
            try await connect(key: "b", expecting: "403 Forbidden")
            try await connect(key: "a", code: code, expecting: "RFB 003.889")
            try await connect(key: "b", code: code, expecting: "403 Forbidden")
            try await connect(key: "a", expecting: "RFB 003.889")

            devices.withLockedValue { $0.remove($0.devices[0].id) }
            try await connect(key: "a", expecting: "403 Forbidden")
        }
    }

    @Test func noticesWhetherScreenSharingIsOn() async throws {
        let vnc = try await FakeScreenSharing()
        try await Gateway.checkScreenSharing(port: vnc.port)
        let unused = try await freePort()
        await #expect(throws: NIOConnectionError.self) {
            try await Gateway.checkScreenSharing(port: unused)
        }
    }

    @Test func servesOnlyTheBundledPage() async throws {
        try await withServer { server in
            let page = try await server.connect()
            page.send("GET / HTTP/1.1\r\nHost: mac.local\r\n\r\n")
            try await page.wait(for: "the page")
            #expect(page.received.contains("200 OK") && page.received.contains("frame-ancestors 'none'"))

            let other = try await server.connect()
            other.send("GET /../server.pem HTTP/1.1\r\nHost: mac.local\r\n\r\n")
            try await other.wait(for: "404 Not Found")
        }
    }

    @Test func aPhoneTrustsThisMacOnlyOnce() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        func load(_ host: String, daysFromNow: Double = 0) throws -> (authority: String, server: String) {
            let now = Date.now.addingTimeInterval(daysFromNow * 86_400)
            let identity = try Identity.loadOrCreate(host: host, in: folder, now: now)
            return (try String(contentsOf: identity.authorityFile, encoding: .utf8),
                    try String(contentsOf: identity.serverFile, encoding: .utf8))
        }
        let first = try load("mac.local")
        #expect(try load("mac.local") == first)
        // Renewed or renamed: a new server certificate from the same authority.
        for next in [try load("mac.local", daysFromNow: 500), try load("renamed.local")] {
            #expect(next.authority == first.authority)
            #expect(next.server != first.server)
        }
        for file in ["server.pem", "authority.key"] {
            let mode = try FileManager.default.attributesOfItem(
                atPath: folder.appendingPathComponent(file).path)[.posixPermissions] as? NSNumber
            #expect(mode?.intValue == 0o600)
        }
    }

    @Test func replacesAnAuthorityWithoutItsKey() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        func authority() throws -> String {
            try String(contentsOf: Identity.loadOrCreate(host: "mac.local", in: folder).authorityFile, encoding: .utf8)
        }
        let first = try authority()
        try FileManager.default.removeItem(at: folder.appendingPathComponent("authority.key"))
        #expect(try authority() != first)
    }
}

// MARK: - Helpers

/// Keys that start with "f" are not allowed.
private func upgrade(key: String, code: String? = nil) -> String {
    """
    GET /ws HTTP/1.1\r
    Host: mac.local:8443\r
    Origin: https://mac.local:8443\r
    Connection: Upgrade\r
    Upgrade: websocket\r
    Sec-WebSocket-Version: 13\r
    Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r
    Sec-WebSocket-Protocol: binary, key.\(String(repeating: key, count: 64))\(code.map { ", code." + $0 } ?? "")\r
    \r

    """
}

/// With an all-zero mask, the masked text equals the text.
private func maskedFrame(_ text: String) -> String {
    String(String.UnicodeScalarView([0x82, 0x80 | UInt8(text.utf8.count), 0, 0, 0, 0].map(Unicode.Scalar.init))) + text
}

private func temporaryFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

private struct Server {
    let gateway: Gateway
    let vnc: FakeScreenSharing
    let port: Int
    let tls: NIOSSLContext

    func connect() async throws -> Client {
        let client = Client()
        let channel = try await ClientBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .channelInitializer { channel in
                channel.eventLoop.makeCompletedFuture {
                    try channel.pipeline.syncOperations.addHandlers(
                        NIOSSLClientHandler(context: tls, serverHostname: "mac.local"),
                        Collector(client: client))
                }
            }
            .connect(host: "127.0.0.1", port: port).get()
        client.channel.withLockedValue { $0 = channel }
        return client
    }
}

private func withServer(
    devices: NIOLockedValueBox<DeviceList>? = nil,
    _ test: (Server) async throws -> Void
) async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let web = folder.appendingPathComponent("Web")
    try FileManager.default.createDirectory(at: web, withIntermediateDirectories: true)
    try "the page".write(to: web.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
    let identity = try Identity.loadOrCreate(host: "mac.local", in: folder)

    let vnc = try await FakeScreenSharing()
    let port = try await freePort()
    let gateway = try await Gateway.start(
        .init(port: port, vncPort: vnc.port, identity: identity.serverFile, webRoot: web),
        authorize: { request in
            if let devices { return devices.withLockedValue { $0.authorize(request)?.id } }
            return request.deviceKey.hasPrefix("f") ? nil : UUID()
        },
        onEvent: { _ in })

    // The phone's view: it trusts only the certificate that was sent to it.
    var tls = TLSConfiguration.makeClientConfiguration()
    tls.trustRoots = .file(identity.authorityFile.path)
    do {
        try await test(Server(gateway: gateway, vnc: vnc, port: port, tls: NIOSSLContext(configuration: tls)))
    } catch {
        await gateway.stop()
        throw error
    }
    await gateway.stop()
}

private func freePort() async throws -> Int {
    let channel = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
        .bind(host: "127.0.0.1", port: 0).get()
    let port = channel.localAddress!.port!
    try await channel.close()
    return port
}

private final class FakeScreenSharing: Sendable {
    let port: Int
    private let count = NIOLockedValueBox(0)
    var connections: Int { count.withLockedValue { $0 } }

    init() async throws {
        let count = count
        let channel = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .childChannelInitializer { channel in
                count.withLockedValue { $0 += 1 }
                return channel.eventLoop.makeCompletedFuture {
                    try channel.pipeline.syncOperations.addHandler(Echo())
                }
            }
            .bind(host: "127.0.0.1", port: 0).get()
        port = channel.localAddress!.port!
    }

    private final class Echo: ChannelInboundHandler {
        typealias InboundIn = ByteBuffer
        typealias OutboundOut = ByteBuffer

        func channelActive(context: ChannelHandlerContext) {
            context.writeAndFlush(wrapOutboundOut(ByteBuffer(string: "RFB 003.889")), promise: nil)
        }

        func channelRead(context: ChannelHandlerContext, data: NIOAny) {
            let text = String(buffer: unwrapInboundIn(data))
            context.writeAndFlush(wrapOutboundOut(ByteBuffer(string: "echo:" + text)), promise: nil)
        }
    }
}

private final class Client: Sendable {
    struct TimedOut: Error { let received: String }

    let channel = NIOLockedValueBox<Channel?>(nil)
    let data = NIOLockedValueBox("")
    var received: String { data.withLockedValue { $0 } }
    var isOpen: Bool { channel.withLockedValue { $0?.isActive ?? false } }

    func send(_ text: String) {
        // One byte per character, so that frames survive.
        let bytes = text.unicodeScalars.map { UInt8($0.value) }
        channel.withLockedValue { $0 }?.writeAndFlush(ByteBuffer(bytes: bytes), promise: nil)
    }

    func wait(for text: String) async throws { try await poll { self.received.contains(text) } }
    func waitUntilClosed() async throws { try await poll { !self.isOpen } }

    private func poll(_ condition: () -> Bool) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw TimedOut(received: received)
    }
}

private final class Collector: ChannelInboundHandler {
    typealias InboundIn = ByteBuffer
    private let client: Client

    init(client: Client) { self.client = client }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let text = String(decoding: unwrapInboundIn(data).readableBytesView, as: UTF8.self)
        client.data.withLockedValue { $0 += text }
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        context.close(promise: nil)
    }
}
