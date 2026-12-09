import AppKit
import Foundation

@MainActor
final class HubModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case waitingForScan
        case pairing(String)
        case connecting(String)
        case connected(String)
        case failed(String)
    }

    @Published private(set) var adb: ADB?
    @Published private(set) var adbChecked = false
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var qrImage: NSImage?
    @Published private(set) var serviceName = ""
    @Published private(set) var devices: [Device] = []
    @Published private(set) var pairingServices: [MDNSService] = []
    @Published private(set) var connectServices: [MDNSService] = []
    @Published private(set) var log: [String] = []
    @Published private(set) var isRefreshing = false

    private static let adbPathKey = "customADBPath"
    var customADBPath: String {
        get { UserDefaults.standard.string(forKey: Self.adbPathKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: Self.adbPathKey) }
    }

    private var password = ""
    private var busy = false
    private var bonjourPairing: [MDNSService] = []
    private var bonjourConnect: [MDNSService] = []
    private var adbPairing: [MDNSService] = []
    private var adbConnect: [MDNSService] = []
    private var pollTask: Task<Void, Never>?

    private let pairingBrowser = BonjourBrowser(type: "_adb-tls-pairing._tcp.", kind: .pairing)
    private let connectBrowser = BonjourBrowser(type: "_adb-tls-connect._tcp.", kind: .connect)

    init() {
        pairingBrowser.onChange = { [weak self] list in
            Task { @MainActor in
                self?.bonjourPairing = list
                self?.mergeServices()
            }
        }
        connectBrowser.onChange = { [weak self] list in
            Task { @MainActor in
                self?.bonjourConnect = list
                self?.mergeServices()
            }
        }
        pairingBrowser.start()
        connectBrowser.start()
        startPolling()

        Task { await locateADB() }
    }

    // MARK: adb

    func locateADB() async {
        let found = await ADB.locate(customPath: customADBPath)
        adb = found
        adbChecked = true
        if let found {
            appendLog("Using adb at \(found.path)")
            _ = try? await found.run(["start-server"], timeout: 20)
            await refreshDevices()
            if qrImage == nil { startQR() }
        } else {
            appendLog("adb not found")
        }
    }

    func chooseADB() {
        let panel = NSOpenPanel()
        panel.title = "Choose the adb binary"
        panel.message = "Usually ~/Library/Android/sdk/platform-tools/adb"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Android/sdk/platform-tools")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        customADBPath = url.path
        Task { await locateADB() }
    }

    // MARK: QR pairing

    func startQR() {
        serviceName = "hub-" + QRCode.randomString(8)
        password = QRCode.randomString(10)
        qrImage = QRCode.image(for: QRCode.adbPairingPayload(name: serviceName, password: password))
        busy = false
        phase = adb == nil ? .failed("adb was not found. Install Android platform-tools first.") : .waitingForScan
        checkForQRMatch()
    }

    private func checkForQRMatch() {
        guard phase == .waitingForScan, !busy else { return }
        guard let service = pairingServices.first(where: { $0.name == serviceName }) else { return }
        Task { await pair(address: service.address, code: password) }
    }

    // MARK: Pairing (QR or code)

    func pair(address: String, code: String) async {
        guard let adb else {
            phase = .failed("adb was not found.")
            return
        }
        guard !busy else { return }
        busy = true
        defer { busy = false }

        let address = address.trimmingCharacters(in: .whitespaces)
        let code = code.trimmingCharacters(in: .whitespaces)
        phase = .pairing(address)
        appendLog("$ adb pair \(address)")
        let before = Set(devices.map(\.serial))

        do {
            let result = try await adb.run(["pair", address, code], timeout: 30)
            appendLog(result.output)
            guard result.output.contains("Successfully paired") else {
                phase = .failed(result.output.isEmpty ? "Pairing failed." : result.output)
                return
            }
        } catch {
            phase = .failed(error.localizedDescription)
            return
        }

        let host = address.split(separator: ":").first.map(String.init) ?? address
        phase = .connecting(host)
        await connectAfterPairing(host: host, knownSerials: before)
    }

    private func connectAfterPairing(host: String, knownSerials: Set<String>) async {
        guard let adb else { return }
        var attempted = Set<String>()
        let deadline = Date().addingTimeInterval(25)

        while Date() < deadline {
            if let service = connectServices.first(where: { $0.host == host }), !attempted.contains(service.address) {
                attempted.insert(service.address)
                appendLog("$ adb connect \(service.address)")
                if let r = try? await adb.run(["connect", service.address], timeout: 15) { appendLog(r.output) }
            }
            await refreshDevices()
            if let device = devices.first(where: {
                $0.isOnline && ($0.serial.hasPrefix(host + ":") || ($0.isWireless && !knownSerials.contains($0.serial)))
            }) {
                phase = .connected(device.displayName)
                NSSound(named: "Glass")?.play()
                return
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        phase = .failed("Paired, but the phone didn't show up for connecting. Keep Wireless debugging open on the same Wi-Fi, then use Connect in the Devices tab.")
    }

    // MARK: Devices

    func refreshDevices() async {
        guard let adb else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        if let r = try? await adb.run(["devices", "-l"], timeout: 10) {
            devices = ADB.parseDevices(r.output)
        }
    }

    func connect(address: String) async {
        guard let adb else { return }
        let address = address.trimmingCharacters(in: .whitespaces)
        guard !address.isEmpty else { return }
        appendLog("$ adb connect \(address)")
        if let r = try? await adb.run(["connect", address], timeout: 15) { appendLog(r.output) }
        await refreshDevices()
    }

    func disconnect(_ device: Device) async {
        guard let adb else { return }
        appendLog("$ adb disconnect \(device.serial)")
        if let r = try? await adb.run(["disconnect", device.serial], timeout: 10) { appendLog(r.output) }
        await refreshDevices()
    }

    func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: Discovery fallback (adb's own mDNS)

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.pollADBMDNS()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    private func pollADBMDNS() async {
        guard let adb else { return }
        guard let r = try? await adb.run(["mdns", "services"], timeout: 5) else { return }
        let services = ADB.parseMDNS(r.output)
        adbPairing = services.filter { $0.kind == .pairing }
        adbConnect = services.filter { $0.kind == .connect }
        mergeServices()
    }

    private func mergeServices() {
        pairingServices = Self.dedupe(bonjourPairing + adbPairing)
        connectServices = Self.dedupe(bonjourConnect + adbConnect)
        checkForQRMatch()
    }

    private static func dedupe(_ list: [MDNSService]) -> [MDNSService] {
        var seen = Set<String>()
        return list.filter { seen.insert($0.name).inserted }.sorted { $0.name < $1.name }
    }

    private func appendLog(_ line: String) {
        guard !line.isEmpty else { return }
        log.append(line)
        if log.count > 200 { log.removeFirst(log.count - 200) }
    }
}
