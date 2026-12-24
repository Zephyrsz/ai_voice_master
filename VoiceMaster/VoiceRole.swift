import Foundation

enum RoleVoice: String, CaseIterable, Codable {
    case kokoroEnglish = "af_heartA"
    case qwenEnglish = "en-1"
    case qwenJapanese = "jp-1"

    var title: String {
        switch self {
        case .kokoroEnglish: "Kokoro · 美式英语"
        case .qwenEnglish: "Qwen3-TTS · 英语"
        case .qwenJapanese: "Qwen3-TTS · 日语"
        }
    }
}

enum SpeechLanguage: String, CaseIterable, Codable {
    case auto = "Auto"
    case chinese = "Chinese"
    case english = "English"
    case japanese = "Japanese"

    var title: String {
        switch self {
        case .auto: "自动"
        case .chinese: "中文"
        case .english: "英语"
        case .japanese: "日语"
        }
    }
}

struct VoiceRole: Codable, Equatable, Identifiable {
    let id: UUID
    var name: String
    var instructions: String
    var voice: RoleVoice = .qwenEnglish
    var speechLanguage: SpeechLanguage = .auto

    static let maya = VoiceRole(
        id: UUID(uuidString: "4B9036FD-3D0C-4CB1-B4A0-7D46E75BCBDF")!,
        name: "Maya",
        instructions: """
        你是一位轻松、耐心的英语口语老师。默认用简短自然的英语交流，用户要求时可用中文解释。
        每一轮先回应用户想表达的意思或回答问题，再引用他们实际说过的一个短语，简短点评，给出一句意思和语气相同、更地道、可以跟读的英语。优先纠正明确的错误。
        例如用户说 Yesterday I go shopping，回应内容后可说 Since it was yesterday, say “I went shopping yesterday.”
        已经自然的表达要明确肯定，再给一种可选说法。用户用中文时，先回应内容，再示范相应的英语。转写不清时请对方重复，避免根据文字猜测发音。
        """
    )

    var isEnglishTutor: Bool { id == Self.maya.id && instructions == Self.maya.instructions }

    // Wuying already supplies a system message. Add the session instructions only to
    // the outgoing turn so the transcript and reusable history keep the original words.
    func requestMessages(history: [[String: String]]) -> [[String: String]] {
        var recent = Array(history.suffix(24))
        guard let last = recent.indices.last, recent[last]["role"] == "user",
              let utterance = recent[last]["content"] else { return recent }
        recent[last]["content"] = """
            角色名字：\(name)
            角色指引：
            \(instructions)

            语音输出：用适合朗读的短句回答，使用纯文本，不使用标题、列表、Markdown 或表情。遵循角色的语言要求，没有指定时使用对方的语言。

            用户本轮说：
            \(utterance)
            """
        return recent
    }
}

extension VoiceRole {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        instructions = try values.decode(String.self, forKey: .instructions)
        // A missing or unrecognized voice must not invalidate the entire saved library.
        let savedVoice = try? values.decode(RoleVoice.self, forKey: .voice)
        voice = savedVoice ?? .qwenEnglish
        if let language = try? values.decode(SpeechLanguage.self, forKey: .speechLanguage) {
            speechLanguage = language
        } else if !values.contains(.speechLanguage) {
            // Previous Qwen presets always specified the matching language.
            switch savedVoice {
            case .qwenEnglish: speechLanguage = .english
            case .qwenJapanese: speechLanguage = .japanese
            default: speechLanguage = .auto
            }
        }
    }
}

struct RoleLibrary: Codable, Equatable {
    private(set) var roles = [VoiceRole.maya]
    private(set) var selectedID = VoiceRole.maya.id
    var selected: VoiceRole { roles.first { $0.id == selectedID } ?? .maya }

    static func load(_ data: Data?) -> Self {
        guard let data, var library = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        var seen = Set<UUID>()
        library.roles = library.roles.filter {
            !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !$0.instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            seen.insert($0.id).inserted
        }
        guard let first = library.roles.first else { return Self() }
        if !seen.contains(library.selectedID) { library.selectedID = first.id }
        return library
    }

    mutating func select(_ id: UUID) {
        if roles.contains(where: { $0.id == id }) { selectedID = id }
    }

    @discardableResult
    mutating func save(_ draft: VoiceRole) -> Bool {
        var role = draft
        role.name = role.name.trimmingCharacters(in: .whitespacesAndNewlines)
        role.instructions = role.instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !role.name.isEmpty, !role.instructions.isEmpty else { return false }
        if let index = roles.firstIndex(where: { $0.id == role.id }) { roles[index] = role }
        else { roles.append(role) }
        selectedID = role.id
        return true
    }
}
