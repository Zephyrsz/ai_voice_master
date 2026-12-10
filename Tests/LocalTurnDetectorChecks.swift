import Foundation

@main
struct LocalTurnDetectorChecks {
    static func main() {
        let silence = Data(repeating: 0, count: 640)
        let voice = Data((0..<320).flatMap { _ in [UInt8(0), UInt8(16)] })
        var detector = LocalTurnDetector()
        for _ in 0..<12 { precondition(detector.ingest(silence) == nil) }
        for _ in 0..<4 { precondition(detector.ingest(voice) == nil) }
        precondition(detector.ingest(silence) == nil)
        for _ in 0..<4 { precondition(detector.ingest(voice) == nil) }
        guard case .started? = detector.ingest(voice) else { preconditionFailure("No speech start") }
        for _ in 0..<20 { precondition(detector.ingest(silence) == nil) }
        precondition(detector.ingest(voice) == nil)
        for _ in 0..<31 { precondition(detector.ingest(silence) == nil) }
        guard case let .finished(result)? = detector.ingest(silence) else {
            preconditionFailure("No finalized turn")
        }
        precondition(result.count == 37 * 640)
        precondition(result.prefix(640) == silence)
        for _ in 0..<50 { precondition(detector.ingest(silence) == nil) }

        detector = LocalTurnDetector()
        for _ in 0..<4 { precondition(detector.ingest(voice) == nil) }
        guard case .started? = detector.ingest(voice) else { preconditionFailure("No second turn") }
        for _ in 5..<1499 { precondition(detector.ingest(voice) == nil) }
        guard case let .finished(longTurn)? = detector.ingest(voice) else {
            preconditionFailure("No maximum-duration boundary")
        }
        precondition(longTurn.count == 960_000)
        print("Local turn detector checks passed")
    }
}
