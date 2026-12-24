# Voice Master iOS 语音对话架构

## 1. 产品需求

Voice Master 是原生 iOS 语音对话 App。会话开始后，用户自然开口，系统判断何时说完，显示最终转写并以语音朗读回复。对话页参考 ai_chatbot 的录音反馈、滚动记录与会话控制。首版采用 SwiftUI，最低 iOS 17。

| 用户操作 | 预期体验 |
|---|---|
| 开始会话 | 首次请求麦克风权限，准备完毕后显示「正在听」，麦克风录制状态始终可见 |
| 自然说话 | 显示语音活动，允许句中停顿。轮次定稿后显示最终转写，回复文字随生成更新 |
| 停止回复 | 停止播放，标记中断，并恢复监听 |
| 手动提交 | 提供一次性录音并提交入口，供网络降级或端点判定不稳定时使用 |
| 结束会话 | 释放麦克风和播放器，关闭全部连接。当前记录留在页面内，开始新会话时清空 |
| 调整设置 | 查看网关状态、输入调试凭据、选择 ASR 语言。设置在下一次会话生效 |

首版包含会话内多轮上下文、空转写处理、错误提示与阶段重试。历史默认只保存在当前 App 进程中。自动打断、跨启动历史、后台通话和公开发布安排在基础流程验收之后。

## 2. 组件与数据流

```mermaid
flowchart LR
    Mic[麦克风] --> Capture[AudioCapture]
    Capture --> VAD[Swift 本地轮次检测]
    VAD --> Coordinator
    Capture --> ASR[Qwen3 ASR]
    ASR --> Coordinator[ConversationCoordinator]
    Coordinator --> LLM[Muse-Glimmer]
    LLM --> Coordinator
    Coordinator --> TTS[角色音色对应的 TTS]
    TTS --> Player[AudioPlayback]
    Player -->|播放进度| Coordinator
    Coordinator --> UI[SwiftUI 对话页面]
```

| 目录 | 职责 |
|---|---|
| App/ | 组装依赖、管理场景生命周期 |
| Features/Conversation/ | 对话页、会话和手动录音按钮、流式文字、错误与重试、VoiceOver 和 Dynamic Type |
| Features/Settings/ | 网关配置、凭据录入、语言设置 |
| Conversation/ | actor 隔离的 ConversationCoordinator、轮次状态、上下文和文本分句 |
| Audio/ | AVAudioSession、AVAudioEngine、录音重采样、播放队列及清空 |
| Wuying/ | 共用 URLSessionWebSocketTask 传输和独立的 ASR、LLM、TTS 适配器 |
| Tests/ | 假传输、协议帧样例、状态转换与音频边界测试 |

SwiftUI 的 MainActor ViewModel 发送用户操作、展示协调器快照。协调器拥有会话与轮次生命周期。音频回调只交接音频帧和电平，发送队列负责保持顺序和处理积压。借鉴 speech-to-speech 的阶段边界、轮次标识与临时历史提交策略。

## 3. iPhone 本地迁移

麦克风采集、16 kHz 转换、轮次检测、前置缓冲、ASR 提交、对话历史、LLM 流处理、文本分句、TTS 播放及取消均在 Swift App 内执行。App 只连接 Wuying 的三路模型 WSS。

| 原项目模块 | 端上落地 |
|---|---|
| VADHandler / VADIterator | Swift 帧驱动状态机。本版通过自适应音量检测开口，保留 240 ms 前置音频，640 ms 静音收尾，30 秒封顶 |
| Pipeline / Realtime 会话 | Swift 会话协调器、轮次取消令牌及字幕快照 |
| STT / LLM / TTS | 三路 Wuying 客户端及端上顺序编排 |
| Smart Turn / Silero / FireRed | 尚未移植模型推理，需单独验证 iOS 模型运行时和对齐输出 |
| STV / diarization / 工具调用 / Realtime API 服务端 / CLI / evals / 可插拔提供商 | 尚未移植。完整仓库功能对齐需要单独迁移并验收这些模块 |

## 4. Wuying 协议

三个阶段共用 Wuying WSS 网关和 Bearer 鉴权。Muse 请求遵循 demo_wuying/muse_reasoning_effort.py，语音合成遵循 client.py 和 qwen3_tts_multivoice.py。文本帧为 UTF-8 JSON，音频为裸二进制。每轮独立建立 ASR 和 LLM 连接。回答切成片段，每个片段一次独立的 TTS 请求，最多 3 个并发。每个片段的音频完整合成后才进入播放队列，按片段顺序首尾相接播放。

