private struct LRUEntry<Key: Hashable, Value> {
    var key: Key
    var value: Value
    var prev: Int
    var next: Int
}

extension LRUEntry: Sendable where Key: Sendable, Value: Sendable {}

/// Fixed-capacity least-recently-used cache backed by a flat array of index-linked nodes.
public struct BoundedLRU<Key: Hashable, Value> {
    public let capacity: Int
    public private(set) var count: Int
    public private(set) var hitCount: Int
    public private(set) var missCount: Int

    private var entries: [LRUEntry<Key, Value>] = []
    private var indexByKey: [Key: Int] = [:]
    private var head: Int = -1
    private var tail: Int = -1

    public init(capacity: Int) {
        self.capacity = max(0, capacity)
        self.count = 0
        self.hitCount = 0
        self.missCount = 0
    }

    /// Non-mutating lookup (does not update recency or hit/miss stats).
    public func peek(_ key: Key) -> Value? {
        guard capacity > 0, let idx = indexByKey[key] else { return nil }
        return entries[idx].value
    }

    /// Mutating lookup: promotes entry to MRU and increments `hitCount` on hit; increments `missCount` on miss.
    public mutating func get(_ key: Key) -> Value? {
        guard capacity > 0, let idx = indexByKey[key] else {
            missCount += 1
            return nil
        }
        moveToHead(idx)
        hitCount += 1
        return entries[idx].value
    }

    /// Inserts or updates `value` at MRU, evicting the LRU entry if at capacity. No-op when `capacity == 0`.
    public mutating func insert(_ value: Value, forKey key: Key) {
        guard capacity > 0 else { return }

        if let existingIdx = indexByKey[key] {
            entries[existingIdx].value = value
            moveToHead(existingIdx)
            return
        }

        if count < capacity {
            let idx = entries.count
            entries.append(LRUEntry(key: key, value: value, prev: -1, next: -1))
            insertAtHead(idx)
            indexByKey[key] = idx
            count += 1
        } else {
            let evictIdx = tail
            indexByKey.removeValue(forKey: entries[evictIdx].key)
            removeNode(evictIdx)
            entries[evictIdx] = LRUEntry(key: key, value: value, prev: -1, next: -1)
            insertAtHead(evictIdx)
            indexByKey[key] = evictIdx
        }
    }

    /// Clears all entries and resets hit/miss counters.
    public mutating func removeAll(keepingCapacity: Bool = true) {
        entries.removeAll(keepingCapacity: keepingCapacity)
        indexByKey.removeAll(keepingCapacity: keepingCapacity)
        head = -1
        tail = -1
        count = 0
        hitCount = 0
        missCount = 0
    }

    private mutating func removeNode(_ idx: Int) {
        let p = entries[idx].prev
        let n = entries[idx].next
        if p != -1 {
            entries[p].next = n
        } else {
            head = n
        }
        if n != -1 {
            entries[n].prev = p
        } else {
            tail = p
        }
        entries[idx].prev = -1
        entries[idx].next = -1
    }

    private mutating func insertAtHead(_ idx: Int) {
        entries[idx].prev = -1
        entries[idx].next = head
        if head != -1 {
            entries[head].prev = idx
        } else {
            tail = idx
        }
        head = idx
    }

    private mutating func moveToHead(_ idx: Int) {
        guard idx != head else { return }
        removeNode(idx)
        insertAtHead(idx)
    }
}

extension BoundedLRU: Sendable where Key: Sendable, Value: Sendable {}
