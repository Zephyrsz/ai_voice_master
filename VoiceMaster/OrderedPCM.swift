import Foundation

/// Reorders PCM arriving from concurrently synthesized segments into one gapless stream.
/// The head segment's audio passes straight through; later segments wait their turn.
struct OrderedPCM {
    private var head = 0
    private var buffers: [Int: Data] = [:]
    private var carry: [Int: UInt8] = [:]
    private var finished: Set<Int> = []
    private var delivered: [Int: Int] = [:]
    private var skip: [Int: Int] = [:]

    mutating func append(_ data: Data, segment: Int) -> [Data] {
        var data = data
        if let pending = skip[segment] {
            let dropped = min(pending, data.count)
            data = data.dropFirst(dropped)
            skip[segment] = pending == dropped ? nil : pending - dropped
        }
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
        delivered[segment, default: 0] += bytes.count
        return [bytes]
    }

    mutating func finish(segment: Int) -> [Data] {
        finished.insert(segment)
        carry[segment] = nil
        var ready: [Data] = []
        while finished.contains(head) {
            head += 1
            if let buffered = buffers.removeValue(forKey: head) {
                delivered[head, default: 0] += buffered.count
                ready.append(buffered)
            }
        }
        return ready
    }

    /// Call before synthesizing a segment again after its connection dropped. Audio already handed
    /// to the player is skipped in the new rendering, so the listener does not hear it twice.
    mutating func restart(segment: Int) {
        buffers[segment] = nil
        carry[segment] = nil
        finished.remove(segment)
        skip[segment] = delivered[segment]
    }

    func isComplete(count: Int) -> Bool { head >= count }
}
