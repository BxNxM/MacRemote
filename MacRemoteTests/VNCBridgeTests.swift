import CoreGraphics
import Foundation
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

    @Test func bandwidthUsesDecimalKilobits() {
        #expect(StreamReport(fps: 0, bps: 0).bandwidth == "0 kb/s")
        #expect(StreamReport(fps: 1, bps: 800).bandwidth == "<1 kb/s")
        #expect(StreamReport(fps: 30, bps: 12500).bandwidth == "13 kb/s")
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

    @Test func displayRequestBeforeLoginStaysOutOfVNC() throws {
        let channel = EmbeddedChannel(handler: WebSocketBytesHandler())
        try channel.connect(to: .init(ipAddress: "127.0.0.1", port: 1)).wait()
        let request = ByteBuffer(string: #"{"id":7,"width":780,"height":1688}"#)
        try channel.writeInbound(WebSocketFrame(fin: true, opcode: .text, data: request))
        channel.embeddedEventLoop.run()
        #expect(try channel.readInbound(as: ByteBuffer.self) == nil)
        let reply = try #require(try channel.readOutbound(as: WebSocketFrame.self))
        #expect(reply.opcode == .text && String(buffer: reply.data).contains("requires a Mac"))
        try channel.close().wait()
    }

    @Test func closesOnInvalidTextFrames() throws {
        let channel = EmbeddedChannel(handler: WebSocketBytesHandler())
        try channel.connect(to: .init(ipAddress: "127.0.0.1", port: 1)).wait()
        try channel.writeInbound(WebSocketFrame(fin: true, opcode: .text, data: ByteBuffer(string: "x")))
        #expect(!channel.isActive)
    }
}

struct DisplaySessionTests {
    private final class FakeMonitor: DesktopMonitor {
        let displayID: UInt32 = 123
        var sizes: [CGSize] = []
        func resize(toWidth width: UInt32, height: UInt32) -> Bool {
            sizes.append(CGSize(width: Int(width), height: Int(height)))
            return true
        }
    }

    @Test @MainActor func authenticatedWebSocketControlsOnlyItsOwnDisplaySession() async throws {
        let monitor = FakeMonitor()
        let display = DisplaySession { monitor }
        display.setExtended(true)
        let channel = EmbeddedChannel(handler: WebSocketBytesHandler(display: display))
        try await channel.connect(to: .init(ipAddress: "127.0.0.1", port: 1)).get()
        defer { display.stop() }

        func send(_ opcode: WebSocketOpcode, _ text: String) throws {
            try channel.writeInbound(WebSocketFrame(fin: true, opcode: opcode, data: ByteBuffer(string: text)))
        }
        func flushMainQueue() async {
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
            channel.embeddedEventLoop.run()
        }

        try channel.writeOutbound(ByteBuffer(string: "RFB 003.889\n"))
        try send(.binary, "RFB 003.008\n")
        try channel.writeOutbound(ByteBuffer(bytes: [1, 30]))
        try send(.binary, "\u{1e}")
        let parameters: [UInt8] = [0, 2, 0, 128] + Array(repeating: 0, count: 256)
        try channel.writeOutbound(ByteBuffer(bytes: parameters + [0, 0, 0, 0]))
        for _ in 0..<3 {
            let frame = try channel.readOutbound(as: WebSocketFrame.self)
            #expect(frame?.opcode == .binary)
        }

        try send(.text, #"{"id":0,"width":0,"height":0}"#)
        await flushMainQueue()
        let mode = try #require(try channel.readOutbound(as: WebSocketFrame.self))
        #expect(mode.opcode == .text && String(buffer: mode.data).contains(#""extended":true"#))
        #expect(String(buffer: mode.data).contains(#""metrics":true"#))
        channel.embeddedEventLoop.advanceTime(by: .seconds(3))
        let ping = try #require(try channel.readOutbound(as: WebSocketFrame.self))
        #expect(ping.opcode == .ping)
        try channel.writeInbound(WebSocketFrame(fin: true, opcode: .pong, data: ping.data))
        let report = #"{"stats":{"fps":30,"bps":8400000}}"#
        try send(.text, #"{"stats":{"fps":1001,"bps":0}}"#)
        await flushMainQueue()
        #expect(display.metrics.sample == nil)
        try send(.text, report)
        try send(.text, report.replacing(#""fps":30"#, with: #""fps":60"#))
        await flushMainQueue()
        let sample = try #require(display.metrics.sample)
        #expect(sample.report.fps == 30)
        #expect(sample.report.bandwidth == "8400 kb/s")
        #expect(sample.report.bps == 8_400_000)
        #expect(sample.roundTripMS != nil)
        let stale = StreamSample(report: sample.report, roundTripMS: nil)
        display.record(stale, from: UUID())
        #expect(display.metrics.sample?.roundTripMS != nil)
        try send(.text, #"{"id":1,"width":780,"height":1688}"#)
        await flushMainQueue()
        #expect(monitor.sizes == [CGSize(width: 780, height: 1688)])
        try await channel.close().get()
        channel.embeddedEventLoop.run() // Remove the handlers before draining the main queue.
        await flushMainQueue()
        #expect(display.metrics.sample == nil)
        display.record(sample, from: UUID())
        #expect(display.metrics.sample == nil)
    }

    @Test @MainActor func monitorSurvivesDeviceChangesUntilTheMacRemovesIt() {
        var created = 0
        weak var monitor: FakeMonitor?
        let session = DisplaySession {
            let screen = FakeMonitor()
            created += 1
            monitor = screen
            return screen
        }
        let first = UUID(), second = UUID()
        let subscribe = DisplayRequest(id: 0, width: 0, height: 0)
        let portrait = DisplayRequest(id: 1, width: 780, height: 1688)
        let landscape = DisplayRequest(id: 2, width: 1688, height: 780)
        let ignore: DisplaySession.Reply = { _ in }

        session.apply(subscribe, from: first, reply: ignore)
        session.apply(portrait, from: first, reply: ignore)
        #expect(created == 0)  // clients cannot enable Extended Desktop
        #expect(session.setExtended(true))
        #expect(monitor != nil)
        session.apply(portrait, from: first, reply: ignore)
        session.disconnect(first)
        #expect(monitor?.sizes == [CGSize(width: 780, height: 1688)])
        session.apply(subscribe, from: second, reply: ignore)
        session.disconnect(first)  // a late close must not detach the new client
        session.apply(portrait, from: second, reply: ignore)
        session.apply(landscape, from: second, reply: ignore)
        #expect(created == 1)
        #expect(monitor?.sizes == [CGSize(width: 780, height: 1688), CGSize(width: 1688, height: 780)])
        session.setExtended(false)
        #expect(monitor == nil)
        session.setExtended(true)
        #expect(created == 2)
        session.stop()
        #expect(monitor == nil)
    }

    @Test @MainActor func unavailableMonitorDoesNotPreventMirroring() {
        let session = DisplaySession { nil }
        #expect(!session.setExtended(true))
        #expect(session.setExtended(false))
    }

    @Test func displayAccessRequiresSuccessfulMacLogin() {
        for result: UInt8 in [0, 1, 2] {
            var login = DisplayLogin()
            login.receive(ByteBuffer(string: "RFB 003.889\n"), fromServer: true)
            login.receive(ByteBuffer(string: "RFB 003.008\n"), fromServer: false)
            login.receive(ByteBuffer(bytes: [2, 30, 2]), fromServer: true)
            login.receive(ByteBuffer(bytes: [30]), fromServer: false)
            let header: [UInt8] = [0, 2, 0, 128]
            for byte in header + Array(repeating: UInt8(0), count: 256) + [0, 0, 0] {
                login.receive(ByteBuffer(bytes: [byte]), fromServer: true)
            }
            #expect(!login.authenticated)
            login.receive(ByteBuffer(bytes: [result]), fromServer: true)
            #expect(login.authenticated == (result == 0))
        }
    }

    @Test func displaySizeLimits() {
        #expect(DisplayRequest(id: 0, width: 0, height: 0).valid)
        #expect(!DisplayRequest(id: 0, width: 780, height: 1688).valid)
        for (w, h, valid): (UInt32, UInt32, Bool) in [
            (0, 0, false), (0, 600, false), (780, 1688, true), (1688, 780, true),
            (3840, 2160, true), (4096, 4096, false), (.max, .max, false)
        ] {
            #expect(DisplayRequest(id: 1, width: w, height: h).valid == valid)
        }
    }

    @Test func retinaPanelAndExtendedDisplayUseTheirOwnPixelSizes() throws {
        let panel = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        let pixels = CGSize(width: 3456, height: 2234)
        let right = CGRect(x: 1728, y: 0, width: 1902, height: 1170)
        let (region, main) = try #require(DisplayRegion.pixelLayout(monitor: right, other: panel, otherPixels: pixels))
        #expect(main.x == 0 && main.width == 3456 && main.height == 2234)
        #expect(region.x == 3456 && region.y == 0)
        #expect(region.width == 1902 && region.height == 1170)
        #expect(region.desktopWidth == 5358 && region.desktopHeight == 2234)

        let below = CGRect(x: 0, y: 1117, width: 764, height: 1160)
        let (lower, _) = try #require(DisplayRegion.pixelLayout(monitor: below, other: panel, otherPixels: pixels))
        #expect(lower.x == 0 && lower.y == 2234)
        #expect(lower.desktopWidth == 3456 && lower.desktopHeight == 3394)

        let left = CGRect(x: -764, y: 0, width: 764, height: 1160)
        let (first, shifted) = try #require(DisplayRegion.pixelLayout(monitor: left, other: panel, otherPixels: pixels))
        #expect(shifted.x == 764 && shifted.y == 0)
        #expect(first.x == 0 && first.desktopWidth == 4220)
        #expect(DisplayRegion.pixelLayout(monitor: left, other: panel, otherPixels: panel.size) == nil)
    }

    @Test func pointerUsesLogicalDesktopCoordinates() {
        let desktop = CGRect(x: -764, y: -400, width: 2492, height: 1517)
        let pointer = DisplayPointer(location: CGPoint(x: -0.5, y: 120), desktop: desktop)
        #expect(pointer.x == 763 && pointer.y == 520)
    }

    @Test func desktopOriginCanBeNegative() throws {
        let monitor = CGRect(x: 0, y: -400, width: 780, height: 1688)
        let desktop = CGRect(x: -1920, y: -400, width: 2700, height: 1688)
        let region = try #require(DisplayRegion(monitor: monitor, desktop: desktop))
        #expect(region.x == 1920 && region.y == 0)
        #expect(region.width == 780 && region.height == 1688)
        #expect(DisplayRegion(monitor: desktop, desktop: monitor) == nil)
    }
}
