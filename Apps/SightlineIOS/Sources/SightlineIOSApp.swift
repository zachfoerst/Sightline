import SightlineProtocol
import SwiftUI
import UIKit

@main
struct SightlineIOSApp: App {
    @State private var model = ClientModel()

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
                .task {
                    #if DEBUG
                    if ProcessInfo.processInfo.arguments.contains("--landscape") {
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(1.5))
                            guard let scene = UIApplication.shared.connectedScenes
                                .compactMap({ $0 as? UIWindowScene })
                                .first else { return }
                            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeLeft))
                        }
                    }
                    #endif
                }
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
