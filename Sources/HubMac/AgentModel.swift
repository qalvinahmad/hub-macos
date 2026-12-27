import AppKit
import Foundation

/// Mirroring and agent access, on top of the `hub` command line tool.
@MainActor
final class AgentModel: ObservableObject {
    enum Mirror: Equatable {
        case off
        case starting
        case running(URL)
    }

    @Published private(set) var cli: HubCLI?
    @Published private(set) var cliChecked = false
    @Published private(set) var approved: Set<String> = []
    @Published private(set) var stopped = false
    @Published private(set) var mirror: Mirror = .off
    @Published private(set) var error: String?
    /// adb serial to hardware serial. The first changes with the connection.
    @Published private(set) var hardwareIDs: [String: String] = [:]

    private let store = AccessStore()
    private var process: MirrorProcess?
    private var windows: [String: MirrorWindow] = [:]
    /// Opened as soon as the mirror runs.
    private var pending: [(URL) -> Void] = []
    /// A browser page may still be open, so the mirror keeps running.
    private var usedBrowser = false

    func locateCLI() async {
        cliChecked = false
        cli = await HubCLI.locate()
        cliChecked = true
    }

    /// Reads the shared settings again: `hub allow` and `hub stop` change them too.
    func refresh(adb: ADB?, devices: [Device]) async {
        approved = Set(store.approved.keys)
        stopped = store.isStopped
        guard let adb else { return }
        for device in devices where device.isOnline && hardwareIDs[device.serial] == nil {
            guard let result = try? await adb.run(["-s", device.serial, "shell", "getprop ro.serialno"], timeout: 10),
                  result.ok else { continue }
            hardwareIDs[device.serial] = result.output.isEmpty ? device.serial : result.output
        }
    }

    func isApproved(_ device: Device) -> Bool {
        hardwareIDs[device.serial].map { approved.contains($0) } ?? false
    }

    func setApproved(_ value: Bool, for device: Device) {
        guard let id = hardwareIDs[device.serial] else { return }
        attempt { try store.setApproved(value, id: id, name: device.displayName) }
    }

    func setStopped(_ value: Bool) {
        attempt { try store.setStopped(value) }
    }

    private func attempt(_ change: () throws -> Void) {
        do {
            try change()
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        approved = Set(store.approved.keys)
        stopped = store.isStopped
    }

    // MARK: Mirror

    /// Shows one phone in its own window. A private window has a screen of its own:
    /// the phone does not show what happens there and stays free to use.
    func openWindow(for device: Device, adb: ADB, isPrivate: Bool = false) {
        guard let id = hardwareIDs[device.serial] else { return }
        let key = isPrivate ? "private " + id : id
        if let window = windows[key] {
            window.show()
            return
        }
        whenRunning(adb: adb) { [weak self] url in
            guard let self, self.windows[key] == nil,
                  var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
            parts.queryItems = (parts.queryItems ?? []) + [URLQueryItem(name: isPrivate ? "private" : "phone", value: id)]
            guard let page = parts.url else { return }
            let window = MirrorWindow(title: device.displayName + (isPrivate ? " (private)" : ""), url: page)
            window.onClose = { [weak self] in
                guard let self else { return }
                self.windows[key] = nil
                if self.windows.isEmpty && !self.usedBrowser { self.stopMirror() }
            }
            self.windows[key] = window
        }
    }

    /// Shows all approved phones in the browser.
    func openBrowser(adb: ADB) {
        whenRunning(adb: adb) { [weak self] url in
            self?.usedBrowser = true
            NSWorkspace.shared.open(url)
        }
    }

    private func whenRunning(adb: ADB, _ action: @escaping (URL) -> Void) {
        if case .running(let url) = mirror {
            action(url)
            return
        }
        if mirror == .starting {
            pending.append(action)
            return
        }
        guard let cli, cli.isSupported else { return }
        pending = [action]
        let process = MirrorProcess(cli: cli, adb: adb)
        process.onURL = { [weak self] url in
            guard let self else { return }
            self.mirror = .running(url)
            let actions = self.pending
            self.pending = []
            for action in actions { action(url) }
        }
        process.onExit = { [weak self] output in
            guard let self else { return }
            if self.mirror == .starting { self.error = output.isEmpty ? "The mirror did not start." : output }
            self.mirror = .off
            self.process = nil
            self.pending = []
            self.usedBrowser = false
            for window in Array(self.windows.values) { window.close() }
        }
        do {
            error = nil
            mirror = .starting
            try process.start()
            self.process = process
        } catch {
            mirror = .off
            self.error = error.localizedDescription
        }
    }

    /// The windows close once the mirror has quit.
    func stopMirror() {
        process?.stop()
    }

    // MARK: Agent setup

    private func arguments(anyApp: Bool, files: Bool) -> [String] {
        ["mcp"] + (anyApp ? ["--any-app"] : []) + (files ? ["--files"] : [])
    }

    /// Without `--any-app` the server belongs to the Flutter project the command runs in.
    func claudeCommand(cli: HubCLI, adb: ADB, anyApp: Bool, files: Bool) -> String {
        let words = ["claude", "mcp", "add", "--env", "HUB_ADB=\(adb.path)", "--scope", anyApp ? "user" : "local", "hub", "--", cli.path]
            + arguments(anyApp: anyApp, files: files)
        return words.map(Self.shellQuote).joined(separator: " ")
    }

    /// Settings for Claude Desktop, Cursor and other MCP clients.
    func jsonConfig(cli: HubCLI, adb: ADB, anyApp: Bool, files: Bool) -> String {
        let server: [String: Any] = [
            "command": cli.path,
            "args": arguments(anyApp: anyApp, files: files),
            "env": ["HUB_ADB": adb.path, "PATH": cli.shellPath],
        ]
        let data = try? JSONSerialization.data(
            withJSONObject: ["mcpServers": ["hub": server]],
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return data.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    static func shellQuote(_ word: String) -> String {
        if word.range(of: #"^[\w@%+=:,./-]+$"#, options: .regularExpression) != nil { return word }
        return "'" + word.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }
}
