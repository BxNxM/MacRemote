import NIOCore
import NIOEmbedded
import NIOWebSocket
import Testing

struct VNCBridgeTests {
    private final class ReadCounter: ChannelOutboundHandler {
        typealias OutboundIn = ByteBuffer
        var reads = 0
        func read(context: ChannelHandlerContext) {
            reads += 1
            context.read()
        }
    }

    private struct Relay {
        let web = EmbeddedChannel(), vnc = EmbeddedChannel()
        let webReads = ReadCounter()

        init() throws {
            let (webSide, vncSide) = RelayHandler.pair()
            try vnc.pipeline.syncOperations.addHandler(vncSide)
            try web.pipeline.syncOperations.addHandlers(webReads, webSide)
            try web.connect(to: .init(ipAddress: "127.0.0.1", port: 1)).wait()
            try vnc.connect(to: .init(ipAddress: "127.0.0.1", port: 2)).wait()
        }
    }

    @Test func relaysBytesInOrderBothWays() throws {
        let relay = try Relay()
        for text in ["one", "two"] {
            try relay.web.writeInbound(ByteBuffer(string: text))
            #expect(try relay.vnc.readOutbound(as: ByteBuffer.self) == ByteBuffer(string: text))
            try relay.vnc.writeInbound(ByteBuffer(string: text))
            #expect(try relay.web.readOutbound(as: ByteBuffer.self) == ByteBuffer(string: text))
        }
    }

    @Test func stopsReadingWhileTheOtherSideIsSlow() throws {
        let relay = try Relay()
        relay.vnc.isWritable = false
        relay.vnc.pipeline.fireChannelWritabilityChanged()
        let before = relay.webReads.reads
        relay.web.read()
        relay.web.read()
        // The counter sits closer to the socket, so it only sees reads that were let through.
        #expect(relay.webReads.reads == before)

        relay.vnc.isWritable = true
        relay.vnc.pipeline.fireChannelWritabilityChanged()
        #expect(relay.webReads.reads == before + 1)
    }

    @Test(arguments: [true, false])
    func closingEitherSideClosesBoth(closeWeb: Bool) throws {
        let relay = try Relay()
        try (closeWeb ? relay.web : relay.vnc).close().wait()
        #expect(!relay.web.isActive)
        #expect(!relay.vnc.isActive)
    }

    @Test func unwrapsFragmentsAndWrapsBytes() throws {
        let channel = EmbeddedChannel(handler: WebSocketBytesHandler())
        let mask: WebSocketMaskingKey = [1, 2, 3, 4]
        for (opcode, fin, text) in [(WebSocketOpcode.binary, false, "ab"), (.continuation, true, "cd")] {
            var data = ByteBuffer(string: text)
            data.webSocketMask(mask)
            try channel.writeInbound(WebSocketFrame(fin: fin, opcode: opcode, maskKey: mask, data: data))
            #expect(try channel.readInbound(as: ByteBuffer.self) == ByteBuffer(string: text))
        }
        try channel.writeOutbound(ByteBuffer(string: "ef"))
        let frame = try #require(try channel.readOutbound(as: WebSocketFrame.self))
        #expect(frame.opcode == .binary && frame.fin && frame.data == ByteBuffer(string: "ef"))
    }

    @Test func closesOnTextFrames() throws {
        let channel = EmbeddedChannel(handler: WebSocketBytesHandler())
        try channel.connect(to: .init(ipAddress: "127.0.0.1", port: 1)).wait()
        try channel.writeInbound(WebSocketFrame(fin: true, opcode: .text, data: ByteBuffer(string: "x")))
        #expect(!channel.isActive)
    }
}
