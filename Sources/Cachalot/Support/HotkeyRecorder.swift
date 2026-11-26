import AppKit
import SwiftUI

/// Click, then press the new shortcut. Esc cancels.
struct HotkeyRecorder: View {
    @Binding var hotkey: Hotkey
    var onRecordingChange: (Bool) -> Void = { _ in }
    @StateObject private var state = RecorderState()
    private var recording: Bool { state.recording }

    var body: some View {
        Button(recording ? "Press shortcut…" : hotkey.displayString) {
            recording ? stop() : start()
        }
        .frame(minWidth: 120)
        .onDisappear { stop() }
    }

    private func start() {
        state.recording = true
        onRecordingChange(true)
        state.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { stop(); return nil } // Esc
            if let new = Hotkey(event: event) {
                hotkey = new
                stop()
            } else {
                NSSound.beep()
            }
            return nil
        }
    }

    private func stop() {
        if let monitor = state.monitor { NSEvent.removeMonitor(monitor) }
        state.monitor = nil
        if state.recording { state.recording = false; onRecordingChange(false) }
    }
}

/// View-local state (the CLI toolchain lacks the macro plugin behind `@State`).
final class RecorderState: ObservableObject {
    @Published var recording = false
    var monitor: Any?
}
