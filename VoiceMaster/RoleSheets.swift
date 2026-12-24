import SwiftUI

struct RolePicker: View {
    @State var library: RoleLibrary
    let persist: (RoleLibrary) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var draft: VoiceRole?
    @State private var saveFailed = false

    var body: some View {
        NavigationStack {
            List {
                ForEach(library.roles) { role in
                    HStack {
                        Button {
                            var updated = library
                            updated.select(role.id)
                            do { try persist(updated); dismiss() }
                            catch { saveFailed = true }
                        } label: {
                            HStack {
                                Image(systemName: role.id == library.selectedID ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(.tint)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(role.name).foregroundStyle(.primary)
                                    Text(role.voice.title).font(.subheadline).foregroundStyle(.secondary)
                                }
                                Spacer()
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(role.id == library.selectedID ? .isSelected : [])
                        Button { draft = role } label: {
                            Image(systemName: "pencil").frame(width: 44, height: 44)
                        }
                        .buttonStyle(.borderless).accessibilityLabel("编辑 \(role.name)")
                    }
                }
                Button {
                    draft = VoiceRole(id: UUID(), name: "", instructions: "")
                } label: { Label("新建角色", systemImage: "plus").frame(minHeight: 44) }
            }
            .navigationTitle("我的角色")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .sheet(item: $draft) { role in
                RoleEditor(draft: role, isNew: !library.roles.contains { $0.id == role.id }) { edited in
                    var updated = library
                    guard updated.save(edited) else { return }
                    try persist(updated)
                    library = updated
                }
            }
            .alert("角色保存失败，请重试。", isPresented: $saveFailed) { Button("好") {} }
        }
        .presentationDragIndicator(.visible)
    }
}

private struct RoleEditor: View {
    @State var draft: VoiceRole
    let isNew: Bool
    let save: (VoiceRole) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var saveFailed = false

    var body: some View {
        NavigationStack {
            Form {
                Section("名字") { TextField("角色名字", text: $draft.name) }
                Section {
                    Picker("音色", selection: $draft.voice) {
                        ForEach(RoleVoice.allCases, id: \.self) { voice in
                            Text(voice.title).tag(voice)
                        }
                    }
                    .pickerStyle(.menu)
                    if draft.voice != .kokoroEnglish {
                        Picker("朗读语言", selection: $draft.speechLanguage) {
                            ForEach(SpeechLanguage.allCases, id: \.self) { language in
                                Text(language.title).tag(language)
                            }
                        }
                        .pickerStyle(.menu)
                    }
                } footer: {
                    Text(draft.voice == .kokoroEnglish
                         ? "Kokoro 固定使用美式英语朗读。"
                         : "音色和朗读语言可分别选择。要让角色用指定语言回答，请在角色提示词中说明。")
                }
                Section {
                    TextEditor(text: $draft.instructions)
                        .frame(minHeight: 200)
                        .accessibilityLabel("角色提示词")
                } header: {
                    Text("角色提示词")
                } footer: {
                    Text("写下角色的身份、说话方式，以及每轮该如何回应。保存后，下次对话就会生效。")
                }
            }
            .navigationTitle(isNew ? "新建角色" : "编辑角色")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        do { try save(draft); dismiss() }
                        catch { saveFailed = true }
                    }
                    .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                              draft.instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .alert("角色保存失败，请重试。", isPresented: $saveFailed) { Button("好") {} }
        }
    }
}

struct Transcript: View {
    @ObservedObject var conversation: Conversation
    @State private var visibleMessage: UUID?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if conversation.messages.isEmpty {
                    ContentUnavailableView("还没有转写", systemImage: "text.quote",
                        description: Text("开口说完一句话后，你和角色的对话会显示在这里。"))
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 20) {
                                ForEach(conversation.messages) { message in
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(message.role == "user" ? "你" : conversation.sessionRole.name)
                                            .font(.subheadline.bold()).foregroundStyle(.secondary)
                                        Text(message.text.isEmpty ? "…" : message.text).textSelection(.enabled)
                                        if message.stopped { Text("已停止").font(.caption).foregroundStyle(.secondary) }
                                    }
                                    .accessibilityElement(children: .combine)
                                    .id(message.id)
                                }
                            }.scrollTargetLayout().frame(maxWidth: .infinity, alignment: .leading).padding()
                        }
                        .scrollPosition(id: $visibleMessage, anchor: .bottom)
                        .onAppear {
                            if let last = conversation.messages.last { proxy.scrollTo(last.id, anchor: .bottom) }
                        }
                        .onChange(of: conversation.messages.last?.id) { previous, next in
                            if visibleMessage == previous, let next { proxy.scrollTo(next, anchor: .bottom) }
                        }
                    }
                }
            }
            .navigationTitle("对话转写")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        .presentationDragIndicator(.visible)
    }
}
