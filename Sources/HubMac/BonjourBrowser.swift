import Foundation

/// Browses and resolves Bonjour services (e.g. `_adb-tls-pairing._tcp.`) on the local network.
/// Must be created and started on the main thread.
final class BonjourBrowser: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    let type: String
    let kind: MDNSService.Kind
    var onChange: (([MDNSService]) -> Void)?

    private let browser = NetServiceBrowser()
    private var services: [NetService] = []
    private var resolved: [String: MDNSService] = [:]

    init(type: String, kind: MDNSService.Kind) {
        self.type = type
        self.kind = kind
        super.init()
        browser.delegate = self
    }

    func start() {
        browser.searchForServices(ofType: type, inDomain: "local.")
    }

    func stop() {
        browser.stop()
        services.forEach { $0.stop() }
        services.removeAll()
        resolved.removeAll()
        emit()
    }

    // MARK: NetServiceBrowserDelegate

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        service.delegate = self
        services.append(service)
        service.resolve(withTimeout: 10)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        services.removeAll { $0 == service }
        resolved.removeValue(forKey: service.name)
        emit()
    }

    // MARK: NetServiceDelegate

    func netServiceDidResolveAddress(_ sender: NetService) {
        guard let ip = Self.ipv4(from: sender.addresses ?? []), sender.port > 0 else { return }
        resolved[sender.name] = MDNSService(name: sender.name, host: ip, port: sender.port, kind: kind)
        emit()
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        // Try once more; phones sometimes answer late.
        sender.resolve(withTimeout: 10)
    }

    private func emit() {
        onChange?(Array(resolved.values).sorted { $0.name < $1.name })
    }

    static func ipv4(from addresses: [Data]) -> String? {
        for data in addresses where data.count >= MemoryLayout<sockaddr_in>.size {
            let result: String? = data.withUnsafeBytes { raw in
                var sin = raw.loadUnaligned(as: sockaddr_in.self)
                guard sin.sin_family == sa_family_t(AF_INET) else { return nil }
                var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                guard inet_ntop(AF_INET, &sin.sin_addr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else { return nil }
                return String(cString: buffer)
            }
            if let result { return result }
        }
        return nil
    }
}
