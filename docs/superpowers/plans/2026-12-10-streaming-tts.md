# 流式分段 TTS 与边收边播 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 回答边生成边出声：LLM 文本切成片段，逐段独立合成，音频帧到达即按序播放。

**Architecture:** 两个纯逻辑结构体（`SegmentSplitter` 切分、`OrderedPCM` 有序拼接）可用 `swiftc` 单独检查。`Conversation.answer()` 改为：LLM 帧 → 切分 → 每段一次独立 TTS 请求（最多 2 段并发）→ `OrderedPCM` → `VoiceAudio.play()` 逐帧排入同一个 `AVAudioPlayerNode`。

**Tech Stack:** Swift 5.9+，SwiftUI，AVFoundation，URLSessionWebSocketTask，iOS 17。无第三方依赖。

**Spec:** `docs/superpowers/specs/2026-12-10-streaming-tts-design.md`

## Global Constraints

- 最低 iOS 17，不新增依赖。
- TTS 协议：`{"type":"start"}` → `audio_format`（24000 Hz、1 声道、`pcm_s16le`）→ `{"type":"text","text":…}` → `{"type":"end"}` → 二进制帧 → `{"type":"done"}`。
- 停止、打断、历史记录、重试按钮的现有行为不变；所有异步回调继续用 `generation` 校验。
- `Conversation` 保持 `@MainActor`；纯逻辑文件只 `import Foundation`。
- 检查程序沿用现有方式：`Tests/*Checks.swift` 带 `@main`，用 `swiftc` 编译运行，`precondition` 断言。
- `VoiceMaster.xcodeproj/project.pbxproj` 有用户未提交的改动（`DEVELOPMENT_TEAM` 等）：只手工增删文件条目，不运行 `xcodegen`，不动其他行。
- 在分支 `streaming-tts` 上工作，不直接提交到 `main`。

## Review Focus

1. LLM 回复完全没有标点（长串文字）：应在长度上限处切出，不能攒到 `[DONE]`。→ Task 1 测试 `unpunctuated`。
2. 片段只有标点、空白或表情（如 `"……"`、`"😀"`）：不应发给 TTS。→ Task 1 测试 `unspeakable`。
3. 某段 TTS 返回零音频就 `done`：应跳过该段继续，不能卡住后续片段。→ Task 2 测试 `emptySegment`。
4. 播放中点“停止回复”：迟到的音频帧不得再出声。→ Task 3 步骤 3 的 generation 校验，Task 5 真机检查。
5. 某段已播出部分音频后断线：重新合成并跳过已播出的音频，最多重试 2 次（执行中调整，见设计文档）。→ `OrderedPCM.restart` 的检查，Task 5 真机检查。

---

### Task 1: SegmentSplitter

**Files:**
- Create: `VoiceMaster/SegmentSplitter.swift`
- Test: `Tests/SegmentSplitterChecks.swift`
- Modify: `VoiceMaster.xcodeproj/project.pbxproj`（仿照 `LocalTurnDetector.swift` 的四处条目加入新文件）

**Interfaces:**
- Produces:
  ```swift
  struct SegmentSplitter {
      static let firstMinimum = 6    // 首段可在逗号处切出的最小字符数
      static let minimum = 6         // 短于此的片段并入下一段
      static let maximum = 80        // 单段字符上限
      mutating func feed(_ text: String) -> [String]   // 追加增量，返回已完成片段
      mutating func finish() -> [String]               // 冲刷尾段
  }
  ```

规则（按优先级）：
1. 句末边界：`。！？!?` 和 `\n`；英文 `.` 仅当后跟空白且前一个词长于 3 个字符（沿用现有 `takeSegment` 逻辑）。
2. 首段（尚未输出过任何片段时）：逗号类 `，、；,;：:` 也算边界，前提是切出的片段去空白后 ≥ `firstMinimum` 个字符。
3. 候选片段去首尾空白后短于 `minimum`：不输出，留在缓冲里并入后文（`finish()` 时照常输出）。
4. 无边界且缓冲 ≥ `maximum`：在前 `maximum` 个字符内最后一个逗号类或空白之后切；没有则在 `maximum` 处硬切。
5. 不含任何字母或数字（`Character.isLetter` / `isNumber`）的片段丢弃。
6. 连续的句末标点归属前一片段（`"好！！"` 不拆开）。因此边界只有在其后已出现一个非边界字符时才确认（`finish()` 时不需要），保证逐字输入与整段输入结果一致。

