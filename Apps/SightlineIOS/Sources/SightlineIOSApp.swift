import SightlineProtocol
import SwiftUI

@main
struct SightlineIOSApp: App {
    @State private var model = ClientModel()

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
        }

        WindowGroup("Session", id: "session", for: PairedMac.self) { $mac in
            if let mac {
                NavigationStack {
                    SessionView(model: model, mac: mac)
                }
                .preferredColorScheme(.dark)
            } else {
                Text("No Mac selected")
                    .preferredColorScheme(.dark)
            }
        }
    }
}
