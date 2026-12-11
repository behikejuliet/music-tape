import Foundation

@main
enum QueueSnapshotTests {
    static func main() throws {
        let a = UUID(), b = UUID(), missing = UUID()
        var snapshot = QueueSnapshot(trackIDs: [missing, a, b, a, missing], index: 3, position: 71.25, repeatMode: .all)
        let data = try JSONEncoder().encode(snapshot)
        let decoded = try JSONDecoder().decode(QueueSnapshot.self, from: data)
        precondition(decoded == snapshot)
        let restore = decoded.restored(available: [a, b])!
        precondition(restore.ids == [a, b, a] && restore.index == 2)
        precondition(decoded.position == 71.25 && decoded.repeatMode == .all)
        precondition(snapshot.restored(available: [b]) == nil)
        snapshot.index = -1
        precondition(snapshot.restored(available: [a, b]) == nil)
        snapshot.index = 999
        precondition(snapshot.restored(available: [a, b]) == nil)
        snapshot.trackIDs = []
        precondition(snapshot.restored(available: []) == nil)
        precondition((try? JSONDecoder().decode(QueueSnapshot.self, from: Data("broken".utf8))) == nil)
        print("Queue persistence, duplicate occurrence, unavailable track and corruption tests passed")
    }
}
