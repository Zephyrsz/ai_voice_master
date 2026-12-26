import Foundation

@main
struct WuyingModelChecks {
    static func event(_ value: [String: Any]) throws -> URLSessionWebSocketTask.Message {
        .string(String(decoding: try JSONSerialization.data(withJSONObject: value), as: UTF8.self))
    }

    static func rejects(_ operation: () throws -> Void) {
        do {
            try operation()
            preconditionFailure("Expected a protocol error")
        } catch {}
    }

    static func main() async throws {
        let messages = VoiceRole.maya.requestMessages(history: [["role": "user", "content": "Yesterday I go shopping."]])
        let request = WuyingModels.reply(messages: messages)
        precondition(request["model"] as? String == WuyingModels.llmModel)
        precondition(request["reasoning_effort"] as? String == "none")
        precondition(request["chat_template_kwargs"] == nil)
        precondition(request["messages"] as? [[String: String]] == messages)
        let speech = WuyingModels.speech("Hello.")
        precondition(speech["type"] as? String == "response.create")
        precondition(speech["voice"] as? String == "en-1" && speech["language"] as? String == "Auto")

        var muse = MuseReply()
        let reasoning = try event(["model": WuyingModels.llmModel, "choices": [["delta": ["reasoning_content": "private thoughts"]]]])
        let hiddenReasoning = try muse.receive(reasoning)
        precondition(hiddenReasoning.isEmpty)
        let answer = try event(["choices": [["delta": ["content": "Hello."]]]])
        let answerText = try muse.receive(answer)
        precondition(answerText == "Hello.")
        let usage = try event(["choices": [], "usage": ["completion_tokens": 12]])
        let usageText = try muse.receive(usage)
        precondition(usageText.isEmpty)
        let finalText = try muse.receive(.string("[DONE]"))
        precondition(finalText.isEmpty && muse.completed)
        rejects { _ = try muse.receive(answer) }
        var unknown = MuseReply()
        rejects { _ = try unknown.receive(.string("[DONE]")) }
        let wrongModel = try event(["model": "Qwen/Qwen4-35B-A3B-FP8"])
        rejects { _ = try unknown.receive(wrongModel) }
        let reasoningOnly = try event(["error": ["message": "upstream failed"]])
        rejects { _ = try unknown.receive(reasoningOnly) }

        let started = try event(["type": "response.audio.started", "sample_rate": 24000, "channels": 1, "format": "pcm_s16le"])
        let completed = try event(["type": "response.completed"])
        var qwen = QwenSpeech()
        rejects { _ = try qwen.receive(.data(Data([1, 2]))) }
        _ = try qwen.receive(started)
        let firstPCM = try qwen.receive(.data(Data([1])))
        precondition(firstPCM == Data([1]))
        let lastPCM = try qwen.receive(.data(Data([2, 3, 4])))
        precondition(lastPCM == Data([2, 3, 4]))
        _ = try qwen.receive(completed)
        precondition(qwen.completed)
        rejects { _ = try qwen.receive(.data(Data([5, 6]))) }
        var empty = QwenSpeech()
        rejects { _ = try empty.receive(completed) }
        _ = try empty.receive(started)
        rejects { _ = try empty.receive(completed) }
        _ = try empty.receive(.data(Data([1])))
        rejects { _ = try empty.receive(completed) }
        var invalid = QwenSpeech()
        let wrongRate = try event(["type": "response.audio.started", "sample_rate": 16000, "channels": 1, "format": "pcm_s16le"])
        rejects { _ = try invalid.receive(wrongRate) }
        let serverError = try event(["type": "error", "message": "voice not found"])
        rejects { _ = try invalid.receive(serverError) }
        print("Muse and Qwen3-TTS protocol checks passed")

        if CommandLine.arguments.contains("--live") {
            try await live()
        }
    }

    static func live() async throws {
        guard let path = ProcessInfo.processInfo.environment["WUYING_TOKEN_FILE"] else {
            throw VoiceError.message("Set WUYING_TOKEN_FILE to a local Bearer token file.")
        }
        let token = try String(contentsOfFile: path, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw VoiceError.message("Empty token file.") }
        let host = "wss://8.219.245.79"
        let llm = try Socket(host: host, path: WuyingModels.llmPath, token: token)
        defer { llm.close() }
        let history = [["role": "user", "content": "Yesterday I go shopping. What should I cook for dinner? Give me one quick idea."]]
        try await llm.send(WuyingModels.reply(messages: VoiceRole.maya.requestMessages(history: history)))
        var reply = MuseReply()
        var text = ""
        while !reply.completed { text += try reply.receive(await llm.task.receive()) }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw VoiceError.message("Empty Muse answer.")
        }
        print("Live Muse model and DONE verified, answer characters:", text.count)
        // Print this synthetic dialogue only, never the credentials.
        print("Maya synthetic example:", text)
        var splitter = SegmentSplitter()
        let segments = splitter.feed(text) + splitter.finish()
        var ordered = OrderedPCM()
        var bytes = 0
        try await withThrowingTaskGroup(of: (Int, Data).self) { group in
            for (index, segment) in segments.enumerated() {
                // Match Conversation's three concurrent synthesis connections.
                if index >= 3, let (number, audio) = try await group.next() {
                    ordered.append(audio, segment: number)
                    bytes += ordered.finish(segment: number).reduce(0) { $0 + $1.count }
                }
                group.addTask {
                    let tts = try Socket(host: host, path: WuyingModels.ttsPath, token: token)
                    defer { tts.close() }
                    try await tts.send(WuyingModels.speech(segment))
                    var response = QwenSpeech()
                    var pcm = Data()
                    while !response.completed {
                        if let audio = try response.receive(await tts.task.receive()) { pcm.append(audio) }
                    }
                    guard pcm.contains(where: { $0 != 0 }) else { throw VoiceError.message("Silent audio.") }
                    return (index, pcm)
                }
            }
            for try await (number, audio) in group {
                ordered.append(audio, segment: number)
                bytes += ordered.finish(segment: number).reduce(0) { $0 + $1.count }
            }
        }
        print("Live Muse → Qwen3-TTS passed, segments:", segments.count, "PCM bytes:", bytes)
        let tts = try Socket(host: host, path: WuyingModels.ttsPath, token: token)
        defer { tts.close() }
        try await tts.send(WuyingModels.speech("你好，今天我们一起练习英语。"))
        var chinese = QwenSpeech()
        var chineseBytes = Data()
        while !chinese.completed {
            if let audio = try chinese.receive(await tts.task.receive()) { chineseBytes.append(audio) }
        }
        guard chineseBytes.contains(where: { $0 != 0 }) else { throw VoiceError.message("Silent Chinese audio.") }
        print("Live Auto Chinese speech passed, PCM bytes:", chineseBytes.count)
    }
}
