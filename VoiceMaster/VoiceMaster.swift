import AVFoundation
import Security
import SwiftUI

enum VoiceError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        if case let .message(text) = self { return text }
        return nil
    }
}

struct Socket {
    let task: URLSessionWebSocketTask

    init(host: String, path: String, token: String) throws {
        guard let url = URL(string: host + path), url.scheme == "wss", url.host != nil else {
            throw VoiceError.message("请输入有效的 WSS 网关地址。")
        }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        task = GatewayTrust.session.webSocketTask(with: request)
        task.resume()
    }

    func send(_ json: [String: Any]) async throws {
        let data = try JSONSerialization.data(withJSONObject: json)
        try await task.send(.string(String(decoding: data, as: UTF8.self)))
    }

    func close() { task.cancel(with: .goingAway, reason: nil) }

    static func decode(_ frame: URLSessionWebSocketTask.Message) throws -> [String: Any] {
        guard case let .string(text) = frame,
              let json = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
            throw VoiceError.message("服务器返回了无效的消息。")
        }
        if json["type"] as? String == "error" || json["error"] != nil {
            throw VoiceError.message("服务无法完成当前请求。")
        }
        return json
    }
}

final class GatewayTrust: NSObject, URLSessionDelegate {
    static let session = URLSession(configuration: .ephemeral, delegate: GatewayTrust(), delegateQueue: nil)

