import NIOCore
import NIOPosix
import NIOWebSocket

/// Relays bytes between an upgraded WebSocket and the local VNC server.
enum VNCBridge {
    /// Connects to 127.0.0.1 only, so this can never act as a general proxy.
    static func connect(_ webSocket: Channel, toLocalPort port: Int) -> EventLoopFuture<Void> {
        ClientBootstrap(group: webSocket.eventLoop)
            .connectTimeout(.seconds(5))
            .channelInitializer { vnc in
                vnc.eventLoop.makeCompletedFuture {
                    let (webSide, vncSide) = RelayHandler.pair()
                    try vnc.pipeline.syncOperations.addHandler(vncSide)
                    // The VNC side does not read until the web side is in place.
                    try webSocket.pipeline.syncOperations.addHandlers(WebSocketBytesHandler(), webSide)
                }
            }
            .connect(host: "127.0.0.1", port: port)
            .map { _ in }
    }
}

/// Turns binary WebSocket frames into bytes and back, and answers control frames.
final class WebSocketBytesHandler: ChannelDuplexHandler {
    typealias InboundIn = WebSocketFrame
    typealias InboundOut = ByteBuffer
    typealias OutboundIn = ByteBuffer
    typealias OutboundOut = WebSocketFrame

    private static let pingInterval = TimeAmount.seconds(10)
    private var pings: RepeatedTask?

    func handlerAdded(context: ChannelHandlerContext) {
        let context = NIOLoopBound(context, eventLoop: context.eventLoop)
        // Replies keep the connection from being closed as idle.
        pings = context.value.eventLoop.scheduleRepeatedTask(
            initialDelay: Self.pingInterval, delay: Self.pingInterval
        ) { _ in
            let ping = WebSocketFrame(fin: true, opcode: .ping, data: ByteBuffer())
            context.value.writeAndFlush(NIOAny(ping), promise: nil)
        }
    }

    func handlerRemoved(context: ChannelHandlerContext) {
        pings?.cancel()
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let frame = unwrapInboundIn(data)
        switch frame.opcode {
        case .binary, .continuation:
            context.fireChannelRead(wrapInboundOut(frame.unmaskedData))
        case .ping:
            let pong = WebSocketFrame(fin: true, opcode: .pong, data: frame.unmaskedData)
            context.writeAndFlush(wrapOutboundOut(pong), promise: nil)
        case .pong:
            break
        default:
            context.close(promise: nil)
        }
    }

    func write(context: ChannelHandlerContext, data: NIOAny, promise: EventLoopPromise<Void>?) {
        let frame = WebSocketFrame(fin: true, opcode: .binary, data: unwrapOutboundIn(data))
        context.write(wrapOutboundOut(frame), promise: promise)
    }
}

/// One half of a relay. Each half stops reading while the other cannot write,
/// so a slow receiver slows the sender instead of filling memory.
final class RelayHandler: ChannelDuplexHandler {
    typealias InboundIn = ByteBuffer
    typealias OutboundIn = ByteBuffer
    typealias OutboundOut = ByteBuffer

    private var partner: RelayHandler?
    private var context: ChannelHandlerContext?
    private var readIsWaiting = false

    static func pair() -> (RelayHandler, RelayHandler) {
        let first = RelayHandler(), second = RelayHandler()
        first.partner = second
        second.partner = first
        return (first, second)
    }

    private var canWrite: Bool { context?.channel.isWritable ?? false }

    private func resumeReading() {
        guard readIsWaiting else { return }
        readIsWaiting = false
        context?.read()
    }

    func handlerAdded(context: ChannelHandlerContext) {
        self.context = context
        if canWrite { partner?.resumeReading() }
    }

    func handlerRemoved(context: ChannelHandlerContext) {
        self.context = nil
        partner = nil
    }

    func read(context: ChannelHandlerContext) {
        if partner?.canWrite == true {
            context.read()
        } else {
            readIsWaiting = true
        }
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        partner?.context?.write(data, promise: nil)
    }

    func channelReadComplete(context: ChannelHandlerContext) {
        partner?.context?.flush()
        context.fireChannelReadComplete()
    }

    func channelWritabilityChanged(context: ChannelHandlerContext) {
        if canWrite { partner?.resumeReading() }
        context.fireChannelWritabilityChanged()
    }

    func channelInactive(context: ChannelHandlerContext) {
        partner?.context?.close(promise: nil)
        context.fireChannelInactive()
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        context.close(promise: nil)
    }
}
