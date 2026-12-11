# Voice Master

打开 VoiceMaster.xcodeproj，选择 VoiceMaster scheme 和设备。真机运行需配置签名。在 App 设置中填写 Wuying Bearer 凭据。默认 Wuying 地址使用随 App 打包的证书作为该 IP 的信任锚。凭据写入 Keychain。

首页预置可编辑的英语老师 Maya。点麦克风开始对话，她会先回答，再点评一句英语并给出自然的替代表达。打开「转写」回顾最近一场对话。结束对话后，进入「角色」可切换、新建或编辑名字和提示词。角色和上次的选择保存在本机。

端上执行轮次检测、会话编排及播放。外部依赖为 Wuying 的 Qwen3-ASR、Qwen4-LLM 和 CosyVoice3 三路 WSS。迁移覆盖和待移植模块见 [ARCHITECTURE.md](ARCHITECTURE.md)。

```bash
swiftc VoiceMaster/LocalTurnDetector.swift Tests/LocalTurnDetectorChecks.swift -o /tmp/vm-vad && /tmp/vm-vad
swiftc VoiceMaster/SegmentSplitter.swift Tests/SegmentSplitterChecks.swift -o /tmp/vm-splitter && /tmp/vm-splitter
swiftc VoiceMaster/OrderedPCM.swift Tests/OrderedPCMChecks.swift -o /tmp/vm-ordered && /tmp/vm-ordered
xcodebuild -project VoiceMaster.xcodeproj -scheme VoiceMaster -sdk iphonesimulator \
  -derivedDataPath /tmp/voice-master-build CODE_SIGNING_ALLOWED=NO build
```