- [ ] **Step 1: 写检查程序 `Tests/SegmentSplitterChecks.swift`**

```swift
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
```

- [ ] **Step 2: 确认失败**

Run: `swiftc VoiceMaster/SegmentSplitter.swift Tests/SegmentSplitterChecks.swift -o /tmp/vm-splitter && /tmp/vm-splitter`
Expected: 编译失败（文件不存在）。

- [ ] **Step 3: 实现 `SegmentSplitter`**，满足上面的接口与规则。内部状态：`pending: String`、`emitted: Bool`。

- [ ] **Step 4: 确认通过**

Run: 同 Step 2。Expected: `Segment splitter checks passed`

- [ ] **Step 5: 加入 pbxproj 并提交**

```bash
git add VoiceMaster/SegmentSplitter.swift Tests/SegmentSplitterChecks.swift
git add -p VoiceMaster.xcodeproj/project.pbxproj   # 只暂存新增文件条目
git commit -m "feat: add streaming segment splitter"
```

---

### Task 2: OrderedPCM

**Files:**
- Create: `VoiceMaster/OrderedPCM.swift`
- Delete: `VoiceMaster/ReplyPCM.swift`, `Tests/ReplyPCMChecks.swift`（Task 4 完成前 `VoiceMaster.swift` 仍引用 `ReplyPCM`，删除放到 Task 4）
- Test: `Tests/OrderedPCMChecks.swift`
- Modify: `VoiceMaster.xcodeproj/project.pbxproj`

**Interfaces:**
- Produces:
  ```swift
  /// 把多个片段乱序到达的 PCM 重新排成按片段序号连续的可播放数据。
  struct OrderedPCM {
      /// 片段 segment 收到一帧。返回现在可以按序播放的数据块（每块字节数为偶数）。
      mutating func append(_ data: Data, segment: Int) -> [Data]
      /// 片段 segment 合成结束。返回因此解锁的后续数据块。
      mutating func finish(segment: Int) -> [Data]
      /// 片段 segment 是否已有数据交付播放（用于决定能否重试）。
      func hasDelivered(segment: Int) -> Bool
      /// 丢弃片段 segment 尚未交付的缓存（重试前调用）。
      mutating func discard(segment: Int)
      /// 序号小于 count 的片段是否都已结束并交付。
      func isComplete(count: Int) -> Bool
  }
  ```

行为：队首片段（从 0 起）的数据立即返回；其余片段缓存。队首 `finish` 后推进到下一片段，把它已缓存的数据一并返回，若它也已结束则继续推进。每个片段单独处理奇数字节：余下 1 字节留到该片段下一帧；片段结束时残留的 1 字节丢弃。

- [ ] **Step 1: 写检查程序 `Tests/OrderedPCMChecks.swift`**

```swift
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
```

- [ ] **Step 2: 确认失败**

Run: `swiftc VoiceMaster/OrderedPCM.swift Tests/OrderedPCMChecks.swift -o /tmp/vm-ordered && /tmp/vm-ordered`
Expected: 编译失败。

- [ ] **Step 3: 实现 `OrderedPCM`**。状态：`head: Int`、`buffers: [Int: Data]`（未交付缓存）、`carry: [Int: UInt8]`、`finished: Set<Int>`、`delivered: Set<Int>`。

- [ ] **Step 4: 确认通过**。Expected: `Ordered PCM checks passed`

- [ ] **Step 5: 加入 pbxproj 并提交**

```bash
git add VoiceMaster/OrderedPCM.swift Tests/OrderedPCMChecks.swift
git add -p VoiceMaster.xcodeproj/project.pbxproj
git commit -m "feat: add ordered PCM stitching"
```

