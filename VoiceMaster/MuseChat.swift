import Foundation

struct MuseChat {
    static let path = "/meta/ws/v1/chat/completions"
    static let model = "meta-models/Muse-Glimmer-1.5-30B-NVFP4"

    static func request(messages: [[String: String]]) -> [String: Any] {
        [
            "model": model, "messages": messages, "stream": true,
            "temperature": 0, "max_tokens": 512, "reasoning_effort": "none"
        ]
    }

    enum StreamError: LocalizedError {
        case wrongModel, missingModel, invalidFrame, emptyReply

        var errorDescription: String? {
            switch self {
            case .wrongModel: "网关返回的模型与 Muse 配置不符。"
            case .missingModel: "回复未包含 Muse 模型标识。"
            case .invalidFrame: "Muse 返回了无效的消息。"
            case .emptyReply: "模型返回空回复。"
            }
        }
    }

    private var identified = false
    private var pending = ""
    private var hasContent = false

    // Hold early text until a frame identifies the model. Reasoning never reaches speech or history.
    mutating func receive(_ event: [String: Any]) throws -> String {
        if let model = event["model"], !(model is NSNull) {
            guard model as? String == Self.model else { throw StreamError.wrongModel }
            identified = true
        }
        if let choice = (event["choices"] as? [[String: Any]])?.first {
            let delta = choice["delta"] as? [String: Any]
            if let content = delta?["content"], !(content is NSNull) {
                guard let text = content as? String else { throw StreamError.invalidFrame }
                pending += text
            }
        } else if event["usage"] == nil {
            throw StreamError.invalidFrame
        }
        guard identified else { return "" }
        if !pending.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { hasContent = true }
        defer { pending = "" }
        return pending
    }

    func finish() throws {
        guard identified else { throw StreamError.missingModel }
        guard hasContent else { throw StreamError.emptyReply }
    }
}
