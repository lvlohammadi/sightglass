/// Fixed-capacity buffer that overwrites its oldest element. Memory use is
/// bounded from the first append, which is what the live graphs need.
public struct RingBuffer<Element: Sendable>: Sendable {
    public let capacity: Int
    private var storage: [Element] = []
    private var head = 0   // index of the oldest element once full

    public init(capacity: Int) {
        precondition(capacity > 0, "RingBuffer needs a positive capacity")
        self.capacity = capacity
        storage.reserveCapacity(capacity)
    }

    public var count: Int { storage.count }
    public var isEmpty: Bool { storage.isEmpty }

    public mutating func append(_ element: Element) {
        if storage.count < capacity {
            storage.append(element)
        } else {
            storage[head] = element
            head = (head + 1) % capacity
        }
    }

    public mutating func removeAll() {
        storage.removeAll(keepingCapacity: true)
        head = 0
    }

    /// Oldest first.
    public var elements: [Element] {
        if storage.count < capacity || head == 0 { return storage }
        return Array(storage[head...]) + Array(storage[..<head])
    }

    public var last: Element? {
        if storage.isEmpty { return nil }
        if storage.count < capacity { return storage[storage.count - 1] }
        return storage[(head + capacity - 1) % capacity]
    }
}
