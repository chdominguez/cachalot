import AppKit
import ApplicationServices
import CachalotCore
import CachalotKit

/// Posts a message into a bot's chat in the Orca desktop app, as the person, through the
/// Accessibility API.
///
/// Orca has no API for owner messages, so this drives its UI the way a person would. It works
/// with Orca in the background where it can: it opens the chat from the sidebar, writes into
/// the composer's value and presses Send, all as accessibility actions, without touching the
/// keyboard, the mouse or the clipboard. Only if Orca refuses that does it bring Orca forward
/// and paste, then restore the clipboard and the app that was in front.
@MainActor
final class OrcaChatSender {
    enum Failure: LocalizedError {
        case notTrusted, orcaNotRunning, chatNotFound(String), composerNotFound, notDelivered

        var errorDescription: String? {
            switch self {
            case .notTrusted: "Allow Cachalot in Accessibility settings"
            case .orcaNotRunning: "Orca isn't running"
            case .chatNotFound(let bot): "Couldn't find \(bot)'s chat in Orca's sidebar"
            case .composerNotFound: "Couldn't find the chat's message box"
            case .notDelivered: "Message didn't reach the chat"
            }
        }
    }

    static let orcaBundleID = "com.stablyai.orca"
    /// The last send pressed Send but the transcript didn't show it in time.
    private(set) var unconfirmed = false
    var log: (String) -> Void = { print($0) }

    static func isTrusted(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }

    /// Opens `bot`'s chat whose sidebar button starts with `chatTitle` and sends `text`.
    /// `delivered` checks the chat transcript (the source of truth) for the message.
    func send(_ text: String, bot: String, chatTitle: String, delivered: @escaping () async -> Bool) async throws {
        guard Self.isTrusted(prompt: true) else { throw Failure.notTrusted }
        guard let orca = NSRunningApplication.runningApplications(withBundleIdentifier: Self.orcaBundleID).first
        else { throw Failure.orcaNotRunning }

        let app = AXUIElementCreateApplication(orca.processIdentifier)
        // Electron only builds its accessibility tree when asked.
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)

