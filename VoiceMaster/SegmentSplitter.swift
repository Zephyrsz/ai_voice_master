import Foundation

/// Cuts streamed LLM text into speakable segments for per-segment TTS requests.
struct SegmentSplitter {
    static let firstMinimum = 6
    static let minimum = 6
    static let maximum = 80

    private static let terminators: Set<Character> = ["。", "！", "？", "!", "?", "\n"]
    private static let commas: Set<Character> = ["，", "、", "；", ",", ";", "：", ":"]

    private var pending = ""
    private var emitted = false

    mutating func feed(_ text: String) -> [String] {
        pending += text
        return drain(final: false)
    }

    mutating func finish() -> [String] {
        drain(final: true)
    }

    private mutating func drain(final: Bool) -> [String] {
        var segments: [String] = []
        while let end = cut(Array(pending), final: final) {
            let text = pending.prefix(end).trimmingCharacters(in: .whitespacesAndNewlines)
            pending.removeFirst(end)
            // Punctuation or emoji alone gives the synthesizer nothing to say.
            guard text.contains(where: { $0.isLetter || $0.isNumber }) else { continue }
            emitted = true
            segments.append(text)
        }
        return segments
    }

    /// Number of leading characters forming the next segment, or nil to wait for more text.
    private func cut(_ chars: [Character], final: Bool) -> Int? {
        var index = 0
        while index < chars.count, index < Self.maximum {
            let character = chars[index]
            let sentenceEnd = Self.terminators.contains(character) || isEnglishPeriod(chars, at: index)
            guard sentenceEnd || (!emitted && Self.commas.contains(character)) else {
                index += 1
                continue
            }
            var last = index
            if sentenceEnd {
                while last + 1 < chars.count, Self.terminators.contains(chars[last + 1]) { last += 1 }
            }
            // A boundary at the very end may still grow ("！" then "！"), so wait for the next character.
            guard last + 1 < chars.count || final else { break }
            let length = String(chars[...last]).trimmingCharacters(in: .whitespacesAndNewlines).count
            if length >= (sentenceEnd ? Self.minimum : Self.firstMinimum) { return last + 1 }
            index = last + 1
        }
        if chars.count >= Self.maximum {
            let soft = chars[..<Self.maximum].lastIndex { Self.commas.contains($0) || $0.isWhitespace }
            if let soft, soft + 1 >= Self.minimum { return soft + 1 }
            return Self.maximum
        }
        return final && !chars.isEmpty ? chars.count : nil
    }

    /// A period ends a sentence when whitespace follows and the word before it is longer than an abbreviation.
    private func isEnglishPeriod(_ chars: [Character], at index: Int) -> Bool {
        guard chars[index] == ".", index + 1 < chars.count, chars[index + 1].isWhitespace else { return false }
        let word = chars[..<index].split(whereSeparator: { $0.isWhitespace }).last
        return (word?.count ?? 0) > 3
    }
}
