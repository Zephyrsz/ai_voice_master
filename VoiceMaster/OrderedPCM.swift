import Foundation

/// Reorders PCM arriving from concurrently synthesized segments into one gapless stream.
/// The head segment's audio passes straight through; later segments wait their turn.
struct OrderedPCM {
    private var head = 0
    private var buffers: [Int: Data] = [:]
    private var carry: [Int: UInt8] = [:]
    private var finished: Set<Int> = []
    private var delivered: Set<Int> = []

    mutating func append(_ data: Data, segment: Int) -> [Data] {
        var bytes = Data()
        if let first = carry.removeValue(forKey: segment) { bytes.append(first) }
        bytes.append(data)
        // A frame may split a 16-bit sample; hold the odd byte for the next frame.
        if !bytes.count.isMultiple(of: 2) { carry[segment] = bytes.removeLast() }
        guard !bytes.isEmpty else { return [] }
        guard segment == head else {
            buffers[segment, default: Data()].append(bytes)
            return []
        }
        delivered.insert(segment)
        return [bytes]
    }

    mutating func finish(segment: Int) -> [Data] {
        finished.insert(segment)
        carry[segment] = nil
        var ready: [Data] = []
        while finished.contains(head) {
            head += 1
            if let buffered = buffers.removeValue(forKey: head) {
                delivered.insert(head)
                ready.append(buffered)
            }
        }
        return ready
    }

    func hasDelivered(segment: Int) -> Bool { delivered.contains(segment) }

    mutating func discard(segment: Int) {
        buffers[segment] = nil
        carry[segment] = nil
        finished.remove(segment)
    }

    func isComplete(count: Int) -> Bool { head >= count }
}
