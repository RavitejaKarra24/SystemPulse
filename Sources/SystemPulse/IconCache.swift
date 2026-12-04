import AppKit
import Foundation

/// Thread-safe, session-only process icon cache with O(1) LRU eviction and a strict entry-count bound.
/// Callers must not mutate an image after sharing it through this cache.
final class IconCache: @unchecked Sendable {
    static let defaultCapacity = 512
    static let shared = IconCache()

    private final class Node {
        let key: String
        var image: NSImage
        var prev: Node?
        var next: Node?

        init(key: String, image: NSImage) {
            self.key = key
            self.image = image
        }
    }

    let capacity: Int
    private var nodes: [String: Node] = [:]
    private var head: Node?  // Least recently used
    private var tail: Node?  // Most recently used
    private let lock = NSLock()

    init(capacity: Int = IconCache.defaultCapacity) {
        self.capacity = max(0, capacity)
    }

    var count: Int {
        lock.withLock { nodes.count }
    }

    func get(_ key: String) -> NSImage? {
        lock.withLock {
            guard let node = nodes[key] else { return nil }
            moveToTail(node)
            return node.image
        }
    }

    func set(_ image: NSImage, for key: String) {
        lock.withLock {
            guard capacity > 0 else { return }
            if let existing = nodes[key] {
                existing.image = image
                moveToTail(existing)
                return
            }
            if nodes.count == capacity, let oldest = head {
                removeNode(oldest)
                nodes.removeValue(forKey: oldest.key)
            }
            let node = Node(key: key, image: image)
            appendToTail(node)
            nodes[key] = node
        }
    }

    func clear() {
        lock.withLock {
            var cursor = head
            while let current = cursor {
                cursor = current.next
                current.prev = nil
                current.next = nil
            }
            head = nil
            tail = nil
            nodes.removeAll()
        }
    }

    private func appendToTail(_ node: Node) {
        node.prev = tail
        node.next = nil
        if let tail {
            tail.next = node
        } else {
            head = node
        }
        tail = node
    }

    private func removeNode(_ node: Node) {
        if let prev = node.prev {
            prev.next = node.next
        } else {
            head = node.next
        }
        if let next = node.next {
            next.prev = node.prev
        } else {
            tail = node.prev
        }
        node.prev = nil
        node.next = nil
    }

    private func moveToTail(_ node: Node) {
        guard tail !== node else { return }
        removeNode(node)
        appendToTail(node)
    }
}
