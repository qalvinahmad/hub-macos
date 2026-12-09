import Foundation

/// Streams `adb logcat` for one device and hands lines to the main thread in small batches.
final class LogcatStream {
    var onLines: (([String]) -> Void)?
    var onExit: ((Int32) -> Void)?

    private let process = Process()
    private let pipe = Pipe()
    private let queue = DispatchQueue(label: "hub.logcat")
    private var remainder = Data()
    private var pending: [String] = []
    private var timer: DispatchSourceTimer?

    init(adb: URL, serial: String, backlog: Int = 500) {
        process.executableURL = adb
        process.arguments = ["-s", serial, "logcat", "-v", "threadtime", "-T", String(backlog)]
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
    }

    func start() throws {
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            self?.queue.async { self?.consume(data) }
        }
        process.terminationHandler = { [weak self] proc in
            DispatchQueue.main.async {
                self?.flush()
                self?.onExit?(proc.terminationStatus)
            }
        }
        try process.run()

        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 0.2, repeating: 0.25)
        timer.setEventHandler { [weak self] in self?.flush() }
        timer.resume()
        self.timer = timer
    }

    func stop() {
        timer?.cancel()
        timer = nil
        pipe.fileHandleForReading.readabilityHandler = nil
        if process.isRunning { process.terminate() }
    }

    private func consume(_ data: Data) {
        remainder.append(data)
        var lines: [String] = []
        var start = remainder.startIndex
        while let newline = remainder[start...].firstIndex(of: 0x0A) {
            var line = String(decoding: remainder[start..<newline], as: UTF8.self)
            if line.hasSuffix("\r") { line.removeLast() }
            lines.append(line)
            start = remainder.index(after: newline)
        }
        remainder = Data(remainder[start...])
        pending.append(contentsOf: lines)
    }

    private func flush() {
        let batch: [String] = queue.sync {
            let b = pending
            pending.removeAll(keepingCapacity: true)
            return b
        }
        if !batch.isEmpty { onLines?(batch) }
    }
}
