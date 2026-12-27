import Darwin
import Foundation

/// Tells the hub Android app that Hub is open, so it can show its scanner by itself.
///
/// Everyone on the network can read this. It must never hold the pairing password.
/// The format is shared with `hub run` and hub-android (`Discovery.kt`).
final class Beacon {
    private static let port: UInt16 = 8788

    private let message: Data
    private let queue = DispatchQueue(label: "hub.beacon")
    private var timer: DispatchSourceTimer?

    init() {
        let fields = [
            "app": "hub",
            "kind": "adb",
            "session": QRCode.randomString(16),
            "computer": Host.current().localizedName ?? "Mac",
        ]
        message = (try? JSONEncoder().encode(fields)) ?? Data()
    }

    func start() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: 2)
        timer.setEventHandler { [message] in Self.send(message) }
        timer.resume()
        self.timer = timer
    }

    /// Sends to every network, because the address changes when the Mac moves to another Wi-Fi.
    private static func send(_ message: Data) {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return }
        defer { close(fd) }
        var enabled: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &enabled, socklen_t(MemoryLayout<Int32>.size))

        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return }
        defer { freeifaddrs(first) }
        var next = first
        while let current = next {
            let interface = current.pointee
            next = interface.ifa_next
            guard interface.ifa_flags & UInt32(IFF_UP) != 0,
                  interface.ifa_flags & UInt32(IFF_BROADCAST) != 0,
                  interface.ifa_addr?.pointee.sa_family == UInt8(AF_INET),
                  let broadcast = interface.ifa_dstaddr else { continue }
            var target = broadcast.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
            target.sin_port = port.bigEndian
            message.withUnsafeBytes { bytes in
                withUnsafePointer(to: &target) { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
                        // Failing is fine: the QR code works without the announcement.
                        _ = sendto(fd, bytes.baseAddress, bytes.count, 0, address, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
        }
    }
}
