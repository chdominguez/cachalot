import SwiftUI

@main
struct CachalotPhoneApp: App {
    @StateObject private var model = PhoneModel()

    var body: some Scene {
        WindowGroup {
            Group {
                if model.paired {
                    TalkView(model: model, loop: model.loop)
                } else {
                    PairingView(model: model)
                }
            }
            .preferredColorScheme(.dark)
        }
    }
}