---

### Task 3: VoiceAudio 流式播放

**Files:**
- Modify: `VoiceMaster/VoiceAudio.swift`（`playReply`、`hasPendingPlayback`、`flush`）

**Interfaces:**
- Produces:
  ```swift
  func play(_ data: Data) throws          // 取代 playReply；可连续多次调用，缓冲首尾相接
  var hasPendingPlayback: Bool { get }    // 仍有已排入但未播完的缓冲
  ```

- [ ] **Step 1:** 把 `playReply(_:)` 改名为 `play(_:)`。`hasPendingPlayback` 改为由 `private var pendingBuffers = 0` 计算（`pendingBuffers > 0`）：排入时加 1，`.dataPlayedBack` 回调里在 generation 匹配时减 1。
- [ ] **Step 2:** `flush()` 把 `pendingBuffers` 清零（generation 自增与 `player.stop()` 保留）。
- [ ] **Step 3:** 在 `play` 开头记录 `let current = generation`，回调沿用现有的 `self.generation == current` 校验，保证 `flush()` 之后旧缓冲的回调不改计数。`player.play()` 仅在 `!player.isPlaying` 时调用。
- [ ] **Step 4:** 暂时把 `VoiceMaster.swift` 里的 `audio.playReply(pcm)` 改为 `audio.play(pcm)`，确认能编译。

Run: `xcodebuild -project VoiceMaster.xcodeproj -scheme VoiceMaster -sdk iphonesimulator -derivedDataPath /tmp/voice-master-build CODE_SIGNING_ALLOWED=NO build`
Expected: `BUILD SUCCEEDED`

- [ ] **Step 5: 提交**

```bash
git add VoiceMaster/VoiceAudio.swift VoiceMaster/VoiceMaster.swift
git commit -m "feat: allow incremental playback scheduling"
```

---

### Task 4: Conversation 流式编排

**Files:**
- Modify: `VoiceMaster/VoiceMaster.swift`（`launchReply`、`timeout`、`beginSpeech`、`receiveSpeech`、`answer`、`takeSegment`、`resetWork`）
- Delete: `VoiceMaster/ReplyPCM.swift`, `Tests/ReplyPCMChecks.swift`
- Modify: `VoiceMaster.xcodeproj/project.pbxproj`（移除 `ReplyPCM.swift` 条目）

**Interfaces:**
- Consumes: `SegmentSplitter.feed/finish`（Task 1）；`OrderedPCM.append/finish/hasDelivered/discard/isComplete`（Task 2）；`VoiceAudio.play/hasPendingPlayback`（Task 3）。

- [ ] **Step 1: 无进展超时。** 新增 `private var lastProgress = Date()` 和 `private func progress() { lastProgress = Date() }`。把 `timeout(_:seconds:message:)` 换成 `watchdog(_ id: UUID)`：每秒检查一次，`Date().timeIntervalSince(lastProgress) > 30` 且 `id == generation` 时执行 `stopReply()` 并把状态设为 `"回复超时"`。`launchReply` 开头调用 `progress()` 与 `watchdog(id)`。ASR 每收到一个事件、LLM 每收到一帧、TTS 每收到一帧、播放等待循环每一轮都调用 `progress()`。

- [ ] **Step 2: 单段合成。** 删除 `receiveSpeech`，新增：

  ```swift
  /// 合成一个片段，音频帧到达即交给 deliver。socket 为 nil 时自行建连。
  private func synthesize(_ text: String, segment: Int, socket: Socket?, id: UUID) async throws
  ```

  流程：`socket ?? beginSpeech()` → 发 `text` → 发 `end` → 循环收帧：二进制帧调用 `deliver(stitcher.append(pcm, segment:))`；`done` 时调用 `deliver(stitcher.finish(segment:))` 并关闭该连接后返回。每帧之后 `check(id)`、`progress()`。
  重试规则：抛出非 `CancellationError` 的错误时，若 `!stitcher.hasDelivered(segment:)` 且是第一次尝试，则 `stitcher.discard(segment:)` 后用新连接重试一次；否则向上抛出。
  `stitcher` 是 `Conversation` 的 `private var stitcher = OrderedPCM()`，`resetWork()` 里重置。
  `private func deliver(_ chunks: [Data]) throws`：对每块调用 `audio.play`；首次有数据时把状态设为 `"正在朗读"`。

