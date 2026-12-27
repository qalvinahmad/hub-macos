import Foundation

/// The `hub` command line tool (https://github.com/qalvinahmad/hub), which mirrors
/// phones and runs the MCP server for agents.
struct HubCLI: Sendable {
    let path: String
    let version: String
    /// PATH of the user's shell. `hub` may be a script that needs `dart`.
    let shellPath: String

    /// First version with `hub mirror` and `hub mcp --files`.
    static let minimum = "0.2.0"

    var isSupported: Bool { version.compare(Self.minimum, options: .numeric) != .orderedAscending }

    func environment(adb: ADB) -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = shellPath
        // Two adb versions keep restarting each other's server.
        environment["HUB_ADB"] = adb.path
        return environment
    }

    static func locate() async -> HubCLI? {
        let env = ProcessInfo.processInfo.environment
        let shell = env["SHELL"] ?? "/bin/zsh"
        // GUI apps don't inherit the shell's PATH, and it is often set in .zshrc,
        // which only interactive shells read. The marker skips greetings.
        let marker = "HUB_PATH="
        let result = try? await ADB.exec(
            URL(fileURLWithPath: shell), ["-ilc", "echo \"\(marker)$PATH\""], timeout: 8)
        let shellPath = result?.output
            .split(separator: "\n")
            .last(where: { $0.hasPrefix(marker) })
            .map { String($0.dropFirst(marker.count)) }
            ?? env["PATH"] ?? "/usr/bin:/bin"

        let folders = shellPath.split(separator: ":").map(String.init) + [NSHomeDirectory() + "/.pub-cache/bin"]
        var environment = env
        environment["PATH"] = shellPath
        // An old copy may come first on the PATH.
        var outdated: HubCLI?
        for folder in folders {
            let path = folder + "/hub"
            guard FileManager.default.isExecutableFile(atPath: path),
                  let result = try? await ADB.exec(
                      URL(fileURLWithPath: path), ["--version"], timeout: 15, environment: environment),
                  let version = parseVersion(result.output) else { continue }
            let cli = HubCLI(path: path, version: version, shellPath: shellPath)
            if cli.isSupported { return cli }
            outdated = outdated ?? cli
        }
        return outdated
    }

    /// GitHub's old CLI is also called `hub`, but prints "hub version 2.14.2".
    static func parseVersion(_ output: String) -> String? {
        for line in output.split(separator: "\n") {
            let words = line.split(separator: " ")
            if words.count == 2, words[0] == "hub", words[1].first?.isNumber == true { return String(words[1]) }
        }
        return nil
    }
}

/// What the user allowed. Shared with the `hub` command line tool, so both agree:
/// `devices.json` maps hardware serials to names, and the file `stopped` blocks agents.
struct AccessStore {
    let folder: URL

    init() {
        let custom = ProcessInfo.processInfo.environment["HUB_HOME"] ?? ""
        folder = URL(fileURLWithPath: custom.isEmpty ? NSHomeDirectory() + "/.hub" : custom)
    }

    private var devicesFile: URL { folder.appendingPathComponent("devices.json") }
    private var stoppedFile: URL { folder.appendingPathComponent("stopped") }

    /// A damaged file approves nothing.
    var approved: [String: String] {
        guard let data = try? Data(contentsOf: devicesFile) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }

    var isStopped: Bool { FileManager.default.fileExists(atPath: stoppedFile.path) }

    func setApproved(_ approved: Bool, id: String, name: String) throws {
        var devices = self.approved
        devices[id] = approved ? name : nil
        try write(try JSONEncoder().encode(devices), to: devicesFile)
    }

    func setStopped(_ stopped: Bool) throws {
        if stopped {
            try write(Data(), to: stoppedFile)
        } else if isStopped {
            try FileManager.default.removeItem(at: stoppedFile)
        }
    }

    private func write(_ data: Data, to file: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        try data.write(to: file, options: .atomic)
    }
}

/// Runs `hub mirror`, which serves the screens on this Mac.
final class MirrorProcess {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private var text = ""

    /// Called on the main thread.
    var onURL: ((URL) -> Void)?
    var onExit: ((_ output: String) -> Void)?

    init(cli: HubCLI, adb: ADB) {
        process.executableURL = URL(fileURLWithPath: cli.path)
        // It quits when its input closes, so it never outlives Hub.
        process.arguments = ["mirror", "--no-open", "--exit-with-stdin"]
        process.environment = cli.environment(adb: adb)
        process.standardInput = input
        process.standardOutput = output
        process.standardError = output
    }

    func start() throws {
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            let chunk = String(decoding: data, as: UTF8.self)
            DispatchQueue.main.async { self?.received(chunk) }
        }
        process.terminationHandler = { [weak self] _ in
            // The last output may still be on its way.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                guard let self else { return }
                self.onExit?(self.text.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        try process.run()
    }

    func stop() {
        try? input.fileHandleForWriting.close()
    }

    private func received(_ chunk: String) {
        text = String((text + chunk).suffix(4000))
        guard let match = text.range(of: #"http://127\.0\.0\.1:\d+/\?t=[\w-]+(?=\s)"#, options: .regularExpression),
              let url = URL(string: String(text[match])) else { return }
        onURL?(url)
        onURL = nil
    }
}
