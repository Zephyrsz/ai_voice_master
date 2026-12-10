import Foundation

struct ReplyPCM {
    enum InvalidAudio: LocalizedError {
        case tooLong, incomplete
        var errorDescription: String? {
            switch self {
            case .tooLong: return "语音回复超过 120 秒。"
            case .incomplete: return "TTS 返回的音频为空或采样不完整。"
            }
        }
    }

    private var bytes = Data()
    private let limit = 24_000 * 2 * 120

    mutating func append(_ fragment: Data) throws {
        guard fragment.count <= limit - bytes.count else { throw InvalidAudio.tooLong }
        bytes.append(fragment)
    }

    func finish() throws -> Data {
        guard !bytes.isEmpty, bytes.count.isMultiple(of: 2) else { throw InvalidAudio.incomplete }
        return bytes
    }
}
