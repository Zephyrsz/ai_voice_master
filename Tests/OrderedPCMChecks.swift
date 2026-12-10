import Foundation

@main
struct OrderedPCMChecks {
    static func main() {
        var pcm = OrderedPCM()
        // 队首立即交付
        precondition(pcm.append(Data([1, 2]), segment: 0) == [Data([1, 2])])
        // 后一段先到：缓存
        precondition(pcm.append(Data([9, 9]), segment: 1).isEmpty)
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
        retry.restart(segment: 1)
        _ = retry.append(Data([2, 2]), segment: 1)
        precondition(retry.finish(segment: 0) == [Data([2, 2])])

        // 片段末尾残留的单字节丢弃，不污染下一段
        var odd = OrderedPCM()
        precondition(odd.append(Data([1, 2, 3]), segment: 0) == [Data([1, 2])])
        precondition(odd.finish(segment: 0).isEmpty)
        precondition(odd.append(Data([4, 5]), segment: 1) == [Data([4, 5])])
        // 断线续传：已播出的字节在重新合成时跳过，不重复朗读
        var resume = OrderedPCM()
        precondition(resume.append(Data([1, 2, 3, 4, 5]), segment: 0) == [Data([1, 2, 3, 4])])
        resume.restart(segment: 0)
        precondition(resume.append(Data([9, 9, 9]), segment: 0).isEmpty)
        precondition(resume.append(Data([9, 6, 7, 8]), segment: 0) == [Data([6, 7])])
        precondition(resume.finish(segment: 0).isEmpty && resume.isComplete(count: 1))
        // 排队中的片段重来时，缓存作废且不跳过任何字节
        var queued = OrderedPCM()
        _ = queued.append(Data([1, 1, 1, 1]), segment: 1)
        queued.restart(segment: 1)
        _ = queued.append(Data([2, 2]), segment: 1)
        precondition(queued.finish(segment: 0) == [Data([2, 2])])
        // 缓存经 finish 提升为队首并播出后再断线：按已播出的字节数跳过
        var promoted = OrderedPCM()
        _ = promoted.append(Data([1, 1, 2, 2]), segment: 1)
        precondition(promoted.finish(segment: 0) == [Data([1, 1, 2, 2])])
        promoted.restart(segment: 1)
        precondition(promoted.append(Data([9, 9, 9, 9, 3, 3]), segment: 1) == [Data([3, 3])])
        // 重新合成的音频比已播出的还短：不再输出，片段正常结束
        var shorter = OrderedPCM()
        _ = shorter.append(Data([1, 1, 2, 2]), segment: 0)
        shorter.restart(segment: 0)
        precondition(shorter.append(Data([9, 9]), segment: 0).isEmpty)
        precondition(shorter.finish(segment: 0).isEmpty && shorter.isComplete(count: 1))
        precondition(shorter.append(Data([5, 5]), segment: 1) == [Data([5, 5])])
        print("Ordered PCM checks passed")
    }
}
