# Voice Master

打开 VoiceMaster.xcodeproj，选择 VoiceMaster scheme 和设备。真机运行需配置签名。在 App 设置中填写 Wuying Bearer 凭据。默认 Wuying 地址使用随 App 打包的证书作为该 IP 的信任锚。凭据写入 Keychain。

首页预置可编辑的英语老师 Maya。点麦克风开始对话，她会先回答，再点评一句英语并给出自然的替代表达。打开「转写」回顾最近一场对话。结束对话后，进入「角色」可切换、新建或编辑名字、音色和提示词。角色和上次的选择保存在本机。

在「角色」中点铅笔或「新建角色」，在「音色」中选择 Qwen3-TTS 英语（默认，`en-1`）、Qwen3-TTS 日语（`jp-1`）或 Kokoro 美式英语（`af_heartA`）。保存后，下次对话生效。选择 Qwen3-TTS 时，还可以独立设置朗读语言为自动、中文、英语或日语。Kokoro 始终用美式英语朗读。旧的 CosyVoice 设置和没有音色记录的旧角色会迁移到 Qwen3-TTS 英语和自动语言。音色只影响朗读，角色回复语言仍由角色提示词决定。

端上执行轮次检测、会话编排及播放。App 通过 Wuying WSS 调用 Qwen3-ASR、Muse-Glimmer LLM 和所选音色对应的语音合成服务。迁移覆盖和待移植模块见 [ARCHITECTURE.md](ARCHITECTURE.md)。

```bash
swiftc VoiceMaster/MuseChat.swift Tests/MuseChatChecks.swift -o /tmp/vm-muse && /tmp/vm-muse
swiftc VoiceMaster/VoiceRole.swift Tests/VoiceRoleChecks.swift -o /tmp/vm-roles && /tmp/vm-roles
swiftc VoiceMaster/VoiceRole.swift VoiceMaster/SpeechSynthesis.swift Tests/SpeechSynthesisChecks.swift -o /tmp/vm-speech && /tmp/vm-speech
swiftc VoiceMaster/LocalTurnDetector.swift Tests/LocalTurnDetectorChecks.swift -o /tmp/vm-vad && /tmp/vm-vad
swiftc VoiceMaster/SegmentSplitter.swift Tests/SegmentSplitterChecks.swift -o /tmp/vm-splitter && /tmp/vm-splitter
swiftc VoiceMaster/OrderedPCM.swift Tests/OrderedPCMChecks.swift -o /tmp/vm-ordered && /tmp/vm-ordered
xcodebuild -project VoiceMaster.xcodeproj -scheme VoiceMaster -sdk iphonesimulator \
  -derivedDataPath /tmp/voice-master-build CODE_SIGNING_ALLOWED=NO build
```
