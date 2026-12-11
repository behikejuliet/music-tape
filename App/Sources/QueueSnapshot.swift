import Foundation

struct QueueSnapshot: Codable, Equatable {
    var trackIDs: [UUID]
    var index: Int
    var position: Double
    var repeatMode: RepeatMode

    /// Keep duplicate entries and the selected occurrence, not just its UUID.
    func restored(available: Set<UUID>) -> (ids: [UUID], index: Int)? {
        guard trackIDs.indices.contains(index), available.contains(trackIDs[index]) else { return nil }
        let before = trackIDs.prefix(index).filter { available.contains($0) }
        let after = trackIDs.dropFirst(index + 1).filter { available.contains($0) }
        return (before + [trackIDs[index]] + after, before.count)
    }
}
