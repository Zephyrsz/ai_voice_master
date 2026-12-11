import SwiftUI

private enum RoomColor {
    static let stage = Color(red: 0.095, green: 0.09, blue: 0.14)
    static let lilac = Color(red: 0.77, green: 0.72, blue: 1)
    static let mint = Color(red: 0.51, green: 0.90, blue: 0.78)
    static let quiet = Color(white: 0.76)
}

struct RoleRoom: View {
    @ObservedObject var conversation: Conversation
    let start: (VoiceRole) -> Void
    let settings: () -> Void
    @AppStorage("voice.roles.v1") private var savedLibrary: Data?
    @State private var sheet: Sheet?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Sheet: String, Identifiable {
        case roles, transcript
        var id: String { rawValue }
    }

    @State private var library = RoleLibrary()
    private var role: VoiceRole { conversation.microphoneReady ? conversation.sessionRole : library.selected }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 0) {
                    HStack {
                        Text("角色对话室").font(.title2.bold())
                        Spacer()
                        Button(action: settings) {
                            Image(systemName: "gearshape").frame(width: 44, height: 44)
                        }
                        .disabled(conversation.active)
                        .accessibilityLabel("设置")
                    }
                    Spacer(minLength: 18)
                    portrait
                    VStack(spacing: 9) {
                        Text(role.name)
                            .font(.system(.largeTitle, design: .serif, weight: .semibold))
                            .multilineTextAlignment(.center)
                        Text(role.isEnglishTutor ? "英语口语老师" : "对话伙伴")
                            .font(.subheadline).foregroundStyle(RoomColor.lilac)
                    }
                    .padding(.top, 12)
                    Text(roomCaption)
                        .font(.body).foregroundStyle(RoomColor.quiet)
                        .multilineTextAlignment(.center)
                        .padding(.top, 18)
                    Spacer(minLength: 30)
                    controls
                    HStack {
                        Button { sheet = .roles } label: { Label("角色", systemImage: "person.2").frame(minHeight: 44) }
                            .disabled(conversation.active)
                        Spacer()
                        Button { sheet = .transcript } label: { Label("转写", systemImage: "text.quote").frame(minHeight: 44) }
                    }
                    .font(.subheadline.weight(.medium)).buttonStyle(.borderless)
                    .padding(.horizontal, 12).frame(minHeight: 52)
                    .overlay(alignment: .top) { Divider().overlay(.white.opacity(0.18)) }
                    .padding(.top, 20)
                }
                .padding(.horizontal, 24).padding(.bottom, 8)
                .frame(maxWidth: 520).frame(minHeight: geometry.size.height)
                .frame(maxWidth: .infinity)
            }
        }
        .background(RoomColor.stage.ignoresSafeArea())
        .foregroundStyle(.white).tint(.white)
        .preferredColorScheme(.dark)
        .onChange(of: savedLibrary, initial: true) { library = RoleLibrary.load(savedLibrary) }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(item: $sheet) { item in
            switch item {
            case .roles:
                RolePicker(library: library) { updated in
                    guard !conversation.active else { return }
                    savedLibrary = try JSONEncoder().encode(updated)
                }
            case .transcript:
                Transcript(conversation: conversation)
            }
        }
    }

    private var portrait: some View {
        ConversationPortrait(speaking: conversation.busy && conversation.status == "正在朗读",
                             level: conversation.active && !conversation.busy && !reduceMotion ? conversation.level : 0)
            .aspectRatio(1.42, contentMode: .fit)
            .frame(maxWidth: 296)
            .accessibilityHidden(true)
    }

    private var roomCaption: String {
        if conversation.active || conversation.status != "未开始" { return conversation.status }
        return role.isEnglishTutor ? "聊聊今天的事，一起练一句更自然的英语。" : "点麦克风，和我聊聊吧。"
    }

    @ViewBuilder private var controls: some View {
        VStack(spacing: 8) {
            if conversation.active {
                if conversation.canRetry {
                    Button("重试回复") { conversation.retryReply() }.frame(minHeight: 44)
                }
                if conversation.busy {
                    mainButton("停止回复", icon: "stop.fill", action: conversation.stopReply)
                } else if conversation.manual {
                    mainButton(conversation.recording ? "提交录音" : "开始录音",
                               icon: conversation.recording ? "arrow.up" : "mic.fill",
                               action: conversation.toggleRecording)
                } else {
                    mainButton("结束对话", icon: "phone.down.fill") { conversation.end() }
                }
                HStack(spacing: 20) {
                    if conversation.microphoneReady && !conversation.busy && !conversation.recording {
                        Button(conversation.manual ? "自动监听" : "手动录音") {
                            if conversation.manual { conversation.useAutomatic() } else { conversation.useManual() }
                        }
                    }
                    if conversation.busy || conversation.manual {
                        Button("结束对话") { conversation.end() }
                    }
                }.font(.subheadline).frame(minHeight: 44)
            } else {
                mainButton("开始对话", icon: "mic.fill") { start(role) }
            }
        }
    }

    private func mainButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.headline).foregroundStyle(RoomColor.stage)
                .padding(.horizontal, 38).padding(.vertical, 16)
                .background(RoomColor.lilac, in: Capsule())
        }.buttonStyle(.plain)
    }
}

