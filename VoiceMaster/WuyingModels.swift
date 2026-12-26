import Foundation

/// Matches demo_wuying_1's Muse and Qwen3-TTS Base deployments.
enum WuyingModels {
    static let llmPath = "/meta/ws/v1/chat/completions"
    static let llmModel = "meta-models/Muse-Glimmer-1.5-30B-NVFP4"
    static let ttsPath = "/tts/qwen3"

    static func reply(messages: [[String: String]]) -> [String: Any] {
        [
            "model": llmModel, "stream": true, "messages": messages,
            "max_tokens": 512, "reasoning_effort": "none",
        ]
    }

    static func speech(_ text: String) -> [String: Any] {
        ["type": "response.create", "text": text, "language": "Auto", "voice": "en-1"]
    }
}

struct MuseReply {
    private var modelSeen = false
    private(set) var completed = false

    mutating func receive(_ frame: URLSessionWebSocketTask.Message) throws -> String {
        guard !completed else { throw VoiceError.message("Muse 回复已结束。") }
        if case .string("[DONE]") = frame {
            guard modelSeen else { throw VoiceError.message("回复未确认 Muse 模型。") }
            completed = true
            return ""
        }
        let event = try Socket.decode(frame)
        if let model = event["model"] as? String {
            guard model == WuyingModels.llmModel else {
                throw VoiceError.message("网关返回的 LLM 模型与 Muse 配置不一致。")
            }
            modelSeen = true
        }
        let choices = event["choices"] as? [[String: Any]]
        let delta = choices?.first?["delta"] as? [String: Any]
        // Reasoning fields are never included in the transcript or sent to TTS.
        guard let content = delta?["content"], !(content is NSNull) else { return "" }
        guard let text = content as? String else { throw VoiceError.message("Muse 返回了无效文本。") }
        return text
    }
}

struct QwenSpeech {
    private var started = false
    private var audioBytes = 0
    private(set) var completed = false

    mutating func receive(_ frame: URLSessionWebSocketTask.Message) throws -> Data? {
        guard !completed else { throw VoiceError.message("Qwen3-TTS 回复已结束。") }
        if case let .data(pcm) = frame {
            guard started, !completed else { throw VoiceError.message("TTS 音频事件顺序错误。") }
            audioBytes += pcm.count
            return pcm
        }
        let event = try Socket.decode(frame)
        switch event["type"] as? String {
        case "response.audio.started":
            guard !started, event["sample_rate"] as? Int == 24000,
                  event["channels"] as? Int == 1, event["format"] as? String == "pcm_s16le" else {
                throw VoiceError.message("Qwen3-TTS 音频规格不兼容。")
            }
            started = true
        case "response.completed":
            guard started, audioBytes > 0, audioBytes.isMultiple(of: 2) else {
                throw VoiceError.message("Qwen3-TTS 返回空音频或不完整的 PCM 数据。")
            }
            completed = true
        default:
            throw VoiceError.message("Qwen3-TTS 返回了未知事件。")
        }
        return nil
    }
}