- [ ] **Step 3: 重写 `answer(_:)`。**
  - 发出 LLM 请求后立即 `let warm = Task { try await beginSpeech() }`（预建首条 TTS 连接）。
  - 用 `var splitter = SegmentSplitter()` 取代 `pending` 与 `takeSegment`（删除 `takeSegment`）。
  - 每个片段按序号 `n` 启动 `Task { try await synthesize(text, segment: n, socket: n == 0 ? try await warm.value : nil, id: id) }`，存入 `var jobs: [Task<Void, Error>]`。
  - 并发上限 2：启动第 `n` 个任务前，若 `n >= 2`，先 `try await jobs[n - 2].value`。这同时对 LLM 读取形成背压；片段总量另由 `max_tokens: 512` 封顶。
  - LLM `[DONE]` 后取 `splitter.finish()` 的片段同样入队；若一个片段都没有，`warm.cancel()` 并关闭其连接。
  - 文本为空时沿用现有 `"模型返回空回复。"` 错误。
  - 依次 `try await` 所有 `jobs`，再循环等待 `audio.hasPendingPlayback == false`（每 25 ms 一轮，`check(id)`、`progress()`）。
  - `defer` 中取消 `warm` 与所有 `jobs`（连接由 `resetWork()` 的 `sockets` 清理兜底）。
  - 历史记录写入位置与条件不变。
  - 不再设置 `"正在合成语音…"` 状态。

- [ ] **Step 4: 删除 `ReplyPCM`** 及其检查与 pbxproj 条目。

- [ ] **Step 5: 构建并跑全部检查**

```bash
swiftc VoiceMaster/SegmentSplitter.swift Tests/SegmentSplitterChecks.swift -o /tmp/vm-splitter && /tmp/vm-splitter
swiftc VoiceMaster/OrderedPCM.swift Tests/OrderedPCMChecks.swift -o /tmp/vm-ordered && /tmp/vm-ordered
swiftc VoiceMaster/LocalTurnDetector.swift Tests/LocalTurnDetectorChecks.swift -o /tmp/vm-vad && /tmp/vm-vad
xcodebuild -project VoiceMaster.xcodeproj -scheme VoiceMaster -sdk iphonesimulator \
  -derivedDataPath /tmp/voice-master-build CODE_SIGNING_ALLOWED=NO build
```
Expected: 三个检查各自打印 passed，`BUILD SUCCEEDED`。

- [ ] **Step 6: 提交**

```bash
git add -A VoiceMaster Tests
git add -p VoiceMaster.xcodeproj/project.pbxproj
git commit -m "feat: stream segmented TTS with incremental playback"
```

---

### Task 5: 文档与真机验收

**Files:**
- Modify: `README.md`（检查命令换成 Task 4 Step 5 的三条）
- Modify: `ARCHITECTURE.md` 第 4 节（“每次回答一个 TTS 连接”改为“每个片段一个 TTS 请求，最多 2 个并发，按序边收边播”；删去“真机联调验证 TTS 在 end 之前是否持续发回音频”的待办表述，改为记录实测结果）与第 5 节超时描述

- [ ] **Step 1:** 更新两份文档。
- [ ] **Step 2: 真机或模拟器检查**（需要用户设备与凭据，逐项记录结果）：
  - 短问题：末字到首声的延迟，对比改动前。
  - 要求“讲一个三百字的故事”：全程连贯，无间隙、无重复、无乱序。
  - 播放中点“停止回复”：立即静音，之后无迟到音频。
  - 播放中断网：本轮失败，文字保留，“重试回复”可用。
- [ ] **Step 3: 提交**

```bash
git add README.md ARCHITECTURE.md
git commit -m "docs: describe segmented streaming TTS"
```
