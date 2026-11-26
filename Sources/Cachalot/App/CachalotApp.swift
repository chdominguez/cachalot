import AppKit
import CachalotCore
import CachalotKit
import SwiftUI

@main
struct CachalotApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            Image(nsImage: WhaleGlyph.image(for: model.conversation.indicator))
                .accessibilityLabel("Cachalot")
        }
        .menuBarExtraStyle(.menu)

        Window("Cachalot Settings", id: "settings") {
            SettingsView(model: model)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
    }
}

extension Conversation.Indicator {
    var symbol: String {
        switch self {
        case .idle: "waveform"
        case .listening: "mic.fill"
        case .working: "ellipsis.bubble"
        case .speaking: "speaker.wave.2.fill"
        case .disconnected: "wifi.slash"
        }
    }

    var title: String {
        switch self {
        case .idle: "Ready"
        case .listening: "Listening…"
        case .working: "Waiting for reply…"
        case .speaking: "Speaking"
        case .disconnected: "Voice server offline"
        }
    }
}

struct MenuContent: View {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text("\(model.botName.isEmpty ? "Cachalot" : model.botName) · \(model.conversation.indicator.title)")
        if !model.liveTranscript.isEmpty {
            Text("“\(model.liveTranscript.suffix(60))”")
        }
        if let status = model.status {
            Button("⚠︎ \(status)") { model.clearStatus() }
        }
        Divider()

        Toggle("Mute", isOn: Binding(get: { model.muted }, set: { model.setMuted($0) }))
        Toggle("Conversation Mode", isOn: Binding(get: { model.conversationMode }, set: { model.setConversationMode($0) }))
            .keyboardShortcut("c")

        Menu("Talk to") {
            ForEach(model.bots) { bot in
                Toggle(bot.name, isOn: Binding(get: { model.botName == bot.name }, set: { if $0 { model.selectBot(bot.name) } }))
            }
            if model.bots.isEmpty { Text("No bots found") }
            Divider()
            Button("Refresh") { Task { await model.loadEnvironments() } }
        }
        Menu("Voice") {
            ForEach(VoiceProviderKind.allCases) { p in
                Toggle(p.title, isOn: Binding(get: { model.voiceProvider == p }, set: { if $0 { model.voiceProvider = p } }))
            }
            if !model.voiceOptions.isEmpty {
                Divider()
                ForEach(model.voiceOptions.prefix(25)) { v in
                    Toggle(v.name, isOn: Binding(get: { model.selectedVoice == v.id }, set: { if $0 { model.selectedVoice = v.id } }))
                }
            }
        }
        Divider()

        Button("Shortcut: \(model.hotkey.displayString)…") { showSettings() }
        Button("Server…") { showSettings() }
            .keyboardShortcut(",")
        Toggle("Open at Login", isOn: Binding(get: { model.loginItemEnabled }, set: { model.setLoginItem($0) }))
        Divider()
        Button("Quit") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private func showSettings() {
        openWindow(id: "settings")
        NSApp.activate()
    }
}

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @StateObject private var draft = SettingsDraft()

    var body: some View {
        Form {
            Picker("Orca server", selection: Binding(get: { model.environmentID }, set: { model.selectEnvironment($0) })) {
                ForEach(model.environments) { Text($0.name).tag($0.id) }
            }
            Picker("Talk to", selection: Binding(get: { model.botName }, set: { model.selectBot($0) })) {
                ForEach(model.bots) { Text($0.name).tag($0.name) }
            }
            TextField("Chat", text: $model.chatTitle, prompt: Text("Home"))
            TextField("Voice server", text: $draft.voiceURL, prompt: Text("http://host:6790"))
                .onSubmit { model.voiceURL = draft.voiceURL }
            TextField("Language", text: $draft.localeID, prompt: Text("es-ES"))
                .onSubmit {
                    model.localeID = draft.localeID
                    Task { await model.prepareSpeech() }
                }
            LabeledContent("Push to talk") {
                HotkeyRecorder(hotkey: Binding(get: { model.hotkey }, set: { model.hotkey = $0 })) { recording in
                    HotkeyCenter.shared.register(recording ? nil : model.hotkey)
                }
            }
            Toggle("Interrupt by voice", isOn: $model.bargeInEnabled)
            Section("Voice") {
                Picker("Provider", selection: Binding(get: { model.voiceProvider }, set: { model.voiceProvider = $0 })) {
                    ForEach(VoiceProviderKind.allCases) { Text($0.title).tag($0) }
                }
                if model.voiceProvider.needsKey {
                    SecureField("API key", text: $draft.apiKey)
                        .onSubmit { model.setAPIKey(draft.apiKey, for: model.voiceProvider) }
                }
                if !model.voiceOptions.isEmpty {
                    Picker("Voice", selection: Binding(get: { model.selectedVoice }, set: { model.selectedVoice = $0 })) {
                        Text("Default").tag("")
                        ForEach(model.voiceOptions) { Text($0.name).tag($0.id) }
                    }
                }
            }
            LabeledContent("Accessibility") {
                if OrcaChatSender.isTrusted(prompt: false) {
                    Text("Allowed").foregroundStyle(.secondary)
                } else {
                    Button("Allow…") {
                        _ = OrcaChatSender.isTrusted(prompt: true)
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            draft.voiceURL = model.voiceURL; draft.localeID = model.localeID
            draft.apiKey = model.apiKey(for: model.voiceProvider)
        }
        .onChange(of: model.voiceProviderRaw) { draft.apiKey = model.apiKey(for: model.voiceProvider) }
        .onDisappear {
            if model.voiceProvider.needsKey, draft.apiKey != model.apiKey(for: model.voiceProvider) {
                model.setAPIKey(draft.apiKey, for: model.voiceProvider)
            }
            if draft.voiceURL != model.voiceURL { model.voiceURL = draft.voiceURL }
            if draft.localeID != model.localeID { model.localeID = draft.localeID; Task { await model.prepareSpeech() } }
        }
    }
}

final class SettingsDraft: ObservableObject {
    @Published var voiceURL = ""
    @Published var localeID = ""
    @Published var apiKey = ""
}