        let composer = try await openChat(app: app, bot: bot, chatTitle: chatTitle)
        // An empty Orca composer reports its placeholder as its value. A real draft is one
        // that enables the Send button.
        let raw = (composer.string(kAXValueAttribute) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let placeholder = (composer.string("AXPlaceholderValue") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let hasDraft = composer.nearbyButton(named: "Send")?.isEnabled == true && raw != placeholder
        let draft = hasDraft ? raw : ""
        log("composer found, draft: \(draft.isEmpty ? "none" : "\"\(draft.prefix(40))…\"")")

        if try await sendInBackground(text, composer: composer) {
            // Send was pressed. Never paste after this: that's how duplicates happen.
            let ok = await delivered()
            log(ok ? "sent via accessibility actions" : "sent via accessibility actions, not confirmed yet")
            unconfirmed = !ok
        } else {
            log("background send refused, falling back to paste")
            try await sendByPasting(text, composer: composer, orca: orca)
            guard await delivered() else { throw Failure.notDelivered }
            unconfirmed = false
        }

        // Put back whatever the person had typed in that chat.
        if !draft.isEmpty, !Orca.sameMessage(draft, text) {
            try? await Task.sleep(for: .milliseconds(300))
            composer.set(kAXValueAttribute, draft as CFString)
        }
    }

    /// Diagnostics: finds the chat's sidebar button without pressing anything.
    func probe(bot: String, chatTitle: String) async -> Bool {
        guard Self.isTrusted(prompt: false),
              let orca = NSRunningApplication.runningApplications(withBundleIdentifier: Self.orcaBundleID).first
        else { log("probe: not trusted or Orca not running"); return false }
        let app = AXUIElementCreateApplication(orca.processIdentifier)
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        let windows = app.elements(kAXWindowsAttribute)
        log("probe: \(windows.count) window(s), focused: \(app.element(kAXFocusedWindowAttribute) != nil)")
        let found = (try? await findChatButton(app: app, bot: bot, chatTitle: chatTitle)) != nil
        log("probe: chat button \(found ? "found" : "NOT found")")
        return found
    }

    // MARK: Navigation

    private func openChat(app: AXUIElement, bot: String, chatTitle: String) async throws -> AXUIElement {
        guard let chatButton = try await findChatButton(app: app, bot: bot, chatTitle: chatTitle) else {
            throw Failure.chatNotFound(bot)
        }
        let before = app.element(kAXFocusedUIElementAttribute)
        AXUIElementPerformAction(chatButton, kAXPressAction as CFString)

        // The chat takes keyboard focus in its composer once it opens. A composer that was
        // already focused may belong to another chat, so give the switch a moment first.
        // When Orca is in the background it may not report focus; then look for the composer.
        for i in 0..<30 {
            try await Task.sleep(for: .milliseconds(100))
            if let focused = app.element(kAXFocusedUIElementAttribute), focused.isComposer {
                if let before, CFEqual(before, focused), i < 6 { continue }
                log("composer: focused \(focused.role ?? "?")")
                return focused
            }
            if i >= 6, let window = app.element(kAXFocusedWindowAttribute) ?? app.elements(kAXWindowsAttribute).first {
                let composers = window.descendants(limit: 20000) { $0.isComposer }
                if composers.count == 1 {
                    log("composer: the only one in the window")
                    return composers[0]
                }
                if i == 6 { log("composer: \(composers.count) candidate(s), waiting for focus") }
            }
        }
        throw Failure.composerNotFound
    }

    private func findChatButton(app: AXUIElement, bot: String, chatTitle: String) async throws -> AXUIElement? {
        for attempt in 0..<2 {
            guard let window = app.element(kAXFocusedWindowAttribute) ?? app.elements(kAXWindowsAttribute).first
            else { return nil }
            // The sidebar shows each bot as a row with its name, followed by one button per chat.
            let names = window.descendants(limit: 20000) {
                $0.role == kAXStaticTextRole && ($0.string(kAXValueAttribute) ?? $0.string(kAXTitleAttribute)) == bot
            }
            log("sidebar: \(names.count) element(s) named \(bot)")
            for name in names {
                // Walk up from the bot's name until its group shows the chat buttons.
                var node = name.parent
                var unfold: AXUIElement?
                for _ in 0..<5 {
                    guard let group = node else { break }
                    let buttons = group.descendants(limit: 300, maxDepth: 4) { $0.role == kAXButtonRole }
                    if let match = buttons.first(where: { Self.isChatButton($0.label, chatTitle: chatTitle) }) {
                        log("sidebar: found \(match.label)")
                        return match
                    }
                    unfold = unfold ?? buttons.first { $0.label.hasPrefix("Unfold") || $0.label.hasPrefix("Expand") }
                    // Stop before climbing into the next bot's group.
                    if buttons.contains(where: { $0.label.hasPrefix("Fold ") && $0.label != "Fold \(bot)" }) { break }
                    node = group.parent
                }
                // The bot may be folded; unfold and look again.
                if attempt == 0, let unfold {
                    AXUIElementPerformAction(unfold, kAXPressAction as CFString)
                    try await Task.sleep(for: .milliseconds(300))
                    break
                }
            }
        }
        return nil
    }

    /// Sidebar chat buttons read like "Home Chat · now" or "<title> · 5m".
    static func isChatButton(_ label: String, chatTitle: String) -> Bool {
        label == chatTitle || label.hasPrefix("\(chatTitle) Chat") || label.hasPrefix("\(chatTitle) ·")
    }

    // MARK: Sending

    private func sendInBackground(_ text: String, composer: AXUIElement) async throws -> Bool {
        guard composer.set(kAXValueAttribute, text as CFString) else { return false }
        try await Task.sleep(for: .milliseconds(150))
        guard Orca.sameMessage(composer.string(kAXValueAttribute) ?? "", text),
              let send = composer.nearbyButton(named: "Send"), send.isEnabled
        else { return false }
        AXUIElementPerformAction(send, kAXPressAction as CFString)
        return true
    }

    private func sendByPasting(_ text: String, composer: AXUIElement, orca: NSRunningApplication) async throws {
        let previousApp = NSWorkspace.shared.frontmostApplication
        let pasteboard = NSPasteboard.general
        let saved = pasteboard.snapshot()
        defer {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(400))
                pasteboard.restore(saved)
                if let previousApp, previousApp.bundleIdentifier != Self.orcaBundleID {
                    previousApp.activate()
                }
            }
        }

