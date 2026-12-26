# Voice Master

打开 VoiceMaster.xcodeproj，选择 VoiceMaster scheme 和设备。真机运行需配置签名。在 App 设置中填写 Wuying Bearer 凭据。默认 Wuying 地址使用随 App 打包的证书作为该 IP 的信任锚。凭据写入 Keychain。

首页预置可编辑的英语老师 Maya。点麦克风开始对话，她会先回答，再点评一句英语并给出自然的替代表达。打开「转写」回顾最近一场对话。结束对话后，进入「角色」可切换、新建或编辑名字和提示词。角色和上次的选择保存在本机。

端上执行轮次检测、会话编排及播放。外部依赖为 Wuying 的 Qwen3-ASR、Muse-Glimmer LLM 和 Qwen3-TTS Base 三路 WSS。迁移覆盖和待移植模块见 [ARCHITECTURE.md](ARCHITECTURE.md)。

```bash
swiftc VoiceMaster/LocalTurnDetector.swift Tests/LocalTurnDetectorChecks.swift -o /tmp/vm-vad && /tmp/vm-vad
swiftc VoiceMaster/SegmentSplitter.swift Tests/SegmentSplitterChecks.swift -o /tmp/vm-splitter && /tmp/vm-splitter
swiftc VoiceMaster/OrderedPCM.swift Tests/OrderedPCMChecks.swift -o /tmp/vm-ordered && /tmp/vm-ordered
xcodebuild -project VoiceMaster.xcodeproj -scheme VoiceMaster -sdk iphonesimulator \
  -derivedDataPath /tmp/voice-master-build CODE_SIGNING_ALLOWED=NO build
```

## Muse 与 Qwen3-TTS

模型配置集中在 `VoiceMaster/WuyingModels.swift`，参考本机 `demo_wuying_1` 的接口约定。

- Muse 模型为 `meta-models/Muse-Glimmer-1.5-30B-NVFP4`，路径为 `/meta/ws/v1/chat/completions`。使用 `reasoning_effort=none`，转写和朗读只消费 `delta.content`。参考部署的 `none` 隐藏推理字段，服务端内部仍使用最低推理强度。
- Qwen3-TTS 使用 `/tts/qwen3`，每段发送一个 `response.create`。默认 `voice=en-1`、`language=Auto`，返回 24 kHz 单声道 PCM16LE。ASR 的语言选择只控制识别。
- 角色仍在每轮请求中传入。服务地址、证书信任和 Keychain Bearer 认证沿用现有配置。

离线协议检查，以及可选的真实接口检查使用 App 本身的传输、请求和事件解析代码。真实检查会发送测试文本并调用远端模型。

```bash
mkdir -p /tmp/voice-master-model-check
cp VoiceMaster/wuying.der /tmp/voice-master-model-check/
swiftc VoiceMaster/WuyingSocket.swift VoiceMaster/WuyingModels.swift \
  VoiceMaster/VoiceRole.swift VoiceMaster/SegmentSplitter.swift \
  VoiceMaster/OrderedPCM.swift Tests/WuyingModelChecks.swift \
  -o /tmp/voice-master-model-check/check
/tmp/voice-master-model-check/check
WUYING_TOKEN_FILE=/path/to/local/bearer.token /tmp/voice-master-model-check/check --live
```
