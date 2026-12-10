import Foundation

@main
struct OrderedPCMChecks {
    static func main() {
        var pcm = OrderedPCM()
        // 片段没合成完之前不交付任何音频
        pcm.append(Data([1, 2]), segment: 0)
        pcm.append(Data([3, 4]), segment: 0)
        // 后一段先合成完：等前一段
        pcm.append(Data([9, 9]), segment: 1)
        precondition(pcm.finish(segment: 1).isEmpty)
        // 队首完成：按顺序交付两段完整音频
        precondition(pcm.finish(segment: 0) == [Data([1, 2, 3, 4]), Data([9, 9])])
        // 之后的片段完成即交付
        pcm.append(Data([5, 6]), segment: 2)
        precondition(pcm.finish(segment: 2) == [Data([5, 6])])

        // 奇数字节帧跨帧拼接，片段末尾残留的单字节丢弃
        var odd = OrderedPCM()
        odd.append(Data([1, 2, 3]), segment: 0)
        odd.append(Data([4, 5]), segment: 0)
        precondition(odd.finish(segment: 0) == [Data([1, 2, 3, 4])])

        // emptySegment：零音频片段不阻塞后续，也不交付空数据
        var skip = OrderedPCM()
        skip.append(Data([7, 7]), segment: 2)
        precondition(skip.finish(segment: 2).isEmpty)
        precondition(skip.finish(segment: 1).isEmpty)
        precondition(skip.finish(segment: 0) == [Data([7, 7])])

        // 重试：断线前收到的不完整音频作废
        var retry = OrderedPCM()
        retry.append(Data([1, 1]), segment: 0)
        retry.restart(segment: 0)
        retry.append(Data([2, 2]), segment: 0)
        precondition(retry.finish(segment: 0) == [Data([2, 2])])
        print("Ordered PCM checks passed")
    }
}
