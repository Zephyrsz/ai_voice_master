import Foundation

@main
struct MuseChatChecks {
    static func main() throws {
        let messages = [["role": "user", "content": "Hello"]]
        let request = MuseChat.request(messages: messages)
        precondition(MuseChat.path == "/meta/ws/v1/chat/completions")
        precondition(request["model"] as? String == "meta-models/Muse-Glimmer-1.5-30B-NVFP4")
        precondition(request["messages"] as? [[String: String]] == messages)
        precondition(request["stream"] as? Bool == true && request["temperature"] as? Int == 0)
        precondition(request["max_tokens"] as? Int == 512 && request["reasoning_effort"] as? String == "none")
        precondition(request["chat_template_kwargs"] == nil && JSONSerialization.isValidJSONObject(request))

        func frame(_ delta: [String: Any], model: String? = MuseChat.model) -> [String: Any] {
            var event: [String: Any] = ["choices": [["delta": delta]]]
            event["model"] = model
            return event
        }

        var stream = MuseChat()
        var output = try stream.receive(frame(["role": "assistant", "content": NSNull()]))
        output += try stream.receive(frame(["reasoning": "private", "reasoning_content": "private"]))
        output += try stream.receive(frame(["content": "Good", "reasoning": "ignore"]))
        output += try stream.receive(frame(["content": " day!"], model: nil))
        output += try stream.receive(["choices": [["finish_reason": "stop"]]])
        output += try stream.receive(["choices": [], "usage": ["total_tokens": 100]])
        try stream.finish()
        precondition(output == "Good day!")

        var delayed = MuseChat()
        let held = try delayed.receive(frame(["content": "Hi"], model: nil))
        precondition(held.isEmpty)
        do { try delayed.finish(); preconditionFailure() } catch MuseChat.StreamError.missingModel {}
        let released = try delayed.receive(frame(["content": "!"]))
        precondition(released == "Hi!")
        try delayed.finish()
        do {
            _ = try delayed.receive(frame(["content": "invalid"], model: "other"))
            preconditionFailure()
        } catch MuseChat.StreamError.wrongModel {}
        do {
            _ = try stream.receive(frame(["content": 123]))
            preconditionFailure()
        } catch MuseChat.StreamError.invalidFrame {}
        var empty = MuseChat()
        _ = try empty.receive(frame(["content": "  ", "reasoning": "hidden"]))
        do { try empty.finish(); preconditionFailure() } catch MuseChat.StreamError.emptyReply {}
        print("Muse chat checks passed")
    }
}
