import Foundation
import NIOCore
import NIOPosix
import NIOWebSocket

/// Relays bytes between an upgraded WebSocket and the local VNC server.
enum VNCBridge {
    /// Connects to 127.0.0.1 only, so this can never act as a general proxy.
    static func connect(_ webSocket: Channel, toLocalPort port: Int, display: DisplaySession?) -> EventLoopFuture<Void> {
        ClientBootstrap(group: webSocket.eventLoop)
            .connectTimeout(.seconds(5))
            .channelInitializer { vnc in
                vnc.eventLoop.makeCompletedFuture {
                    let (webSide, vncSide) = RelayHandler.pair()
                    try vnc.pipeline.syncOperations.addHandler(vncSide)
                    // The VNC side does not read until the web side is in place.
                    try webSocket.pipeline.syncOperations.addHandlers(WebSocketBytesHandler(display: display), webSide)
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

    private static let pingInterval = TimeAmount.seconds(3)
    private var pings: RepeatedTask?
    private var login = DisplayLogin()
    private let display: DisplaySession?
    private let client = UUID()
    private var subscribed = false
    private var lastResize: NIODeadline?
    private var lastReport: NIODeadline?
    private var pingSent: NIODeadline?
    private var roundTripMS: Int?
    private struct ReportMessage: Decodable { let stats: StreamReport }

    init(display: DisplaySession? = nil) {
        self.display = display
    }

    func handlerAdded(context: ChannelHandlerContext) {
        let handler = NIOLoopBound(self, eventLoop: context.eventLoop)
        let context = NIOLoopBound(context, eventLoop: context.eventLoop)
        // Replies keep the connection from being closed as idle.
        pings = context.value.eventLoop.scheduleRepeatedTask(
            initialDelay: Self.pingInterval, delay: Self.pingInterval
        ) { _ in
            let now = NIODeadline.now()
            if handler.value.pingSent != nil { handler.value.roundTripMS = nil }
            handler.value.pingSent = now
            var payload = ByteBuffer()
            payload.writeInteger(now.uptimeNanoseconds)
            let ping = WebSocketFrame(fin: true, opcode: .ping, data: payload)
            context.value.writeAndFlush(NIOAny(ping), promise: nil)
        }
    }

    func handlerRemoved(context: ChannelHandlerContext) {
        pings?.cancel()
        DispatchQueue.main.async { [display, client] in display?.disconnect(client) }
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let frame = unwrapInboundIn(data)
        switch frame.opcode {
        case .binary, .continuation:
            let bytes = frame.unmaskedData
            login.receive(bytes, fromServer: false)
            context.fireChannelRead(wrapInboundOut(bytes))
        case .text:
            handleDisplayRequest(frame, context: context)
        case .ping:
            let pong = WebSocketFrame(fin: true, opcode: .pong, data: frame.unmaskedData)
            context.writeAndFlush(wrapOutboundOut(pong), promise: nil)
        case .pong:
            guard let pingSent, frame.unmaskedData == ByteBuffer(integer: pingSent.uptimeNanoseconds) else { return }
            roundTripMS = Int((NIODeadline.now() - pingSent).nanoseconds / 1_000_000)
            self.pingSent = nil
        default:
            context.close(promise: nil)
        }
    }

    private func handleDisplayRequest(_ frame: WebSocketFrame, context: ChannelHandlerContext) {
        guard frame.fin, frame.data.readableBytes <= 256 else {
            context.close(promise: nil)
            return
        }
        let bytes = frame.unmaskedData
        if subscribed, let display,
           let message = try? JSONDecoder().decode(ReportMessage.self, from: Data(bytes.readableBytesView)) {
            let now = NIODeadline.now()
            guard message.stats.valid else { return }
            if let lastReport, now < lastReport + .milliseconds(500) { return }
            lastReport = now
            let sample = StreamSample(report: message.stats, roundTripMS: roundTripMS)
            DispatchQueue.main.async { [client] in display.record(sample, from: client) }
            return
        }
        guard let request = DisplayRequest.decode(bytes) else {
            context.close(promise: nil)
            return
        }

        let reply = displayReply(on: context)
        guard login.authenticated, let display else {
            reply(DisplayReply(id: request.id, error: "Extended Desktop requires a Mac username and password login."))
            return
        }
        if request.subscribe {
            guard !subscribed else { return }
            subscribed = true
        } else {
            let now = NIODeadline.now()
            if let lastResize, now < lastResize + .milliseconds(300) {
                reply(DisplayReply(id: request.id, error: "Please wait a moment before resizing again."))
                return
            }
            lastResize = now
        }
        DispatchQueue.main.async { [client] in
            display.apply(request, from: client, reply: reply)
        }
    }

    private func displayReply(on context: ChannelHandlerContext) -> DisplaySession.Reply {
        let loop = context.eventLoop
        let bound = NIOLoopBound(context, eventLoop: loop)
        return { response in
            loop.execute {
                guard bound.value.channel.isActive, let json = try? JSONEncoder().encode(response) else { return }
                let message = WebSocketFrame(fin: true, opcode: .text, data: ByteBuffer(bytes: json))
                bound.value.writeAndFlush(NIOAny(message), promise: nil)
            }
        }
    }

    func write(context: ChannelHandlerContext, data: NIOAny, promise: EventLoopPromise<Void>?) {
        let bytes = unwrapOutboundIn(data)
        login.receive(bytes, fromServer: true)
        let frame = WebSocketFrame(fin: true, opcode: .binary, data: bytes)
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
