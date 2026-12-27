import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: HubModel
    @Environment(\.openWindow) private var openWindow
    @State private var tab: Tab = .qr

    enum Tab: String, CaseIterable, Identifiable {
        case qr = "QR Code"
        case code = "Pairing Code"
        case devices = "Devices"
        case agents = "Agents"
        var id: Self { self }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Picker("Mode", selection: $tab) {
                    ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Button {
                    openWindow(id: "logs")
                } label: {
                    Label("Logs", systemImage: "list.bullet.rectangle.portrait")
                }
                .help("Errors, warnings, crashes and routes (⌘L)")
            }
            .padding(14)

            Divider()

            if model.adbChecked && model.adb == nil {
                ADBMissingBanner()
                Divider()
            }

            Group {
                switch tab {
                case .qr: QRPairView()
                case .code: CodePairView()
                case .devices: DevicesView()
                case .agents: AgentsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 520, height: 640)
        .onChange(of: model.phase) { phase in
            if case .connected = phase { tab = .devices }
        }
    }
}

// MARK: - QR

struct QRPairView: View {
    @EnvironmentObject private var model: HubModel

    var body: some View {
        VStack(spacing: 18) {
            VStack(spacing: 6) {
                Text("Pair with QR code").font(.title2.weight(.semibold))
                Text("On your Android phone open **Developer options → Wireless debugging → Pair device with QR code**, then scan this.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
            }

            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.white)
                    .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
                if let image = model.qrImage {
                    Image(nsImage: image)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .padding(20)
                        .opacity(isBusy ? 0.15 : 1)
                } else {
                    Image(systemName: "qrcode")
                        .font(.system(size: 90))
                        .foregroundColor(.gray.opacity(0.4))
                }
                if isBusy {
                    ProgressView().controlSize(.large)
                }
            }
            .frame(width: 270, height: 270)

            StatusView(phase: model.phase)
                .frame(minHeight: 44)

            HStack(spacing: 10) {
                Button {
                    model.startQR()
                } label: {
                    Label("New QR code", systemImage: "arrow.clockwise")
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.adb == nil || isBusy)
            }

            if !model.serviceName.isEmpty {
                Text("Service: \(model.serviceName)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(24)
    }

    private var isBusy: Bool {
        switch model.phase {
        case .pairing, .connecting: return true
        default: return false
        }
    }
}

struct StatusView: View {
    let phase: HubModel.Phase

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            icon
            Text(message)
                .font(.callout)
                .multilineTextAlignment(.leading)
                .textSelection(.enabled)
                .lineLimit(4)
        }
        .frame(maxWidth: 380)
    }

    @ViewBuilder private var icon: some View {
        switch phase {
        case .idle: Image(systemName: "circle.dashed").foregroundColor(.secondary)
        case .waitingForScan: Image(systemName: "dot.radiowaves.left.and.right").foregroundColor(.accentColor)
        case .pairing, .connecting: ProgressView().controlSize(.small)
        case .connected: Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
        }
    }

    private var message: String {
        switch phase {
        case .idle: return "Ready."
        case .waitingForScan: return "Waiting for your phone to scan… (same Wi-Fi network)"
        case .pairing(let a): return "Pairing with \(a)…"
        case .connecting(let h): return "Paired! Connecting to \(h)…"
        case .connected(let d): return "Connected to \(d)."
        case .failed(let m): return m
        }
    }
}

// MARK: - Pairing code

struct CodePairView: View {
    @EnvironmentObject private var model: HubModel
    @State private var selected: MDNSService.ID?
    @State private var manualAddress = ""
    @State private var code = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Pair with a 6-digit code").font(.title3.weight(.semibold))
            Text("On the phone tap **Pair device with pairing code**. It shows up below — pick it and type the code.")
                .font(.callout)
                .foregroundStyle(.secondary)

