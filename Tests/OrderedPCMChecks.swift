import Foundation

@main
struct OrderedPCMChecks {
    static func main() {
        var pcm = OrderedPCM()
        // 队首立即交付
        precondition(pcm.append(Data([1, 2]), segment: 0) == [Data([1, 2])])
        precondition(pcm.hasDelivered(segment: 0))
        // 后一段先到：缓存
        precondition(pcm.append(Data([9, 9]), segment: 1).isEmpty)
        precondition(!pcm.hasDelivered(segment: 1))
        // 奇数字节跨帧拼接
        precondition(pcm.append(Data([3, 4, 5]), segment: 0) == [Data([3, 4])])
        precondition(pcm.append(Data([6]), segment: 0) == [Data([5, 6])])
        // 队首结束，解锁下一段缓存
        precondition(pcm.finish(segment: 0) == [Data([9, 9])])
        precondition(pcm.append(Data([8, 8]), segment: 1) == [Data([8, 8])])
        precondition(!pcm.isComplete(count: 2))
        precondition(pcm.finish(segment: 1).isEmpty)
        precondition(pcm.isComplete(count: 2) && !pcm.isComplete(count: 3))

        // emptySegment：零音频片段不阻塞后续
        var skip = OrderedPCM()
        precondition(skip.append(Data([7, 7]), segment: 2).isEmpty)
        precondition(skip.finish(segment: 1).isEmpty)
        precondition(skip.finish(segment: 2).isEmpty)
        precondition(skip.finish(segment: 0) == [Data([7, 7])])
        precondition(skip.isComplete(count: 3))

        // 重试：丢弃未交付缓存后重新接收
        var retry = OrderedPCM()
        _ = retry.append(Data([1, 1]), segment: 1)
        retry.discard(segment: 1)
        _ = retry.append(Data([2, 2]), segment: 1)
        precondition(retry.finish(segment: 0) == [Data([2, 2])])

        // 片段末尾残留的单字节丢弃，不污染下一段
        var odd = OrderedPCM()
        precondition(odd.append(Data([1, 2, 3]), segment: 0) == [Data([1, 2])])
        precondition(odd.finish(segment: 0).isEmpty)
        precondition(odd.append(Data([4, 5]), segment: 1) == [Data([4, 5])])
        print("Ordered PCM checks passed")
    }
}
