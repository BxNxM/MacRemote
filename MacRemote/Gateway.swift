import Foundation
import NIOCore
import NIOHTTP1
import NIOPosix
import NIOSSL
import NIOWebSocket

/// The HTTPS listener: serves the web page and hands authorized sessions to `VNCBridge`.
/// Everything runs on one event loop, so its state needs no locks.
final class Gateway: Sendable {
    enum Event: Sendable { case connected(Device.ID), disconnected, failed }

    struct Configuration: Sendable {
        let port: Int
        var vncPort = Gateway.screenSharingPort
        /// A PEM file with the server certificate and its key.
        let identity: URL
        let webRoot: URL
        var display: DisplaySession?
    }

    private struct State {
        var connections: [ObjectIdentifier: Channel] = [:]
        var session: Channel?
    }

    static let screenSharingPort = 5900
    private static let maxConnections = 64
    private static let idleTimeout = TimeAmount.seconds(30)
    private static let eventLoop = MultiThreadedEventLoopGroup(numberOfThreads: 1).next()

    private let listener: Channel
    private let state: NIOLoopBoundBox<State>

    private init(listener: Channel, state: NIOLoopBoundBox<State>) {
        self.listener = listener
        self.state = state
    }

    static func start(
        _ configuration: Configuration,
        authorize: @escaping @Sendable (AccessRequest) async -> Device.ID?,
        onEvent: @escaping @Sendable (Event) -> Void
    ) async throws -> Gateway {
        let assets = try WebAssets(root: configuration.webRoot)
        let tls = try NIOSSLContext(configuration: tlsConfiguration(configuration.identity))
        let state = NIOLoopBoundBox.makeBoxSendingValue(State(), eventLoop: eventLoop)

        // Fail early with a clear error if Screen Sharing is off.
        try await checkScreenSharing(port: configuration.vncPort)

        let listener = try await ServerBootstrap(group: eventLoop)
            .serverChannelOption(.socketOption(.so_reuseaddr), value: 1)
            .childChannelOption(.socketOption(.tcp_nodelay), value: 1)
            .childChannelInitializer { channel in
                channel.eventLoop.makeCompletedFuture {
                    guard state.value.connections.count < maxConnections else {
                        throw ChannelError.connectTimeout(.zero)
                    }
                    let id = ObjectIdentifier(channel)
                    state.value.connections[id] = channel
                    channel.closeFuture.whenComplete { _ in state.value.connections[id] = nil }

                    let device = NIOLoopBoundBox<Device.ID?>(nil, eventLoop: channel.eventLoop)
                    let upgrader = NIOWebSocketServerUpgrader(
                        maxFrameSize: 1 << 20,
                        shouldUpgrade: { channel, request in
                            guard let access = AccessRequest(path: request.uri, headers: request.headers)
                            else { return channel.eventLoop.makeSucceededFuture(nil) }
                            return channel.eventLoop.makeFutureWithTask { await authorize(access) }.map { id in
                                device.value = id
                                return id == nil ? nil : ["Sec-WebSocket-Protocol": "binary"]
                            }
                        },
                        upgradePipelineHandler: { channel, _ in
                            guard let id = device.value else { return channel.close() }
                            return startSession(on: channel, for: id, vncPort: configuration.vncPort,
                                                display: configuration.display, state: state, onEvent: onEvent)
                        })
                    let http = HTTPHandler(assets: assets)
                    let pipeline = channel.pipeline.syncOperations
                    try pipeline.addHandlers(
                        NIOSSLServerHandler(context: tls),
                        IdleStateHandler(readTimeout: idleTimeout),
                        CloseWhenIdleHandler())
                    try pipeline.configureHTTPServerPipeline(
                        withServerUpgrade: (upgraders: [upgrader], completionHandler: { context in
                            context.pipeline.syncOperations.removeHandler(http, promise: nil)
                        }))
                    try pipeline.addHandler(http)
                }
            }
            .bind(host: "::", port: configuration.port).get()

        listener.closeFuture.whenComplete { _ in onEvent(.failed) }
        return Gateway(listener: listener, state: state)
    }

    /// Throws if Screen Sharing is off.
    static func checkScreenSharing(port: Int = screenSharingPort) async throws {
        try await ClientBootstrap(group: eventLoop).connect(host: "127.0.0.1", port: port).get().close()
    }

    /// Stops accepting first, then closes every connection.
    func stop() async {
        try? await listener.close()
        try? await listener.eventLoop.flatSubmit { [state] in
            let closing = state.value.connections.values.map { channel in
                channel.close(mode: .all).recover { _ in }
            }
            return EventLoopFuture.andAllComplete(closing, on: Self.eventLoop)
        }.get()
    }

    /// Ends the current session, if there is one.
    func closeSession() async {
        try? await listener.eventLoop.flatSubmit { [state] in
            state.value.session?.close() ?? Self.eventLoop.makeSucceededVoidFuture()
        }.get()
    }

