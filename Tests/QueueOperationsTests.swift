import Foundation

@main
enum QueueOperationsTests {
    static func main() {
        let queue = ["a", "b", "a", "c"]
        precondition(QueueOperations.removing(queue, offsets: IndexSet([1, 3])) == ["a", "a"])
        precondition(QueueOperations.moving(queue, offsets: IndexSet(integer: 0), destination: 4) == ["b", "a", "c", "a"])
        precondition(QueueOperations.moving(queue, offsets: IndexSet([1, 3]), destination: 0) == ["b", "c", "a", "a"])
        precondition(QueueOperations.moving(queue, offsets: IndexSet(integer: 2), destination: 2) == queue)
        precondition(QueueOperations.moving(queue, offsets: IndexSet(integer: 9), destination: 0) == queue)
        precondition(QueueOperations.removing(queue, offsets: IndexSet(integer: 9)) == queue)
        print("QueueOperations tests passed")
    }
}
