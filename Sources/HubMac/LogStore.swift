import Foundation

/// Collects logcat output, groups multi-line errors/crashes, and tracks which route (screen)
/// the app was on when each entry was logged.
@MainActor
final class LogStore: ObservableObject {
    @Published private(set) var entries: [LogEntry] = []
    @Published private(set) var visits: [RouteVisit] = []
    @Published private(set) var isRunning = false
    @Published private(set) var serial: String?
    @Published private(set) var packages: [String] = []
    @Published private(set) var pids: Set<Int> = []
    @Published private(set) var statusMessage: String?

    @Published var packageName = "" {
        didSet {
            guard packageName != oldValue else { return }
            pidBuffer = []
            pids = []
            Task { await refreshPids() }
        }
    }
    @Published var enabledLevels: Set<LogLevel> = [.info, .warning, .error, .crash]
    @Published var selectedRoute: String?
    @Published var search = ""
    @Published var isPaused = false {
        didSet { if !isPaused, !pausedLines.isEmpty { let l = pausedLines; pausedLines = []; receive(l) } }
    }
    /// Set by the main window to ask the Logs window to follow a device.
    @Published var requestedSerial: String?

    static let startRoute = "Launch"

    private var adb: ADB?
    private var stream: LogcatStream?
    private var pidTask: Task<Void, Never>?
    private var entryBuffer: [LogEntry] = []
    private var visitBuffer: [RouteVisit] = []
    private var pidBuffer: Set<Int> = []
    private var openBlocks: [String: OpenBlock] = [:]
    private var pausedLines: [String] = []
    private var nextEntryID = 0
    private var nextVisitID = 0
    private let maxEntries = 15_000

    private enum BlockKind { case flutterException, fatal, stack }
    private struct OpenBlock {
        let entryID: Int
        let kind: BlockKind
        let levelChar: Character
    }

    // MARK: Lifecycle

