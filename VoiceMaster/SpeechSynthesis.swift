import Foundation

/// One immutable configuration for all segments and retries of a reply.
struct SpeechSynthesis {
    let path: String
    private let voice: RoleVoice
    private let language: String

    init(role: VoiceRole) {
        voice = role.voice
        switch voice {
        case .kokoroEnglish:
            path = "/tts/kokoro"
            language = "en-us"
        case .qwenEnglish, .qwenJapanese:
            path = "/tts/qwen3"
            language = role.speechLanguage.rawValue
        }
    }

    func request(text: String) -> [String: String] {
        ["type": "response.create", "text": text, "voice": voice.rawValue, "language": language]
    }

    static func acceptsFormat(_ event: [String: Any]) -> Bool {
        event["type"] as? String == "response.audio.started" &&
        event["sample_rate"] as? Int == 24_000 &&
        event["channels"] as? Int == 1 &&
        event["format"] as? String == "pcm_s16le"
    }
}
