import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct HubMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = HubModel()
    @StateObject private var logs = LogStore()
    @StateObject private var agents = AgentModel()

    var body: some Scene {
        WindowGroup("Hub") {
            ContentView()
                .environmentObject(model)
                .environmentObject(agents)
                .environmentObject(logs)
        }
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New QR Code") { model.startQR() }
                    .keyboardShortcut("n")
            }
            CommandGroup(after: .newItem) {
                Button("Refresh Devices") { Task { await model.refreshDevices() } }
                    .keyboardShortcut("r")
                ShowLogsCommand()
            }
        }

        Window("Logs", id: "logs") {
            LogsView()
                .environmentObject(model)
                .environmentObject(logs)
        }
        .defaultSize(width: 1240, height: 760)
    }
}

private struct ShowLogsCommand: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Show Logs") { openWindow(id: "logs") }
            .keyboardShortcut("l")
    }
}