    func start(adb: ADB, serial: String) {
        stop()
        self.adb = adb
        self.serial = serial
        statusMessage = nil
        clear()

        let stream = LogcatStream(adb: adb.url, serial: serial)
        stream.onLines = { [weak self] lines in
            Task { @MainActor in self?.receive(lines) }
        }
        stream.onExit = { [weak self, weak stream] status in
            Task { @MainActor in
                guard let self, let stream, self.stream === stream else { return }
                self.isRunning = false
                self.statusMessage = "logcat stopped (exit \(status)). Is the device still connected?"
            }
        }
        do {
            try stream.start()
            self.stream = stream
            isRunning = true
        } catch {
            statusMessage = error.localizedDescription
            return
        }

        Task {
            await loadPackages()
            await refreshPids()
        }
        pidTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                await self?.refreshPids()
            }
        }
    }

    func stop() {
        stream?.stop()
        stream = nil
        pidTask?.cancel()
        pidTask = nil
        isRunning = false
    }

    func clear() {
        entryBuffer = []
        visitBuffer = []
        openBlocks = [:]
        pausedLines = []
        entries = []
        visits = []
        selectedRoute = nil
    }

    // MARK: App / package helpers

    func loadPackages() async {
        guard let adb, let serial else { return }
        guard let r = try? await adb.run(["-s", serial, "shell", "pm", "list", "packages", "-3"], timeout: 10) else { return }
        packages = r.output.split(separator: "\n")
            .map { $0.replacingOccurrences(of: "package:", with: "").trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .sorted()
    }

    func refreshPids() async {
        guard let adb, let serial, !packageName.isEmpty else { return }
        let pkg = packageName
        guard let r = try? await adb.run(["-s", serial, "shell", "pidof", pkg], timeout: 5), pkg == packageName else { return }
        let found = r.output.split(whereSeparator: { $0 == " " || $0 == "\n" }).compactMap { Int($0) }
        pidBuffer.formUnion(found)
        if pidBuffer != pids { pids = pidBuffer }
    }

    /// Picks the app that is currently on screen.
    func useForegroundApp() async {
        guard let adb, let serial else { return }
        let cmd = "dumpsys activity activities | grep -E 'ResumedActivity'"
        guard let r = try? await adb.run(["-s", serial, "shell", cmd], timeout: 8) else { return }
        for token in r.output.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "{" || $0 == "}" }) {
            guard token.contains("/"), let first = token.first, first.isLetter else { continue }
            let pkg = String(token.split(separator: "/").first ?? "")
            if pkg.contains(".") {
                if !packages.contains(pkg) { packages.append(pkg); packages.sort() }
                packageName = pkg
                return
            }
        }
    }

    // MARK: Views' queries

    func matchesApp(_ e: LogEntry) -> Bool {
        if packageName.isEmpty || e.isRoute { return true }
        if pids.contains(e.pid) { return true }
        return e.level == .crash && e.detail.contains(packageName)
    }

    var visibleEntries: [LogEntry] {
        let query = search.trimmingCharacters(in: .whitespaces)
        return entries.filter { e in
            (e.isRoute ? enabledLevels.contains(.info) : enabledLevels.contains(e.level))
                && (selectedRoute == nil || e.route == selectedRoute)
                && matchesApp(e)
                && (query.isEmpty
                    || e.title.localizedCaseInsensitiveContains(query)
                    || e.tag.localizedCaseInsensitiveContains(query)
                    || e.detail.localizedCaseInsensitiveContains(query))
        }
    }

    var routeSummaries: [RouteSummary] {
        var order: [String] = []
        var map: [String: [LogLevel: Int]] = [:]
        for e in entries where matchesApp(e) {
            if map[e.route] == nil {
                order.append(e.route)
                map[e.route] = [:]
            }
            if !e.isRoute { map[e.route]![e.level, default: 0] += 1 }
        }
        return order.map { RouteSummary(name: $0, counts: map[$0] ?? [:]) }
    }

    var totalCounts: [LogLevel: Int] {
        var c: [LogLevel: Int] = [:]
        for e in entries where !e.isRoute && matchesApp(e) { c[e.level, default: 0] += 1 }
        return c
    }

    /// Worst level seen during each route visit (for the trail).
    var worstByVisit: [Int: LogLevel] {
        var w: [Int: LogLevel] = [:]
        for e in entries where !e.isRoute && e.level >= .warning && matchesApp(e) {
            if let cur = w[e.visitID], cur >= e.level { continue }
            w[e.visitID] = e.level
        }
        return w
    }

    func entry(id: Int?) -> LogEntry? {
        guard let id, let first = entries.first?.id else { return nil }
        let i = id - first
        return entries.indices.contains(i) ? entries[i] : nil
    }

    // MARK: Ingest

    private func receive(_ lines: [String]) {
        if isPaused {
            pausedLines.append(contentsOf: lines)
            if pausedLines.count > maxEntries { pausedLines.removeFirst(pausedLines.count - maxEntries) }
            return
        }
        for line in lines { process(line) }
        if entryBuffer.count > maxEntries {
            entryBuffer.removeFirst(entryBuffer.count - maxEntries)
        }
        if visitBuffer.count > 500 { visitBuffer.removeFirst(visitBuffer.count - 500) }
        entries = entryBuffer
        visits = visitBuffer
        if pidBuffer != pids { pids = pidBuffer }
    }

    private func bufferIndex(of id: Int) -> Int? {
        guard let first = entryBuffer.first?.id else { return nil }
        let i = id - first
        return entryBuffer.indices.contains(i) ? i : nil
    }

    private func process(_ line: String) {
        guard let raw = LogcatLine(line) else { return }
        let key = "\(raw.pid)|\(raw.tag)"
        let m = raw.message

        if !packageName.isEmpty, raw.tag.hasPrefix("ActivityManager"),
           let pid = Self.startedPid(m, package: packageName) {
            pidBuffer.insert(pid)
        }

        // Continue an open multi-line block (Flutter exception box, Java/Dart stack trace…).
        if let block = openBlocks[key] {
            if let idx = bufferIndex(of: block.entryID) {
                switch block.kind {
                case .flutterException:
                    appendToFlutterBlock(m, at: idx)
                    if m.hasPrefix("════") { openBlocks[key] = nil }
                    return
                case .fatal:
                    if raw.levelChar == block.levelChar && !m.hasPrefix("FATAL EXCEPTION") {
                        entryBuffer[idx].lines.append(m)
                        return
                    }
                case .stack:
                    if raw.levelChar == block.levelChar && Self.looksLikeStack(m) {
                        entryBuffer[idx].lines.append(m)
                        return
                    }
                }
            }
            openBlocks[key] = nil
        }

        if let route = Self.detectRoute(raw, package: packageName) {
            startVisit(route, time: raw.time)
            addEntry(raw, level: .info, title: "→ \(route)", kind: "Route")
            return
        }

        if raw.tag == "flutter" && m.contains("EXCEPTION CAUGHT BY") {
            var id = addEntry(raw, level: .error, title: Self.cleanHeader(m), kind: "Flutter exception")
            if let idx = bufferIndex(of: id) { entryBuffer[idx].titleLocked = false } else { id = -1 }
            openBlocks[key] = OpenBlock(entryID: id, kind: .flutterException, levelChar: raw.levelChar)
        } else if let r = m.range(of: "Unhandled Exception:") {
            let title = String(m[r.upperBound...]).trimmingCharacters(in: .whitespaces)
            let id = addEntry(raw, level: .crash, title: title.isEmpty ? "Unhandled exception" : title, kind: "Uncaught Dart exception")
            openBlocks[key] = OpenBlock(entryID: id, kind: .stack, levelChar: raw.levelChar)
        } else if raw.tag == "AndroidRuntime" && m.hasPrefix("FATAL EXCEPTION") {
            let id = addEntry(raw, level: .crash, title: m, kind: "App crash (Java/Kotlin)")
            openBlocks[key] = OpenBlock(entryID: id, kind: .fatal, levelChar: raw.levelChar)
        } else if let r = m.range(of: "Another exception was thrown:") {
            let title = String(m[r.upperBound...]).trimmingCharacters(in: .whitespaces)
            let overflow = title.contains("overflowed")
            addEntry(raw, level: overflow ? .warning : .error, title: title,
                     kind: overflow ? "Layout overflow" : "Flutter exception")
        } else if m.contains("Fatal signal") {
            let id = addEntry(raw, level: .crash, title: m, kind: "Native crash")
            openBlocks[key] = OpenBlock(entryID: id, kind: .fatal, levelChar: raw.levelChar)
        } else {
            let level = LogLevel(logcat: raw.levelChar)
            let id = addEntry(raw, level: level, title: m, kind: nil)
            if level == .crash {
                openBlocks[key] = OpenBlock(entryID: id, kind: .fatal, levelChar: raw.levelChar)
            } else if level >= .warning {
                openBlocks[key] = OpenBlock(entryID: id, kind: .stack, levelChar: raw.levelChar)
            }
        }
    }

    private func appendToFlutterBlock(_ m: String, at idx: Int) {
        entryBuffer[idx].lines.append(m)
        let t = m.trimmingCharacters(in: .whitespaces)
        if t.contains("overflowed by") {
            entryBuffer[idx].level = .warning
            entryBuffer[idx].kind = "Layout overflow"
        }
        guard !entryBuffer[idx].titleLocked else { return }
        if t.isEmpty || t.hasPrefix("═") || t.hasPrefix("The following") || t.hasPrefix("The relevant") { return }
        entryBuffer[idx].title = t
        entryBuffer[idx].titleLocked = true
    }

    @discardableResult
    private func addEntry(_ raw: LogcatLine, level: LogLevel, title: String, kind: String?) -> Int {
        if visitBuffer.isEmpty { startVisit(Self.startRoute, time: raw.time) }
        let visit = visitBuffer[visitBuffer.count - 1]
        let entry = LogEntry(
            id: nextEntryID, time: raw.time, pid: raw.pid, tag: raw.tag,
            level: level, title: title, lines: [raw.message],
            route: visit.name, visitID: visit.id, kind: kind
        )
        nextEntryID += 1
        entryBuffer.append(entry)
        return entry.id
    }

    private func startVisit(_ name: String, time: String) {
        if visitBuffer.last?.name == name { return }
        visitBuffer.append(RouteVisit(id: nextVisitID, name: name, time: time))
        nextVisitID += 1
    }

    // MARK: Parsing helpers

    static func detectRoute(_ raw: LogcatLine, package: String) -> String? {
        let m = raw.message

        // 1. Explicit marker: debugPrint('[hub:route] /profile')
        if let r = m.range(of: "[hub:route]") {
            let name = m[r.upperBound...].trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? nil : name
        }

        // 2. go_router with debugLogDiagnostics: true
        if m.contains("GoRouter") {
            for verb in ["going to ", "pushing ", "replacing ", "push replacing "] {
                if let r = m.range(of: verb) {
                    if let path = m[r.upperBound...].split(separator: " ").first { return String(path) }
                }
            }
        }

        // 3. Native Android activities
        if raw.tag == "ActivityTaskManager" || raw.tag == "ActivityManager",
           m.contains("START u0"), let r = m.range(of: "cmp=") {
            let component = m[r.upperBound...].prefix { $0 != " " && $0 != "}" }
            let parts = component.split(separator: "/", maxSplits: 1)
            guard parts.count == 2 else { return nil }
            if !package.isEmpty && String(parts[0]) != package { return nil }
            return parts[1].split(separator: ".").last.map(String.init) ?? String(parts[1])
        }
        return nil
    }

    static func startedPid(_ m: String, package: String) -> Int? {
        guard let r = m.range(of: "Start proc ") else { return nil }
        let parts = m[r.upperBound...].split(separator: ":", maxSplits: 1)
        guard parts.count == 2, let pid = Int(parts[0]) else { return nil }
        let proc = String(parts[1].prefix { $0 != "/" && $0 != " " })
        return (proc == package || proc.hasPrefix(package + ":")) ? pid : nil
    }

    static func looksLikeStack(_ m: String) -> Bool {
        if m.hasPrefix("\t") || m.hasPrefix(" ") { return true }
        let t = m.trimmingCharacters(in: .whitespaces)
        return t.hasPrefix("at ") || t.hasPrefix("#") || t.hasPrefix("Caused by")
            || t.hasPrefix("...") || t.hasPrefix("<asynchronous suspension>")
    }

    static func cleanHeader(_ m: String) -> String {
        m.trimmingCharacters(in: CharacterSet(charactersIn: "═╡╞ "))
    }
}
