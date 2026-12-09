import SwiftUI

enum LogLevel: Int, CaseIterable, Identifiable, Comparable {
    case debug, info, warning, error, crash

    var id: Int { rawValue }

    static func < (lhs: LogLevel, rhs: LogLevel) -> Bool { lhs.rawValue < rhs.rawValue }

    init(logcat c: Character) {
        switch c {
        case "I": self = .info
        case "W": self = .warning
        case "E": self = .error
        case "F", "A": self = .crash
        default: self = .debug
        }
    }

    var label: String {
        switch self {
        case .debug: return "Debug"
        case .info: return "Info"
        case .warning: return "Warning"
        case .error: return "Error"
        case .crash: return "Crash"
        }
    }

    var symbol: String {
        switch self {
        case .debug: return "ant"
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        case .crash: return "flame.fill"
        }
    }

    var color: Color {
        switch self {
        case .debug: return .gray
        case .info: return .blue
        case .warning: return .orange
        case .error: return .red
        case .crash: return .purple
        }
    }
}

/// One parsed line of `adb logcat -v threadtime`.
struct LogcatLine {
    let date: String
    let time: String
    let pid: Int
    let tid: Int
    let levelChar: Character
    let tag: String
    let message: String

    private static let regex = try! NSRegularExpression(
        pattern: #"^(\d\d-\d\d)\s+(\d\d:\d\d:\d\d\.\d+)\s+(\d+)\s+(\d+)\s+([VDIWEFA])\s+(.*?)\s*:\s?(.*)$"#
    )

    init?(_ line: String) {
        let ns = line as NSString
        guard let m = Self.regex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        func group(_ i: Int) -> String { ns.substring(with: m.range(at: i)) }
        guard let pid = Int(group(3)), let tid = Int(group(4)), let level = group(5).first else { return nil }
        date = group(1)
        time = group(2)
        self.pid = pid
        self.tid = tid
        levelChar = level
        tag = group(6).trimmingCharacters(in: .whitespaces)
        message = group(7)
    }
}

struct LogEntry: Identifiable {
    let id: Int
    let time: String
    let pid: Int
    let tag: String
    var level: LogLevel
    var title: String
    var lines: [String]
    let route: String
    let visitID: Int
    var kind: String?
    var titleLocked = true

    var isRoute: Bool { kind == "Route" }
    var detail: String { lines.joined(separator: "\n") }
}

struct RouteVisit: Identifiable, Hashable {
    let id: Int
    let name: String
    let time: String
}

struct RouteSummary: Identifiable {
    let name: String
    var counts: [LogLevel: Int]
    var id: String { name }
    var worst: LogLevel? {
        LogLevel.allCases.reversed().first { $0 != .debug && (counts[$0] ?? 0) > 0 }
    }
}
