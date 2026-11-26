import CachalotKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: PhoneModel
    @Environment(\.dismiss) private var dismiss
    @State private var apiKey = ""
    @State private var voices: [VoiceOption] = []

    var body: some View {
        NavigationStack {
            Form {
                Section("Voice") {
                    Picker("Provider", selection: Binding(get: { model.voiceProvider }, set: { model.voiceProvider = $0; reload() })) {
                        ForEach(VoiceProviderKind.allCases.filter { $0 != .server }) { Text($0.title).tag($0) }
                    }
                    if model.voiceProvider.needsKey {
                        SecureField("API key", text: $apiKey)
                            .onSubmit { model.setAPIKey(apiKey, for: model.voiceProvider); reload() }
                    }
                    if !voices.isEmpty {
                        Picker("Voice", selection: voiceBinding) {
                            Text("Default").tag("")
                            ForEach(voices) { Text($0.name).tag($0.id) }
                        }
                    }
                }
                Section("Listening") {
                    TextField("Language", text: $model.localeID)
                        .onSubmit { Task { await model.loop.prepareSpeech(localeID: model.localeID) } }
                    Toggle("Interrupt by voice", isOn: $model.bargeIn)
                }
                Section("Server") {
                    LabeledContent("Connected to", value: model.serverName)
                    Button("Forget this server", role: .destructive) { model.unpair(); dismiss() }
                }
            }
            .navigationTitle("Settings")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { save(); dismiss() } } }
            .onAppear(perform: reload)
        }
    }

    private var voiceBinding: Binding<String> {
        Binding(get: {
            switch model.voiceProvider {
            case .elevenLabs: model.elevenLabsVoice
            case .openAI: model.openAIVoice
            default: model.appleVoice
            }
        }, set: { v in
            switch model.voiceProvider {
            case .elevenLabs: model.elevenLabsVoice = v
            case .openAI: model.openAIVoice = v
            default: model.appleVoice = v
            }
            model.loop.setSynthesizer(model.makeSynthesizer())
        })
    }

    private func save() {
        if model.voiceProvider.needsKey, apiKey != model.apiKey(for: model.voiceProvider) {
            model.setAPIKey(apiKey, for: model.voiceProvider)
        }
    }

    private func reload() {
        apiKey = model.apiKey(for: model.voiceProvider)
        switch model.voiceProvider {
        case .apple, .server: voices = AppleSynthesizer.voices(language: model.localeID)
        case .openAI: voices = OpenAISynthesizer.voices
        case .elevenLabs:
            voices = []
            let key = apiKey
            guard !key.isEmpty else { return }
            Task { voices = (try? await ElevenLabsSynthesizer.voices(apiKey: key)) ?? [] }
        }
    }
}
