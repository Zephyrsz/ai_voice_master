import Foundation

@main
struct VoiceRoleChecks {
    static func main() throws {
        var library = RoleLibrary.load(nil)
        precondition(library.roles == [.maya] && library.selected.isEnglishTutor)
        precondition(library.selected.voice == .qwenEnglish && library.selected.speechLanguage == .auto)
        let session = library.selected
        var draft = session
        draft.voice = .kokoroEnglish
        precondition(draft.isEnglishTutor && session.voice == .qwenEnglish)
        draft.name = "  Maisie  "
        draft.instructions = "只讨论旅行。"
        precondition(library.save(draft))
        precondition(library.roles.count == 1 && library.selected.name == "Maisie")
        precondition(!library.selected.isEnglishTutor)

        let custom = VoiceRole(id: UUID(), name: "Sam", instructions: "Speak Japanese.", voice: .qwenJapanese,
                               speechLanguage: .chinese)
        precondition(library.save(custom))
        let data = try JSONEncoder().encode(library)
        precondition(RoleLibrary.load(data) == library && library.selected == custom)
        precondition(RoleLibrary.load(Data("invalid".utf8)).selected == .maya)
        var blank = custom
        blank.instructions = "  \n "
        precondition(!library.save(blank) && library.selected == custom)
        library.select(draft.id)
        precondition(library.selected.name == "Maisie" && library.selected.voice == .kokoroEnglish)

        // Pre-voice libraries and future voice IDs both keep the user's edits and selection.
        let legacy = """
        {"roles":[
            {"id":"\(draft.id)","name":"Maisie","instructions":"只讨论旅行。"},
            {"id":"\(custom.id)","name":"Sam","instructions":"Speak Japanese.","voice":"unknown"}
        ],"selectedID":"\(custom.id)"}
        """
        let migrated = RoleLibrary.load(Data(legacy.utf8))
        precondition(migrated.roles.count == 2 && migrated.roles[0].name == "Maisie")
        precondition(migrated.selected.id == custom.id && migrated.selected.instructions == custom.instructions)
        precondition(migrated.roles.allSatisfy { $0.voice == .qwenEnglish && $0.speechLanguage == .auto })

        let previous: [(String, RoleVoice, SpeechLanguage)] = [
            ("cosyvoice", .qwenEnglish, .auto), ("af_heartA", .kokoroEnglish, .auto),
            ("en-1", .qwenEnglish, .english), ("jp-1", .qwenJapanese, .japanese)
        ]
        for (id, voice, language) in previous {
            let json = legacy.replacingOccurrences(of: "unknown", with: id)
            let role = RoleLibrary.load(Data(json.utf8)).selected
            precondition(role.id == custom.id && role.voice == voice && role.speechLanguage == language)
        }
        let invalid = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "Chinese", with: "unknown")
        let recovered = RoleLibrary.load(Data(invalid.utf8)).selected
        precondition(recovered.voice == .qwenJapanese && recovered.speechLanguage == .auto)

        var history = Array(repeating: ["role": "assistant", "content": "Previous answer."], count: 24)
        let turn = ["role": "user", "content": "Yesterday I go shopping."]
        history.append(turn)
        let request = custom.requestMessages(history: history)
        precondition(migrated.selected.requestMessages(history: history) == request)
        precondition(request.count == 24 && request.dropLast() == history.dropFirst().dropLast())
        let outgoing = request.last!["content"]!
        precondition(outgoing.contains(custom.name) && outgoing.contains(custom.instructions))
        precondition(outgoing.hasSuffix(turn["content"]!) && !outgoing.contains(session.instructions))
        precondition(history.last == turn && request == custom.requestMessages(history: history))
        precondition(session.requestMessages(history: history).last!["content"]!.contains(VoiceRole.maya.instructions))
        print("Voice role checks passed")
    }
}
