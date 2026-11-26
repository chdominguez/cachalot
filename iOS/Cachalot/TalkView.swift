import CachalotCore
import CachalotKit
import SwiftUI

struct TalkView: View {
    @ObservedObject var model: PhoneModel
    @ObservedObject var loop: VoiceLoop
    @State private var pressing = false
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(colors: [Color(red: 0.18, green: 0.53, blue: 0.76), Color(red: 0.04, green: 0.15, blue: 0.27)],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()

                VStack(spacing: 24) {
                    statusLine
                    Spacer()
                    conversationText
                    Spacer()
                    talkButton
                    controls
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
            .toolbar {
                ToolbarItem(placement: .principal) { botPicker }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                }
            }
            .sheet(isPresented: $showSettings) { SettingsView(model: model) }
        }
        .tint(.white)
    }

    private var botPicker: some View {
        Menu {
            ForEach(model.bots) { bot in
                Button(bot.name) { Task { try? await model.selectBot(bot.name) } }
            }
        } label: {
            HStack(spacing: 4) {
                Text(model.botName.isEmpty ? "Cachalot" : model.botName).font(.headline)
                Image(systemName: "chevron.down").font(.caption)
            }
            .foregroundStyle(.white)
        }
    }

    private var statusLine: some View {
        VStack(spacing: 6) {
            Text(loop.conversation.indicator.title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white.opacity(0.8))
            if let error = model.connectionError ?? loop.status {
                Button { loop.clearStatus(); Task { await model.connect() } } label: {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote).multilineTextAlignment(.center)
                }
                .foregroundStyle(.yellow)
            }
        }
        .padding(.top, 8)
    }

    private var conversationText: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !loop.liveTranscript.isEmpty {
                bubble(loop.liveTranscript, mine: true, live: true)
            } else if !loop.lastSent.isEmpty {
                bubble(loop.lastSent, mine: true, live: false)
            }
            if !loop.lastReply.isEmpty && loop.liveTranscript.isEmpty {
                bubble(SpeechText.clean(loop.lastReply), mine: false, live: false)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.easeOut(duration: 0.2), value: loop.liveTranscript)
    }

    private func bubble(_ text: String, mine: Bool, live: Bool) -> some View {
        Text(text)
            .font(mine ? .title3.weight(.semibold) : .body)
            .foregroundStyle(.white.opacity(live ? 0.75 : 0.95))
            .lineLimit(mine ? 4 : 8)
            .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
            .multilineTextAlignment(mine ? .trailing : .leading)
    }

    private var talkButton: some View {
        let listening = loop.conversation.indicator == .listening
        let ring = listening ? CGFloat(max(0, min(1, (loop.level + 60) / 45))) : 0
        return ZStack {
            Circle()
                .stroke(.white.opacity(0.25), lineWidth: 2)
                .frame(width: 190 + ring * 60, height: 190 + ring * 60)
                .animation(.easeOut(duration: 0.08), value: ring)
            Circle()
                .fill(listening ? Color.white : Color.white.opacity(0.14))
                .frame(width: 170, height: 170)
                .overlay(
                    Image(systemName: symbol)
                        .font(.system(size: 54, weight: .semibold))
                        .foregroundStyle(listening ? Color(red: 0.07, green: 0.25, blue: 0.45) : .white)
                        .contentTransition(.symbolEffect(.replace))
                )
                .scaleEffect(pressing ? 0.94 : 1)
                .animation(.spring(duration: 0.2), value: pressing)
        }
        .frame(height: 260)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard !pressing else { return }
                    pressing = true
                    loop.pressTalk()
                }
                .onEnded { _ in
                    pressing = false
                    loop.releaseTalk()
                }
        )
        .accessibilityLabel("Hold to talk")
        .accessibilityAddTraits(.isButton)
    }

    private var symbol: String {
        switch loop.conversation.indicator {
        case .listening: "mic.fill"
        case .speaking: "speaker.wave.2.fill"
        case .working: "ellipsis"
        case .disconnected: "wifi.slash"
        case .idle: "waveform"
        }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            Toggle(isOn: Binding(get: { loop.conversation.conversationMode }, set: { loop.setConversationMode($0) })) {
                Label("Conversation", systemImage: "bubble.left.and.bubble.right.fill")
            }
            .toggleStyle(.button)
            Toggle(isOn: Binding(get: { loop.conversation.muted }, set: { loop.setMuted($0) })) {
                Label("Mute", systemImage: loop.conversation.muted ? "speaker.slash.fill" : "speaker.wave.2")
            }
            .toggleStyle(.button)
        }
        .buttonStyle(.bordered)
        .font(.callout.weight(.medium))
    }
}

extension Conversation.Indicator {
    var title: String {
        switch self {
        case .idle: "Hold to talk"
        case .listening: "Listening…"
        case .working: "Waiting for reply…"
        case .speaking: "Speaking"
        case .disconnected: "Not connected"
        }
    }
}
