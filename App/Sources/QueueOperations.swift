import Foundation

/// Operations are relative to the upcoming portion, never the current track.
enum QueueOperations {
    static func removing<Element>(_ items: [Element], offsets: IndexSet) -> [Element] {
        guard offsets.allSatisfy({ items.indices.contains($0) }) else { return items }
        var result = items
        for index in offsets.reversed() { result.remove(at: index) }
        return result
    }

    static func moving<Element>(_ items: [Element], offsets: IndexSet, destination: Int) -> [Element] {
        guard destination >= 0, destination <= items.count,
              offsets.allSatisfy({ items.indices.contains($0) }) else { return items }
        let selected = offsets.map { items[$0] }
        var result = removing(items, offsets: offsets)
        let insertion = destination - offsets.filter { $0 < destination }.count
        result.insert(contentsOf: selected, at: insertion)
        return result
    }
}