    private static func tlsConfiguration(_ identity: URL) throws -> TLSConfiguration {
        let chain = try NIOSSLCertificate.fromPEMFile(identity.path)
        let key = try NIOSSLPrivateKey(file: identity.path, format: .pem)
        var tls = TLSConfiguration.makeServerConfiguration(
            certificateChain: chain.map { .certificate($0) }, privateKey: .privateKey(key))
        tls.minimumTLSVersion = .tlsv12
        tls.applicationProtocols = ["http/1.1"]
        tls.shutdownTimeout = .milliseconds(500)  // do not wait for a phone that is gone
        return tls
    }

    /// A new session replaces the old one, so a dropped phone can always reconnect.
    private static func startSession(
        on channel: Channel,
        for device: Device.ID,
        vncPort: Int,
        display: DisplaySession?,
        state: NIOLoopBoundBox<State>,
        onEvent: @escaping @Sendable (Event) -> Void
    ) -> EventLoopFuture<Void> {
        state.value.session?.close(promise: nil)
        state.value.session = channel
        onEvent(.connected(device))
        channel.closeFuture.whenComplete { _ in
            guard state.value.session === channel else { return }
            state.value.session = nil
            onEvent(.disconnected)
        }
        return VNCBridge.connect(channel, toLocalPort: vncPort, display: display).flatMapErrorThrowing { error in
            channel.close(promise: nil)
            throw error
        }
    }
}

/// The bundled web files, loaded once. Requests can only match a known path.
private struct WebAssets: Sendable {
    struct File { let type: String; let body: ByteBuffer }

    private static let types = [
        "webmanifest": "application/manifest+json",
        "html": "text/html; charset=utf-8", "js": "text/javascript", "css": "text/css",
        "json": "application/json", "svg": "image/svg+xml", "png": "image/png",
        "ico": "image/x-icon", "ttf": "font/ttf", "woff": "font/woff", "woff2": "font/woff2",
        "mp3": "audio/mpeg", "oga": "audio/ogg",
    ]
    private var files: [String: File] = [:]

    init(root: URL) throws {
        for path in try FileManager.default.subpathsOfDirectory(atPath: root.path) {
            let url = root.appendingPathComponent(path)
            guard let type = Self.types[url.pathExtension] else { continue }
            files["/" + path] = File(type: type, body: ByteBuffer(bytes: try Data(contentsOf: url)))
        }
        guard files["/index.html"] != nil else { throw CocoaError(.fileNoSuchFile) }
        files["/"] = files["/index.html"]
    }

    subscript(uri: String) -> File? {
        files[String(uri.prefix { $0 != "?" })]
    }
}

private final class HTTPHandler: ChannelInboundHandler, RemovableChannelHandler, Sendable {
    typealias InboundIn = HTTPServerRequestPart
    typealias OutboundOut = HTTPServerResponsePart

    private let assets: WebAssets

    init(assets: WebAssets) {
        self.assets = assets
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        guard case .head(let request) = unwrapInboundIn(data) else { return }

        let file = request.method == .GET ? assets[request.uri] : nil
        let status: HTTPResponseStatus =
            if request.uri == AccessRequest.webSocketPath { .forbidden }
            else if request.method != .GET { .methodNotAllowed }
            else if file == nil { .notFound }
            else { .ok }

        let body = file?.body ?? ByteBuffer()
        let headers: HTTPHeaders = [
            "Content-Type": file?.type ?? "text/plain",
            "Content-Length": String(body.readableBytes),
            "Cache-Control": "no-cache",
            "Content-Security-Policy": "default-src 'self'; img-src 'self' data: blob:; "
                + "style-src 'self' 'unsafe-inline'; object-src 'none'; base-uri 'self'; "
                + "form-action 'self'; frame-ancestors 'none'",
            "Referrer-Policy": "no-referrer",
            "X-Content-Type-Options": "nosniff",
            // NIO only accepts an upgrade as the first request on a connection, so never
            // leave one open for a proxy such as Tailscale Serve to reuse.
            "Connection": "close",
        ]
        context.write(wrapOutboundOut(.head(.init(version: .http1_1, status: status, headers: headers))), promise: nil)
        context.write(wrapOutboundOut(.body(.byteBuffer(body))), promise: nil)
        context.writeAndFlush(wrapOutboundOut(.end(nil)), promise: nil)
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        // A refused upgrade arrives here first, then as a normal request that gets a 403.
        if error is NIOWebSocketUpgradeError { return }
        context.close(promise: nil)
    }
}

private final class CloseWhenIdleHandler: ChannelInboundHandler, Sendable {
    typealias InboundIn = NIOAny

    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        if event is IdleStateHandler.IdleStateEvent {
            context.close(promise: nil)
        } else {
            context.fireUserInboundEventTriggered(event)
        }
    }
}
