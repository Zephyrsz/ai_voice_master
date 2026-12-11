import Foundation

@main
struct VoiceRoleChecks {
    static func main() throws {
        var library = RoleLibrary.load(nil)
        precondition(library.roles == [.maya] && library.selected.isEnglishTutor)
        let session = library.selected
        var draft = session
        draft.name = "  Maisie  "
        draft.instructions = "只讨论旅行。"
        precondition(library.save(draft))
        precondition(library.roles.count == 1 && library.selected.name == "Maisie")
        precondition(!library.selected.isEnglishTutor)

        let custom = VoiceRole(id: UUID(), name: "Sam", instructions: "Speak Italian.")
        precondition(library.save(custom))
        let data = try JSONEncoder().encode(library)
        precondition(RoleLibrary.load(data) == library && library.selected == custom)
        precondition(RoleLibrary.load(Data("invalid".utf8)).selected == .maya)
        var blank = custom
        blank.instructions = "  \n "
        precondition(!library.save(blank) && library.selected == custom)
        library.select(draft.id)
        precondition(library.selected.name == "Maisie")

        var history = Array(repeating: ["role": "assistant", "content": "Previous answer."], count: 24)
        let turn = ["role": "user", "content": "Yesterday I go shopping."]
        history.append(turn)
        let request = custom.requestMessages(history: history)
        precondition(request.count == 24 && request.dropLast() == history.dropFirst().dropLast())
        let outgoing = request.last!["content"]!
        precondition(outgoing.contains(custom.name) && outgoing.contains(custom.instructions))
        precondition(outgoing.hasSuffix(turn["content"]!) && !outgoing.contains(session.instructions))
        precondition(history.last == turn && request == custom.requestMessages(history: history))
        precondition(session.requestMessages(history: history).last!["content"]!.contains(VoiceRole.maya.instructions))
        print("Voice role checks passed")
    }
}
