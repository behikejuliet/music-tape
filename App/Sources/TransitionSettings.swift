import Foundation

enum TransitionMode: String, Codable, CaseIterable, Identifiable {
    case off, gapless, crossfade
    var id: String { rawValue }
    var label: String {
        switch self {
        case .off: return "Normal"
        case .gapless: return "Gapless"
        case .crossfade: return "Crossfade"
        }
    }
}

struct TransitionSettings: Codable, Equatable {
    var mode: TransitionMode = .off
    var seconds: Double = 5

    var boundedSeconds: Double { seconds.isFinite ? min(12, max(1, seconds)) : 5 }

    /// Short tracks never overlap by more than half of either track. This also
    /// leaves enough time to recycle a deck before the following transition.
    func overlap(outgoing: Double, incoming: Double) -> Double {
        guard mode == .crossfade, outgoing.isFinite, incoming.isFinite else { return 0 }
        return max(0, min(boundedSeconds, outgoing / 2, incoming / 2))
    }

    static func gains(progress: Double) -> (outgoing: Float, incoming: Float) {
        let fraction = progress.isFinite ? min(1, max(0, progress)) : 0
        // Complementary linear gains avoid the +3 dB correlated-signal peak of
        // equal-power fades. The shared safety limiter remains downstream.
        return (Float(1 - fraction), Float(fraction))
    }
}
