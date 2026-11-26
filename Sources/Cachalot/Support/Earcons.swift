import AppKit
import CachalotCore
import CachalotKit

/// Short sounds so the person knows what happened without looking.
enum Earcons {
    static func play(_ earcon: Conversation.Earcon) {
        let name: String = switch earcon {
        case .listening: "Tink"
        case .sent: "Pop"
        case .error: "Basso"
        case .cancelled: "Bottle"
        }
        guard let sound = NSSound(named: NSSound.Name(name))?.copy() as? NSSound else { return }
        sound.volume = earcon == .error ? 0.6 : 0.35
        sound.play()
    }
}
