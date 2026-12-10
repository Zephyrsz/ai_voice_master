import Foundation

@main
struct SegmentSplitterChecks {
    static func run(_ deltas: [String]) -> [String] {
        var splitter = SegmentSplitter()
        return deltas.flatMap { splitter.feed($0) } + splitter.finish()
    }

    static func main() {
        // 首段在逗号处提前切出
        var early = SegmentSplitter()
        precondition(early.feed("今天天气很好，我们") == ["今天天气很好，"])
        // 之后只在句末切
        precondition(early.feed("去公园，散步吧。然后") == ["我们去公园，散步吧。"])
        precondition(early.finish() == ["然后"])

        // 首段太短不切
        precondition(run(["你好，", "很高兴见到你。"]) == ["你好，很高兴见到你。"])
        // 短句并入下一句
        precondition(run(["今天天气真的很好。好的。我们出发吧。"]) == ["今天天气真的很好。", "好的。我们出发吧。"])
        // 英文缩写与小数
        precondition(run(["Dr. Smith paid 3.5 dollars today. Thanks a lot."])
            == ["Dr. Smith paid 3.5 dollars today.", "Thanks a lot."])
        // 连续句末标点不拆
        precondition(run(["真的太好了！！下次再来玩吧。"]) == ["真的太好了！！", "下次再来玩吧。"])
        // unpunctuated：无标点长文本按上限切
        let long = String(repeating: "字", count: 200)
        let parts = run([long])
        precondition(parts.map(\.count) == [80, 80, 40] && parts.joined() == long)
        // 英文长文本在空白处切，不切断单词
        let words = run([String(repeating: "word ", count: 40)])
        precondition(words.allSatisfy { $0.count <= 80 && !$0.hasPrefix("ord") && $0.hasSuffix("word") })
        // unspeakable：纯标点或表情不输出
        precondition(run(["……"]).isEmpty && run(["😀"]).isEmpty)
        precondition(run(["今天天气真的很好。……"]) == ["今天天气真的很好。"])
        // 逐字符输入与整段输入结果一致
        let text = "你好，很高兴见到你。今天想聊点什么？I can help. Just ask me anything!"
        precondition(run(text.map(String.init)) == run([text]))
        print("Segment splitter checks passed")
    }
}