            GroupBox("Phones waiting to pair") {
                if model.pairingServices.isEmpty {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Searching the local network…").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 80)
                } else {
                    List(model.pairingServices, selection: $selected) { service in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(service.name).font(.body.monospaced())
                            Text(service.address).font(.caption).foregroundStyle(.secondary)
                        }
                        .tag(service.id)
                    }
                    .frame(minHeight: 120)
                }
            }

            TextField("Or enter IP address & port (e.g. 192.168.1.7:37099)", text: $manualAddress)
                .textFieldStyle(.roundedBorder)

            HStack {
                TextField("Pairing code", text: $code)
                    .textFieldStyle(.roundedBorder)
                    .font(.title3.monospaced())
                    .frame(width: 160)
                    .onSubmit(pair)
                Button("Pair", action: pair)
                    .keyboardShortcut(.defaultAction)
                    .disabled(targetAddress == nil || code.count < 6 || model.adb == nil)
            }

            StatusView(phase: model.phase)
            Spacer()
        }
        .padding(20)
    }

    private var targetAddress: String? {
        let manual = manualAddress.trimmingCharacters(in: .whitespaces)
        if !manual.isEmpty { return manual }
        return model.pairingServices.first(where: { $0.id == selected })?.address
    }

    private func pair() {
        guard let address = targetAddress, code.count >= 6 else { return }
        Task { await model.pair(address: address, code: code) }
    }
}

// MARK: - Devices

struct DevicesView: View {
    @EnvironmentObject private var model: HubModel
    @State private var address = ""
    @State private var showLog = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Connected devices").font(.title3.weight(.semibold))
                Spacer()
                Button("Restart adb server") {
                    Task { await model.restartServer() }
                }
                .disabled(model.adb == nil)
                .help("Restarts adb under Hub so it can use the local network")
                Button {
                    Task { await model.refreshDevices() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(model.isRefreshing || model.adb == nil)
                .help("Refresh (⌘R)")
            }

            if model.devices.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "iphone.slash").font(.largeTitle).foregroundStyle(.tertiary)
                    Text("No devices yet. Pair one from the QR Code tab.").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 140)
            } else {
                List(model.devices) { device in
                    DeviceRow(device: device)
                }
                .frame(minHeight: 160)
            }

            GroupBox("Connect to an already-paired phone") {
                VStack(alignment: .leading, spacing: 8) {
                    if !model.connectServices.isEmpty {
                        ForEach(model.connectServices) { service in
                            HStack {
                                Text(service.address).font(.callout.monospaced())
                                Spacer()
                                Button("Connect") { Task { await model.connect(address: service.address) } }
                            }
                        }
                    }
                    HStack {
                        TextField("IP:port from the Wireless debugging screen", text: $address)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { Task { await model.connect(address: address) } }
                        Button("Connect") { Task { await model.connect(address: address) } }
                            .disabled(address.isEmpty || model.adb == nil)
                    }
                }
                .padding(4)
            }

            if let notice = model.notice {
                Text(notice).font(.callout).foregroundStyle(.secondary)
            }

            DisclosureGroup("adb log", isExpanded: $showLog) {
                ScrollView {
                    Text(model.log.joined(separator: "\n"))
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 110)
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .task { await model.refreshDevices() }
    }
}

struct DeviceRow: View {
    @EnvironmentObject private var model: HubModel
    @EnvironmentObject private var logs: LogStore
    @Environment(\.openWindow) private var openWindow
    let device: Device

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: device.isWireless ? "wifi" : "cable.connector")
                .foregroundColor(device.isOnline ? .green : .orange)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(device.displayName).font(.body.weight(.medium))
                Text("\(device.serial) · \(device.state)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            if device.isOnline {
                Button {
                    logs.requestedSerial = device.serial
                    openWindow(id: "logs")
                } label: {
                    Image(systemName: "list.bullet.rectangle.portrait")
                }
                .buttonStyle(.borderless)
                .help("Open logs for this device")
                Button {
                    Task { await model.allowCompanion(on: device) }
                } label: {
                    Image(systemName: "iphone")
                }
                .buttonStyle(.borderless)
                .help("Let the hub app on this phone turn on Wireless debugging by itself")
            }
            Button {
                model.copyToClipboard("flutter run -d \(device.serial)")
            } label: {
                Image(systemName: "doc.on.doc")
            }
            .buttonStyle(.borderless)
            .help("Copy “flutter run -d \(device.serial)”")
            if device.isWireless {
                Button("Disconnect") { Task { await model.disconnect(device) } }
                    .buttonStyle(.borderless)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - adb missing

struct ADBMissingBanner: View {
    @EnvironmentObject private var model: HubModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("adb (Android platform-tools) wasn't found", systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
                .foregroundColor(.orange)
            Text("Install it with Homebrew or Android Studio, or point Hub at an existing adb binary.")
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack {
                Button("Copy brew command") {
                    model.copyToClipboard("brew install --cask android-platform-tools")
                }
                Button("Choose adb…") { model.chooseADB() }
                Button("Retry") { Task { await model.locateADB() } }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.08))
    }
}
