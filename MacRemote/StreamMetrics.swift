import Foundation
import Observation

struct StreamReport: Decodable, Sendable {
    let fps: UInt16
    let bps: UInt64

    var valid: Bool { fps <= 1000 && bps <= 1_000_000_000_000 }

    var bandwidth: String {
        if bps > 0 && bps < 1000 { return "<1 kb/s" }
        return "\(Int((Double(bps) / 1000).rounded())) kb/s"
    }
}

struct StreamSample: Sendable {
    let report: StreamReport
    let roundTripMS: Int?
}

@MainActor @Observable
final class StreamMetrics {
    private(set) var sample: StreamSample?
    private var expiry: Task<Void, Never>?

    func update(_ value: StreamSample?) {
        expiry?.cancel()
        sample = value
        guard value != nil else { return }
        // A suspended browser can leave the socket open without reporting.
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { self?.sample = nil }
        }
    }
}
