import Foundation

/// Collects PCM from concurrently synthesized segments and releases it one whole segment at a time,
/// in segment order. Playing only complete segments keeps pauses between sentences, never inside one.
struct OrderedPCM {
    private var head = 0
    private var buffers: [Int: Data] = [:]
    private var finished: Set<Int> = []

    mutating func append(_ data: Data, segment: Int) {
        buffers[segment, default: Data()].append(data)
    }

    /// Marks a segment fully synthesized and returns the audio of every segment now ready to play.
    mutating func finish(segment: Int) -> [Data] {
        finished.insert(segment)
        var ready: [Data] = []
        while finished.remove(head) != nil {
            // Frames may split a 16-bit sample, so only the segment as a whole is trimmed to full samples.
            if var audio = buffers.removeValue(forKey: head) {
                if !audio.count.isMultiple(of: 2) { audio.removeLast() }
                if !audio.isEmpty { ready.append(audio) }
            }
            head += 1
        }
        return ready
    }

    /// Drops what a failed attempt received, before the segment is synthesized again.
    mutating func restart(segment: Int) {
        buffers[segment] = nil
    }
}