    func urlSession(
        _ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard challenge.protectionSpace.host == "8.219.245.79",
              challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let url = Bundle.main.url(forResource: "wuying", withExtension: "der"),
              let bytes = try? Data(contentsOf: url),
              let anchor = SecCertificateCreateWithData(nil, bytes as CFData) else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        guard SecTrustSetAnchorCertificates(trust, [anchor] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustEvaluateWithError(trust, nil) else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
}

enum Credentials {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "VoiceMaster",
    ]

    static func provisionBundledToken(for host: String) {
        guard host == "wss://8.219.245.79", read("models").isEmpty,
              let url = Bundle.main.url(forResource: "local-wuying", withExtension: "token"),
              let contents = try? String(contentsOf: url, encoding: .utf8) else { return }
        let token = contents.trimmingCharacters(in: .whitespacesAndNewlines)
        if !token.isEmpty { _ = save(token, for: "models") }
    }

    static func read(_ account: String) -> String {
        var attributes = query
        attributes[kSecAttrAccount as String] = account
        attributes[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(attributes as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    static func save(_ value: String, for account: String) -> Bool {
        var attributes = query
        attributes[kSecAttrAccount as String] = account
        let data = [kSecValueData as String: Data(value.utf8)]
        let status = SecItemUpdate(attributes as CFDictionary, data as CFDictionary)
        if status != errSecItemNotFound { return status == errSecSuccess }
        attributes.merge(data) { _, new in new }
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }
}

@MainActor
final class Conversation: ObservableObject {
    struct Message: Identifiable {
        let id = UUID()
        let role: String
        var text: String
        var stopped = false
    }

    @Published var status = "未开始"
    @Published var messages: [Message] = []
    @Published var active = false
    @Published var busy = false
    @Published var manual = false
    @Published var recording = false
    @Published var level = 0.0

    private let audio = VoiceAudio()
    private var operation: Task<Void, Never>?
    private var deadline: Task<Void, Never>?
    private var sockets: [Socket] = []
    private var detector = LocalTurnDetector()
    private var listening = false
    private var recorded = Data()
    private var history: [[String: String]] = []
    private var generation = UUID()
    private var assistantIndex: Int?
    private var retry = false
    private var modelHost = ""
    private var language = "auto"
    private static let speechConcurrency = 3
    /// The reply is read aloud, so anything a voice cannot pronounce has to stay out of it.
    private static let spokenStyle = """
        你的回复会被直接转换成语音朗读给用户。以下规则优先于其他任何指令：
        1. 始终使用用户最后一句话所用的语言回答。用户说中文就用中文回答，用户说英文就用英文回答，不要自行切换成别的语言。
        2. 直接回答，不要复述、翻译或评论用户的问题，也不要提到这些要求。
        3. 只输出可以朗读的纯文本，不要使用任何 emoji 或表情符号。
        4. 不要使用 Markdown 或其他排版符号，包括星号、井号、反引号、下划线、破折号列表、编号列表和表格。
        5. 只使用正常的标点符号：逗号、句号、问号、感叹号、顿号、冒号、分号。
        6. 需要分点说明时，用“第一”“第二”“另外”“最后”这样的口语连接词，不要用符号表示层级。
        7. 用自然的口语短句回答，先说结论，除非用户要求详细说明，否则保持简短。
        8. 网址、代码和公式不适合朗读，请用一句话描述它们的内容。
        """
    private var lastProgress = Date()
    private var stitcher = OrderedPCM()

    func start(model: String, language: String) {
        guard !active else { return }
        Credentials.provisionBundledToken(for: model)
        active = true
        history = []
        messages = []
        modelHost = model
        self.language = language
        status = "准备麦克风…"
        let id = generation
        operation = Task {
            let allowed = await AVAudioApplication.requestRecordPermission()
            guard id == generation else { return }
            guard allowed else {
                end(status: "请在系统设置中允许使用麦克风。")
                return
            }
            do {
                try audio.start(echoCancellation: false) { [weak self] frame, level in
                    DispatchQueue.main.async { self?.capture(frame, level: level) }
                }
                listen()
            } catch {
                end(status: error.localizedDescription)
            }
        }
    }

    func end(status: String = "会话已结束") {
        resetWork()
        active = false
        manual = false
        audio.stop()
        self.status = status
    }

    func stopReply() {
        if let assistantIndex { messages[assistantIndex].stopped = true }
        retry = false
        listen()
    }

    func useManual() {
        if let assistantIndex { messages[assistantIndex].stopped = true }
        retry = false
        resetWork()
        manual = true
        status = "手动模式，点击开始录音。"
    }

    func toggleRecording() {
        guard active, manual, !busy else { return }
        if recording {
            recording = false
            let pcm = recorded
            recorded = Data()
            if !pcm.isEmpty { submit(pcm) }
        } else {
            recording = true
            status = "正在录音"
        }
    }

    func retryReply() {
        guard active, retry, !busy else { return }
        retry = false
        launchReply(pcm: nil)
    }

    var canRetry: Bool { retry && !busy }

    private func resetWork() {
        generation = UUID()
        operation?.cancel()
        deadline?.cancel()
        sockets.forEach { $0.close() }
        sockets.removeAll()
        detector = LocalTurnDetector()
        listening = false
        audio.flush()
        recorded = Data()
        recording = false
        busy = false
        assistantIndex = nil
        stitcher = OrderedPCM()
    }

    private func capture(_ frame: Data, level: Double) {
        guard active, !busy else { return }
        self.level = level
        if recording {
            recorded.append(frame)
            if recorded.count >= 960_000 { toggleRecording() }
        }
        guard listening else { return }
        switch detector.ingest(frame) {
        case .started:
            status = "正在说话"
        case let .finished(pcm):
            submit(pcm)
        case nil:
            break
        }
    }

    func useAutomatic() {
        manual = false
        retry = false
        listen()
    }

    private func listen() {
        resetWork()
        if manual {
            status = "手动模式，点击开始录音。"
        } else {
            listening = true
            status = "正在听"
        }
    }

    private func submit(_ pcm: Data) {
        retry = false
        launchReply(pcm: pcm)
    }

    private func launchReply(pcm: Data?) {
        resetWork()
        busy = true
        let id = generation
        progress()
        watchdog(id)
        operation = Task {
            do {
                if let pcm {
                    status = "正在识别…"
                    guard let text = try await transcribe(pcm, id: id) else {
                        listen()
                        status = "没有识别到语音，请再说一次。"
                        return
                    }
                    messages.append(Message(role: "user", text: text))
                    history.append(["role": "user", "content": text])
                }
                status = "正在生成…"
                try await answer(id)
                listen()
            } catch {
                guard id == generation else { return }
                let failedAssistant = assistantIndex
                if let failedAssistant { messages[failedAssistant].stopped = true }
                listen()
                retry = failedAssistant != nil
                status = "本轮失败。 " + error.localizedDescription
            }
        }
    }

    private func open(_ host: String, _ path: String, _ account: String) throws -> Socket {
        let token = Credentials.read(account)
        guard !token.isEmpty else { throw VoiceError.message("请在设置中填写服务凭据。") }
        let socket = try Socket(host: host, path: path, token: token)
        sockets.append(socket)
        return socket
    }

    private func check(_ id: UUID) throws {
        guard id == generation else { throw CancellationError() }
        try Task.checkCancellation()
    }

    private func progress() { lastProgress = Date() }

    /// Ends the turn only when nothing has moved for a while, so long replies are not cut short.
    private func watchdog(_ id: UUID) {
        deadline = Task {
            while true {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard id == generation else { return }
                if Date().timeIntervalSince(lastProgress) > 30 {
                    stopReply()
                    status = "回复超时"
                    return
                }
            }
        }
    }

    private func transcribe(_ pcm: Data, id: UUID) async throws -> String? {
        let socket = try open(modelHost, "/asr/v1/realtime", "models")
        defer { socket.close() }
        let ready = try Socket.decode(await socket.task.receive())
        try check(id)
        progress()
        guard ready["type"] as? String == "session.created", ready["sample_rate"] as? Int == 16000,
              ready["channels"] as? Int == 1, ready["audio_format"] as? String == "pcm_s16le" else {
            throw VoiceError.message("ASR 音频规格不兼容。")
        }
        try await socket.send(["type": "session.update", "language": language, "emotion_enabled": false])
        for offset in stride(from: 0, to: pcm.count, by: 640) {
            try check(id)
            progress()
            try await socket.task.send(.data(pcm.subdata(in: offset..<min(offset + 640, pcm.count))))
        }
        try await socket.send(["type": "input_audio.commit"])
        while true {
            let event = try Socket.decode(await socket.task.receive())
            try check(id)
            progress()
            if event["type"] as? String == "transcription.completed" {
                let text = (event["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? nil : text
            }
        }
    }

    private func beginSpeech() async throws -> Socket {
        let socket = try open(modelHost, "/tts/cosyvoice", "models")
        try await socket.send(["type": "start"])
        let format = try Socket.decode(await socket.task.receive())
        guard format["type"] as? String == "audio_format", format["sample_rate"] as? Int == 24000,
              format["channels"] as? Int == 1, format["format"] as? String == "pcm_s16le" else {
            throw VoiceError.message("TTS 音频规格不兼容。")
        }
        return socket
    }

    /// Synthesizes one segment on its own connection and queues its audio for playback once complete.
    private func synthesize(_ text: String, segment: Int, socket: Socket?, id: UUID) async throws {
        var socket = socket
        var attempts = 0
        while true {
            do {
                let tts: Socket
                if let socket { tts = socket } else { tts = try await beginSpeech() }
                defer { tts.close() }
                try check(id)
                try await tts.send(["type": "text", "text": text])
                try await tts.send(["type": "end"])
                while true {
                    let frame = try await tts.task.receive()
                    try check(id)
                    progress()
                    switch frame {
                    case let .data(pcm):
                        stitcher.append(pcm, segment: segment)
                    case .string:
                        if try Socket.decode(frame)["type"] as? String == "done" {
                            try deliver(stitcher.finish(segment: segment))
                            return
                        }
                    @unknown default:
                        throw VoiceError.message("未知音频帧。")
                    }
                }
            } catch {
                // The gateway drops connections mid-synthesis often enough that one segment must not sink the reply.
                // Only transport failures are worth another connection; protocol and playback errors would repeat.
                guard id == generation, !Task.isCancelled, attempts < 2,
                      !(error is VoiceError), !(error is CancellationError) else { throw error }
                attempts += 1
                socket = nil
                stitcher.restart(segment: segment)
            }
        }
    }

    private func deliver(_ chunks: [Data]) throws {
        for chunk in chunks {
            try audio.play(chunk)
            status = "正在朗读"
        }
    }

    /// Recent history with the speaking rules attached to the latest user turn. The gateway adds its own
    /// English system prompt, and a second system message makes the model answer Chinese in English.
    private func spokenMessages() -> [[String: String]] {
        var recent = Array(history.suffix(24))
        if let last = recent.lastIndex(where: { $0["role"] == "user" }) {
            let rules = Self.spokenStyle.replacingOccurrences(of: "\n", with: " ")
            recent[last]["content"] = "（回复要求：\(rules)）\n\n" + (recent[last]["content"] ?? "")
        }
        return recent
    }

    private func answer(_ id: UUID) async throws {
        let index = messages.count
        assistantIndex = index
        messages.append(Message(role: "assistant", text: ""))
        let llm = try open(modelHost, "/ws/v1/chat/completions", "models")
        defer { llm.close() }
        try await llm.send([
            "model": "Qwen/Qwen4-35B-A3B-FP8", "stream": true,
            "messages": spokenMessages(), "max_tokens": 512,
            "chat_template_kwargs": ["enable_thinking": false, "reasoning_effort": "off"],
        ])
        // Connect to TTS while the model is still thinking, so the first segment goes out at once.
        let warm = Task { try await beginSpeech() }
        var splitter = SegmentSplitter()
        var jobs: [Task<Void, Error>] = []
        defer {
            warm.cancel()
            jobs.forEach { $0.cancel() }
        }
        while true {
            let frame = try await llm.task.receive()
            try check(id)
            progress()
            var segments: [String] = []
            let done: Bool
            if case .string("[DONE]") = frame {
                done = true
                segments = splitter.finish()
            } else {
                done = false
                let event = try Socket.decode(frame)
                let choices = event["choices"] as? [[String: Any]]
                let delta = choices?.first?["delta"] as? [String: Any]
                if let text = delta?["content"] as? String {
                    messages[index].text += text
                    segments = splitter.feed(text)
                }
            }
            for text in segments {
                let number = jobs.count
                // Synthesis runs slower than playback, so several segments are prepared ahead of the one playing.
                if number >= Self.speechConcurrency {
                    try await jobs[number - Self.speechConcurrency].value
                    try check(id)
                }
                jobs.append(Task {
                    let socket = number == 0 ? try? await warm.value : nil
                    try await synthesize(text, segment: number, socket: socket, id: id)
                })
            }
            if done { break }
        }
        let text = messages[index].text
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw VoiceError.message("模型返回空回复。")
        }
        for job in jobs {
            try await job.value
            try check(id)
        }
        var remaining = audio.pendingPlayback
        while remaining > 0 {
            try await Task.sleep(for: .milliseconds(25))
            try check(id)
            guard audio.isRunning else { throw VoiceError.message("音频播放已中断。") }
            // Only audio actually finishing counts, so a stalled player still trips the watchdog.
            if audio.pendingPlayback < remaining { progress() }
            remaining = audio.pendingPlayback
        }
        history.append(["role": "assistant", "content": text])
    }
}

final class SettingsDraft: ObservableObject {
    @Published var presented = false
    @Published var modelToken = ""
    @Published var error = false
}

@main
struct VoiceMasterApp: App {
    @Environment(\.scenePhase) private var phase
    @StateObject private var conversation = Conversation()
    @AppStorage("modelHost") private var models = "wss://8.219.245.79"
    @AppStorage("language") private var language = "auto"
    @StateObject private var draft = SettingsDraft()

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                VStack(alignment: .leading, spacing: 14) {
                    Text(conversation.status).font(.headline)
                    if conversation.active && !conversation.busy {
                        ProgressView(value: conversation.level).accessibilityLabel("麦克风音量")
                    }
                    ScrollView {
                        ScrollViewReader { proxy in
                            LazyVStack(alignment: .leading, spacing: 16) {
                                ForEach(conversation.messages) { message in
                                    VStack(alignment: .leading) {
                                        Text(message.role == "user" ? "你" : "助手").font(.caption)
                                        Text(message.text.isEmpty ? "…" : message.text)
                                        if message.stopped { Text("已停止").font(.caption) }
                                    }.id(message.id)
                                }
                            }
                            .onChange(of: conversation.messages.count) {
                                if let last = conversation.messages.last { proxy.scrollTo(last.id, anchor: .bottom) }
                            }
                        }
                    }
                    if conversation.canRetry { Button("重试回复") { conversation.retryReply() } }
                    if conversation.active {
                        if conversation.busy { Button("停止回复") { conversation.stopReply() } }
                        if conversation.manual && !conversation.busy {
                            Button(conversation.recording ? "提交录音" : "开始录音") { conversation.toggleRecording() }
                            if !conversation.recording { Button("恢复自动监听") { conversation.useAutomatic() } }
                        } else if !conversation.manual && !conversation.busy {
                            Button("切换到手动录音") { conversation.useManual() }
                        }
                        Button("结束会话", role: .destructive) { conversation.end() }
                    } else {
                        Button("开始会话") { conversation.start(model: models, language: language) }
                            .buttonStyle(.borderedProminent)
                    }
                }
                .padding()
                .navigationTitle("Voice Master")
                .toolbar {
                    Button("设置") {
                        Credentials.provisionBundledToken(for: models)
                        draft.modelToken = Credentials.read("models")
                        draft.error = false
                        draft.presented = true
                    }.disabled(conversation.active)
                }
                .sheet(isPresented: $draft.presented) { settingsView }
            }
            .onChange(of: phase) { if phase == .background && conversation.active { conversation.end() } }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { event in
                if conversation.active,
                   event.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue {
                    conversation.end(status: "音频已中断，可以重新开始会话。")
                }
            }
        }
    }

    private var settingsView: some View {
        NavigationStack {
            Form {
                TextField("Wuying WSS 基础地址", text: $models).textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("Wuying Bearer token", text: $draft.modelToken)
                Picker("识别语言", selection: $language) {
                    Text("自动").tag("auto")
                    Text("中文").tag("zh")
                    Text("English").tag("en")
                }
                if draft.error { Text("凭据保存失败。").foregroundStyle(.red) }
            }
            .navigationTitle("设置")
            .toolbar {
                Button("完成") {
                    draft.error = !Credentials.save(draft.modelToken, for: "models")
                    if !draft.error { draft.presented = false }
                }
            }
        }
    }
}
