import Foundation

struct ProcessResult: Sendable {
    let status: Int32
    let output: String
    var ok: Bool { status == 0 }
}

/// Thin wrapper around the `adb` binary from Android platform-tools.
struct ADB: Sendable {
    let url: URL

    var path: String { url.path }

    // MARK: Locating adb

    /// Looks for adb in the usual places. GUI apps don't inherit the shell's PATH,
    /// so we check well-known locations first and then ask the user's login shell.
    static func locate(customPath: String?) async -> ADB? {
        let fm = FileManager.default
        var candidates: [String] = []

        if let p = customPath?.trimmingCharacters(in: .whitespacesAndNewlines), !p.isEmpty {
            candidates.append((p as NSString).expandingTildeInPath)
        }
        let env = ProcessInfo.processInfo.environment
        for key in ["ANDROID_HOME", "ANDROID_SDK_ROOT"] {
            if let v = env[key] { candidates.append(v + "/platform-tools/adb") }
        }
        let home = NSHomeDirectory()
        candidates += [
            home + "/Library/Android/sdk/platform-tools/adb",
            "/opt/homebrew/bin/adb",
            "/usr/local/bin/adb",
            "/opt/homebrew/share/android-commandlinetools/platform-tools/adb",
            "/usr/local/share/android-commandlinetools/platform-tools/adb",
        ]

        if let found = candidates.first(where: { fm.isExecutableFile(atPath: $0) }) {
            return ADB(url: URL(fileURLWithPath: found))
        }

        let shell = env["SHELL"] ?? "/bin/zsh"
        if let r = try? await exec(URL(fileURLWithPath: shell), ["-lc", "command -v adb"], timeout: 8),
           r.ok,
           let line = r.output.split(separator: "\n").last.map(String.init),
           fm.isExecutableFile(atPath: line) {
            return ADB(url: URL(fileURLWithPath: line))
        }
        return nil
    }

    // MARK: Running commands

    @discardableResult
    func run(_ arguments: [String], timeout: TimeInterval = 30) async throws -> ProcessResult {
        try await Self.exec(url, arguments, timeout: timeout)
    }

    /// Runs a process and captures stdout+stderr.
    /// Output goes to a temp file rather than a pipe: `adb` may fork its server daemon,
    /// which inherits the handle and would keep a pipe open forever.
    static func exec(
        _ url: URL, _ args: [String], timeout: TimeInterval, environment: [String: String]? = nil
    ) async throws -> ProcessResult {
        let fm = FileManager.default
        let outURL = fm.temporaryDirectory.appendingPathComponent("hubmac-\(UUID().uuidString).log")
        fm.createFile(atPath: outURL.path, contents: nil)
        let handle = try FileHandle(forWritingTo: outURL)

        let process = Process()
        process.executableURL = url
        process.arguments = args
        if let environment { process.environment = environment }
        process.standardOutput = handle
        process.standardError = handle
        process.standardInput = FileHandle.nullDevice

        return try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { proc in
                try? handle.close()
                let text = (try? String(contentsOf: outURL, encoding: .utf8)) ?? ""
                try? FileManager.default.removeItem(at: outURL)
                continuation.resume(returning: ProcessResult(
                    status: proc.terminationStatus,
                    output: text.trimmingCharacters(in: .whitespacesAndNewlines)
                ))
            }
            do {
                try process.run()
            } catch {
                try? handle.close()
                try? FileManager.default.removeItem(at: outURL)
                continuation.resume(throwing: error)
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if process.isRunning { process.terminate() }
            }
        }
    }

    // MARK: Parsing

    static func parseDevices(_ output: String) -> [Device] {
        output.split(separator: "\n").compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("List of devices") || line.hasPrefix("*") { return nil }
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard parts.count >= 2 else { return nil }
            let model = parts.first(where: { $0.hasPrefix("model:") })
                .map { String($0.dropFirst("model:".count)).replacingOccurrences(of: "_", with: " ") }
            return Device(serial: parts[0], state: parts[1], model: model)
        }
    }

    /// Parses `adb mdns services`.
    static func parseMDNS(_ output: String) -> [MDNSService] {
        output.split(separator: "\n").compactMap { raw in
            let parts = raw.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard parts.count >= 3, parts[1].contains("_adb-tls") else { return nil }
            let addr = parts[parts.count - 1]
            guard let colon = addr.lastIndex(of: ":"), let port = Int(addr[addr.index(after: colon)...]) else { return nil }
            let kind: MDNSService.Kind = parts[1].contains("pairing") ? .pairing : .connect
            return MDNSService(name: parts[0], host: String(addr[..<colon]), port: port, kind: kind)
        }
    }
}

struct Device: Identifiable, Hashable {
    let serial: String
    let state: String
    let model: String?

    var id: String { serial }
    var displayName: String { model ?? serial }
    var isOnline: Bool { state == "device" }
    var isWireless: Bool { serial.contains(":") || serial.contains("_adb-tls-connect") }
}

struct MDNSService: Identifiable, Hashable {
    enum Kind: Hashable { case pairing, connect }
    let name: String
    let host: String
    let port: Int
    let kind: Kind

    var id: String { "\(kind)-\(name)" }
    var address: String { "\(host):\(port)" }
}
