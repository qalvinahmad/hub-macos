import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct HubMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = HubModel()

    var body: some Scene {
        WindowGroup("Hub") {
            ContentView()
                .environmentObject(model)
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
            }
        }
    }
}
