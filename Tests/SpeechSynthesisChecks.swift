import Foundation

@main
struct SpeechSynthesisChecks {
    static func main() throws {
        let cases: [(RoleVoice, SpeechLanguage, String, String, String)] = [
            (.kokoroEnglish, .chinese, "/tts/kokoro", "af_heartA", "en-us"),
            (.qwenEnglish, .auto, "/tts/qwen3", "en-1", "Auto"),
            (.qwenEnglish, .english, "/tts/qwen3", "en-1", "English"),
            (.qwenJapanese, .japanese, "/tts/qwen3", "jp-1", "Japanese"),
            (.qwenJapanese, .chinese, "/tts/qwen3", "jp-1", "Chinese")
        ]
        for (voice, language, path, id, expectedLanguage) in cases {
            var role = VoiceRole.maya
            role.voice = voice
            role.speechLanguage = language
            let speech = SpeechSynthesis(role: role)
            precondition(speech.path == path)
            for text in ["Hello!", "こんにちは。", "你好。"] {
                precondition(speech.request(text: text) == [
                    "type": "response.create", "text": text, "voice": id, "language": expectedLanguage
                ])
            }
        }
        let format: [String: Any] = [
            "type": "response.audio.started", "format": "pcm_s16le", "sample_rate": 24000, "channels": 1
        ]
        precondition(SpeechSynthesis.acceptsFormat(format))
        for (key, value) in ["type": "audio_format", "format": "wav", "sample_rate": 16000, "channels": 2] as [String: Any] {
            var invalid = format
            invalid[key] = value
            precondition(!SpeechSynthesis.acceptsFormat(invalid))
        }
        print("Speech synthesis checks passed")
    }
}