        orca.activate()
        try await Task.sleep(for: .milliseconds(250))
        composer.set(kAXFocusedAttribute, kCFBooleanTrue)
        composer.set(kAXValueAttribute, "" as CFString)
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        Keyboard.press(keyCode: 9, flags: .maskCommand) // ⌘V
        try await Task.sleep(for: .milliseconds(200))
        Keyboard.press(keyCode: 36) // Return
    }

}

// MARK: - Keyboard

enum Keyboard {
    static func press(keyCode: CGKeyCode, flags: CGEventFlags = []) {
        let src = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: down)
            e?.flags = flags
            e?.post(tap: .cghidEventTap)
        }
    }
}

// MARK: - Pasteboard snapshot

extension NSPasteboard {
    typealias Snapshot = [[NSPasteboard.PasteboardType: Data]]

    func snapshot() -> Snapshot {
        (pasteboardItems ?? []).map { item in
            Dictionary(uniqueKeysWithValues: item.types.compactMap { t in item.data(forType: t).map { (t, $0) } })
        }
    }

    func restore(_ snapshot: Snapshot) {
        clearContents()
        let items = snapshot.map { entries -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in entries { item.setData(data, forType: type) }
            return item
        }
        if !items.isEmpty { writeObjects(items) }
    }
}

// MARK: - AXUIElement helpers

extension AXUIElement {
    func attribute(_ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(self, name as CFString, &value) == .success ? value : nil
    }

    func string(_ name: String) -> String? { attribute(name) as? String }

    func element(_ name: String) -> AXUIElement? {
        guard let v = attribute(name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    func elements(_ name: String) -> [AXUIElement] { (attribute(name) as? [AXUIElement]) ?? [] }

    @discardableResult
    func set(_ name: String, _ value: CFTypeRef) -> Bool {
        AXUIElementSetAttributeValue(self, name as CFString, value) == .success
    }

    var role: String? { string(kAXRoleAttribute) }
    var parent: AXUIElement? { element(kAXParentAttribute) }
    var children: [AXUIElement] { elements(kAXChildrenAttribute) }
    var isEnabled: Bool { (attribute(kAXEnabledAttribute) as? Bool) ?? true }

    /// What a screen reader would announce: title, else description, else value.
    var label: String {
        for key in [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute] {
            if let s = string(key), !s.isEmpty { return s }
        }
        return ""
    }

    /// A chat message box: an editable text area. (An empty one has no value, only a placeholder.)
    var isComposer: Bool {
        guard role == kAXTextAreaRole else { return false }
        var settable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(self, kAXValueAttribute as CFString, &settable) == .success && settable.boolValue
    }

    /// Breadth-first search of the subtree.
    func descendants(limit: Int, maxDepth: Int = 60, where match: (AXUIElement) -> Bool) -> [AXUIElement] {
        var found: [AXUIElement] = []
        var queue: [(AXUIElement, Int)] = [(self, 0)]
        var visited = 0
        while !queue.isEmpty, visited < limit {
            let (el, depth) = queue.removeFirst()
            visited += 1
            if match(el) { found.append(el) }
            if depth < maxDepth { queue.append(contentsOf: el.children.map { ($0, depth + 1) }) }
        }
        return found
    }

    /// A button with this label in the composer's surroundings (its toolbar).
    func nearbyButton(named name: String) -> AXUIElement? {
        var node: AXUIElement? = parent
        for _ in 0..<5 {
            guard let current = node else { return nil }
            if let b = current.descendants(limit: 300, maxDepth: 4, where: { $0.role == kAXButtonRole && $0.label == name }).first {
                return b
            }
            node = current.parent
        }
        return nil
    }
}
