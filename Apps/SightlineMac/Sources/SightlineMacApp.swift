import SwiftUI

@main
struct SightlineMacApp: App {
    @State private var model = HostModel()

    var body: some Scene {
        MenuBarExtra {
            MenuBarContent(model: model)
        } label: {
            Label("Sightline", systemImage: model.isStreaming ? "dot.radiowaves.left.and.right" : "rectangle.on.rectangle")
        }

        Window("Sightline", id: "dashboard") {
            HostDashboardView(model: model)
                .frame(minWidth: 900, minHeight: 600)
        }
        .defaultSize(width: 1040, height: 680)
        .windowResizability(.contentMinSize)
        .defaultLaunchBehavior(.presented)

        Settings {
            HostSettingsView(model: model)
        }
    }
}
