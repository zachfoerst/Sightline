import AppKit
import SightlineProtocol
import SightlineUI
import SwiftUI

struct MenuBarContent: View {
    let model: HostModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(statusText)

        Divider()

        if model.displays.isEmpty {
            Button("Refresh Displays") {
                Task { await model.refresh() }
            }
        } else {
            Menu("Display") {
                ForEach(model.displays) { display in
                    Button {
                        model.selectedDisplayID = display.displayID
                    } label: {
                        if display.displayID == model.selectedDisplayID {
                            Label(display.name, systemImage: "checkmark")
                        } else {
                            Text(display.name)
                        }
                    }
                }
            }

            Button(model.isStreaming ? "Stop Sharing" : "Start Sharing") {
                model.toggleStreaming()
            }
            .disabled(!model.screenRecordingGranted || !model.accessibilityGranted)
        }

        Divider()

        Button("Open Dashboard") {
            openWindow(id: "dashboard")
            NSApp.activate(ignoringOtherApps: true)
        }

        Button("Quit Sightline") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }

    private var statusText: String {
        switch model.streamingState {
        case .idle:
            return "Idle"
        case .streaming(_, let frames):
            return "Sharing \(frames) frames captured"
        case .failed(let message):
            return "Failed: \(message)"
        }
    }
}