| 服务 | 客户端流程 | 完成依据 |
|---|---|---|
| Qwen3-ASR /asr/v1/realtime | 等 session.created，发送 session.update，再发送 16 kHz 单声道 PCM s16le，20 ms / 640 字节一帧。VAD 定稿后发送所选音频，手动模式则在松手后结束录音。排空发送队列，再发 input_audio.commit | transcription.completed。仅非空最终转写驱动 LLM。语言首选 auto，情绪标签默认关闭 |
| Muse-Glimmer /meta/ws/v1/chat/completions | 使用 `meta-models/Muse-Glimmer-1.5-30B-NVFP4`，发送 messages、stream=true、temperature=0、max_tokens=512、reasoning_effort=none。校验模型标识，只朗读 `choices[0].delta.content` | 独立 [DONE]，模型已确认且正文非空。提前断开按失败处理 |
| Kokoro /tts/kokoro | 发 `response.create`，带 text、voice=`af_heartA` 和 language=`en-us`。收到 `response.audio.started` 后接收 PCM | `response.completed` |
| Qwen3-TTS /tts/qwen3 | 同 Kokoro 协议，voice 为 `en-1` 或 `jp-1`，language 可独立选择 `Auto`、`Chinese`、`English` 或 `Japanese` | `response.completed` |

角色库保存在 `voice.roles.v1`。新角色默认使用 `en-1` 和 `Auto`。CosyVoice 已停用，旧版使用该服务、缺少音色或音色未知的角色会采用新默认值。已选 Kokoro 或 Qwen3-TTS 的角色保留原音色。旧版明确选择 Qwen3-TTS 音色但没有独立语言设置时，沿用该音色原先的朗读语言。

开始对话时固定角色的名字、指引、音色和朗读语言。朗读语言与 ASR 识别语言、LLM 提示词相互独立。每轮及重试都在最近 24 条历史的副本上，把角色和纯文本朗读要求附到本轮用户发言之前。网关已有系统提示。Muse 的 `none` 选项使用最低推理强度并由网关隐藏推理字段。客户端也只提取正文，转写与原始历史只保留真实发言。

LLM 请求发出后预建第一条 TTS 连接。SegmentSplitter 按中英文句末标点增量切句，处理常见缩写和小数。首段可在逗号处提前切出，单段上限 80 个字符，过短的片段并入下一段，收到 [DONE] 时处理尾段。

每段都校验 24 kHz 单声道 PCM s16le 格式，完成时检查非空且具有完整的 16 位采样。每段连接中断最多重试 2 次，丢弃未完成的音频并沿用同一音色和朗读语言。OrderedPCM 按片段顺序整段交付播放。

## 5. 状态和取消

会话状态为未开始、连接中、进行中、结束中。每轮依次经历监听、检测到开口、轮次定稿、等待最终转写、生成与朗读、恢复监听。生成、TTS 接收与播放使用独立的完成信号，能同时进行。失败、用户取消和空转写各有显式收尾。

- 每轮分配 turnID，每次生成分配 responseID。停止回复、挂断或开始下一轮时先作废旧标识，再取消关联任务、关闭连接、清空播放器。协调器与播放器均校验当前标识，阻止迟到的文字、音频或播放完成回调影响下一轮。
- UI 历史与 LLM 上下文各有提交时点。最终用户转写进入会话历史，同一轮重试复用该条消息。助手文本在 [DONE] 后完整生成。用户主动打断时，模型历史仅保留已确认播完的内容。若原始 PCM 流无法可靠对应句子，首版省略该条被打断的助手消息，界面保留文字并标记“已停止”。TTS 故障时可保留已完整生成并呈现在界面上的文本。
- ASR 空白时回到可录音状态。ASR 断线提示重说，避免静默丢帧；LLM 失败后允许用同一转写重试；TTS 失败保留已到达的字幕，完整文本可单独重播。整轮使用无进展超时：ASR、LLM、TTS 与播放 30 秒内均无进展才判定超时。并发满时暂停读取 LLM 形成背压。
- 首版播放期间使用手动停止或手动录音来打断，先清空播放再采集。电话中断、切到后台或音频路由变化时停止受影响的录放音，恢复后允许用户重新开始。

## 6. 凭据与真机联调

开发版从 Keychain 读取调试时录入的 Bearer 凭据。使用针对网关的证书信任配置，检查服务身份；公开发布前移到公开受信的域名证书和可撤销的会话凭据。诊断日志记录阶段、错误码与耗时，默认省略凭据、对话文本和原始音频。当前网关配置了美式英语系统提示，中文识别、同语言回复与朗读分别做真机验证，并据此确认是否要调整网关提示。

## 7. 验收

先验证 Swift 轮次检测的句首、短噪声、句中停顿、最长轮次和重置，再用真机验证中英文多轮、断网、手动打断和蓝牙切换。记录末字到首段可听回复的 P50 和 P95。旧 Python 网关代码保留供比较，iOS 工程及运行流程无需启动它。
