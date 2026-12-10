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
        timeout(id, seconds: 100, message: "回复超时")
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

    private func timeout(_ id: UUID, seconds: Int, message: String) {
        deadline = Task {
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard id == generation else { return }
            stopReply()
            status = message
        }
    }

    private func transcribe(_ pcm: Data, id: UUID) async throws -> String? {
        let socket = try open(modelHost, "/asr/v1/realtime", "models")
        defer { socket.close() }
        let ready = try Socket.decode(await socket.task.receive())
        try check(id)
        guard ready["type"] as? String == "session.created", ready["sample_rate"] as? Int == 16000,
              ready["channels"] as? Int == 1, ready["audio_format"] as? String == "pcm_s16le" else {
            throw VoiceError.message("ASR 音频规格不兼容。")
        }
        try await socket.send(["type": "session.update", "language": language, "emotion_enabled": false])
        for offset in stride(from: 0, to: pcm.count, by: 640) {
            try check(id)
            try await socket.task.send(.data(pcm.subdata(in: offset..<min(offset + 640, pcm.count))))
        }
        try await socket.send(["type": "input_audio.commit"])
        while true {
            let event = try Socket.decode(await socket.task.receive())
            try check(id)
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

    private func receiveSpeech(_ socket: Socket, id: UUID) async throws -> Data {
        var reply = ReplyPCM()
        while true {
            let frame = try await socket.task.receive()
            try check(id)
            switch frame {
            case let .data(pcm):
                try reply.append(pcm)
                status = "正在合成语音…"
            case .string:
                if try Socket.decode(frame)["type"] as? String == "done" {
                    return try reply.finish()
                }
            @unknown default:
                throw VoiceError.message("未知音频帧。")
            }
        }
    }

    private func answer(_ id: UUID) async throws {
        let index = messages.count
        assistantIndex = index
        messages.append(Message(role: "assistant", text: ""))
        let llm = try open(modelHost, "/ws/v1/chat/completions", "models")
        defer { llm.close() }
        try await llm.send([
            "model": "Qwen/Qwen4-35B-A3B-FP8", "stream": true,
            "messages": Array(history.suffix(24)), "max_tokens": 512,
            "chat_template_kwargs": ["enable_thinking": false, "reasoning_effort": "off"],
        ])
        var pending = ""
        var tts: Socket?
        var reader: Task<Data, Error>?
        defer {
            reader?.cancel()
            tts?.close()
        }
        while true {
            let frame = try await llm.task.receive()
            try check(id)
            let done: Bool
            if case .string("[DONE]") = frame {
                done = true
            } else {
                done = false
                let event = try Socket.decode(frame)
                let choices = event["choices"] as? [[String: Any]]
                let delta = choices?.first?["delta"] as? [String: Any]
                if let text = delta?["content"] as? String {
                    pending += text
                    messages[index].text += text
                }
            }
            while let segment = takeSegment(&pending, final: done) {
                if tts == nil {
                    let socket = try await beginSpeech()
                    try check(id)
                    tts = socket
                    reader = Task { try await receiveSpeech(socket, id: id) }
                }
                if let tts { try await tts.send(["type": "text", "text": segment]) }
            }
            if done { break }
        }
        let text = messages[index].text
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw VoiceError.message("模型返回空回复。")
        }
        if let tts, let reader {
            try await tts.send(["type": "end"])
            let pcm = try await reader.value
            try check(id)
            status = "正在朗读"
            try audio.playReply(pcm)
            while audio.hasPendingPlayback {
                try await Task.sleep(for: .milliseconds(25))
                try check(id)
            }
        }
        try check(id)
        history.append(["role": "assistant", "content": text])
    }

    private func takeSegment(_ pending: inout String, final: Bool) -> String? {
        let boundary = pending.indices.first { index in
            let character = pending[index]
            if "。！？!?\n".contains(character) { return true }
            return character == "." && pending.index(after: index) < pending.endIndex
                && pending[pending.index(after: index)].isWhitespace
                && pending[..<index].split(whereSeparator: { $0.isWhitespace }).last?.count ?? 0 > 3
        }
        let end: String.Index
        if let boundary {
            end = pending.index(after: boundary)
        } else if pending.count >= 160 {
            let limit = pending.index(pending.startIndex, offsetBy: 160)
            end = pending[..<limit].lastIndex(where: { $0.isWhitespace }).map { pending.index(after: $0) } ?? limit
        } else if final && !pending.isEmpty {
            end = pending.endIndex
        } else {
            return nil
        }
        let text = pending[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
        pending.removeSubrange(..<end)
        return text.isEmpty ? takeSegment(&pending, final: final) : text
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