// Two speech balloons form a portrait. The small balloon responds to the real microphone level.
private struct ConversationPortrait: View {
    let speaking: Bool
    let level: Double

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / 296, size.height / 208)
            context.scaleBy(x: scale, y: scale)
            func balloon(_ rect: CGRect, radius: CGFloat, tail: [CGPoint], color: Color) {
                let outline = Path(roundedRect: rect, cornerRadius: radius)
                var tip = Path()
                tip.addLines(tail)
                tip.closeSubpath()
                context.fill(outline, with: .color(color))
                context.fill(tip, with: .color(color))
            }
            var face = context
            face.translateBy(x: 140, y: 100)
            face.rotate(by: .degrees(-7))
            let bubble = Path(roundedRect: CGRect(x: -102, y: -76, width: 204, height: 148), cornerRadius: 64)
            face.fill(bubble, with: .color(RoomColor.lilac))
            var tail = Path()
            tail.addLines([CGPoint(x: -62, y: 47), CGPoint(x: -75, y: 90), CGPoint(x: -18, y: 62)])
            tail.closeSubpath()
            face.fill(tail, with: .color(RoomColor.lilac))
            for x in [-42, 18] {
                let lens = CGRect(x: x, y: -24, width: 48, height: 38)
                face.stroke(Path(roundedRect: lens, cornerRadius: 15), with: .color(RoomColor.stage), lineWidth: 4)
                face.fill(Path(ellipseIn: CGRect(x: x + 24, y: -14, width: 7, height: 14)), with: .color(RoomColor.stage))
            }
            var bridge = Path()
            bridge.move(to: CGPoint(x: 5, y: -10))
            bridge.addQuadCurve(to: CGPoint(x: 19, y: -10), control: CGPoint(x: 12, y: -15))
            face.stroke(bridge, with: .color(RoomColor.stage), lineWidth: 4)
            if speaking {
                face.fill(Path(ellipseIn: CGRect(x: 5, y: 22, width: 20, height: 17)), with: .color(RoomColor.stage))
            } else {
                var smile = Path()
                smile.move(to: CGPoint(x: 0, y: 25))
                smile.addQuadCurve(to: CGPoint(x: 26, y: 23), control: CGPoint(x: 15, y: 39))
                face.stroke(smile, with: .color(RoomColor.stage), style: StrokeStyle(lineWidth: 4, lineCap: .round))
            }
            balloon(CGRect(x: 184, y: 131, width: 91, height: 56), radius: 25,
                    tail: [CGPoint(x: 239, y: 177), CGPoint(x: 267, y: 196), CGPoint(x: 259, y: 171)],
                    color: RoomColor.mint)
            for (i, height) in [9, 19, 27, 16, 8].enumerated() {
                let h = CGFloat(height) * (0.65 + min(1, level) * 0.75)
                let rect = CGRect(x: 208 + CGFloat(i * 9), y: 159 - h / 2, width: 4, height: h)
                context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(RoomColor.stage))
            }
        }
    }
}
