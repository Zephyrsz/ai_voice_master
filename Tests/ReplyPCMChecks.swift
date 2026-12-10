import Foundation

@main
struct ReplyPCMChecks {
    static func main() throws {
        var reply = ReplyPCM()
        try reply.append(Data([1, 2, 3]))
        do {
            _ = try reply.finish()
            preconditionFailure("Incomplete sample accepted")
        } catch ReplyPCM.InvalidAudio.incomplete {}
        try reply.append(Data())
        try reply.append(Data([4, 5, 6]))
        let result = try reply.finish()
        precondition(result == Data([1, 2, 3, 4, 5, 6]))
        do {
            try reply.append(Data(repeating: 0, count: 5_760_000))
            preconditionFailure("Capacity exceeded")
        } catch ReplyPCM.InvalidAudio.tooLong {}
        print("Reply PCM checks passed")
    }
}
