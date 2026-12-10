import Foundation

/// Counts 20 ms frames of 16 kHz PCM. All buffering belongs to the active call.
struct LocalTurnDetector {
    enum Event {
        case started
        case finished(Data)
    }

    private let frameBytes = 640
    private var prefix: [Data] = []
    private var utterance = Data()
    private var voicedFrames = 0
    private var silentFrames = 0
    private var noiseFloor = 0.002

    mutating func ingest(_ frame: Data) -> Event? {
        guard frame.count == frameBytes else { return nil }
        let rms = frame.withUnsafeBytes { bytes in
            var power = 0.0
            for offset in stride(from: 0, to: frameBytes, by: 2) {
                let sample = bytes.loadUnaligned(fromByteOffset: offset, as: Int16.self)
                let value = Double(Int16(littleEndian: sample)) / 32768
                power += value * value
            }
            return sqrt(power / Double(frameBytes / 2))
        }
        let listening = utterance.isEmpty
        let voiced = rms >= max(listening ? 0.012 : 0.008, noiseFloor * (listening ? 3.5 : 2.5))
        if listening {
            if !voiced { noiseFloor = min(0.012, noiseFloor * 0.98 + rms * 0.02) }
            prefix.append(frame)
            if prefix.count > 12 { prefix.removeFirst() }
            voicedFrames = voiced ? voicedFrames + 1 : 0
            guard voicedFrames >= 5 else { return nil }
            for buffered in prefix { utterance.append(buffered) }
            prefix.removeAll()
            return .started
        }

        utterance.append(frame)
        silentFrames = voiced ? 0 : silentFrames + 1
        guard silentFrames >= 32 || utterance.count >= 30 * 50 * frameBytes else { return nil }
        let trailingFrames = max(0, silentFrames - 4)
        let result = Data(utterance.dropLast(trailingFrames * frameBytes))
        self = LocalTurnDetector()
        return .finished(result)
    }
}
