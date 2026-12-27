import SwiftUI

struct AgentsView: View {
    @EnvironmentObject private var model: HubModel
    @EnvironmentObject private var agents: AgentModel
    @AppStorage("agentAnyApp") private var anyApp = false
    @AppStorage("agentFiles") private var files = false
    @State private var copied: String?

    private var online: [Device] { model.devices.filter(\.isOnline) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Mirror and agents").font(.title3.weight(.semibold))
                Spacer()
                Button(agents.stopped ? "Resume agents" : "Stop agents") {
                    agents.setStopped(!agents.stopped)
                }
                .help("Blocks agents on every phone right away")
            }
            if agents.stopped {
                Label("Agents are stopped and cannot use any phone.", systemImage: "hand.raised.fill")
                    .foregroundColor(.orange)
            }

            phones

            if let cli = agents.cli, cli.isSupported, let adb = model.adb {
                mirror(adb: adb)
                setup(cli: cli, adb: adb)
            } else {
                missingCLI
            }

            if let error = agents.error {
                Text(error)
                    .font(.callout)
                    .foregroundColor(.red)
                    .lineLimit(5)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .task {
            if agents.cli == nil { await agents.locateCLI() }
        }
        .task {
            while !Task.isCancelled {
                await model.refreshDevices()
                await agents.refresh(adb: model.adb, devices: model.devices)
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    private var phones: some View {
        GroupBox("Phones that may be shown and controlled") {
            VStack(alignment: .leading, spacing: 8) {
                if online.isEmpty {
                    Text("No phone is connected. Pair one from the QR Code tab.")
                        .foregroundStyle(.secondary)
                }
                ForEach(online) { device in
                    HStack {
                        Toggle(isOn: Binding(
                            get: { agents.isApproved(device) },
                            set: { agents.setApproved($0, for: device) }
                        )) {
                            Text(device.displayName)
                        }
                        .disabled(agents.hardwareIDs[device.serial] == nil)
                        Spacer()
                        if let adb = model.adb, agents.cli?.isSupported == true {
                            Button("Mirror") { agents.openWindow(for: device, adb: adb) }
                                .disabled(!agents.isApproved(device) || agents.mirror == .starting)
                                .help("Show this phone in its own window")
                            Button("Private") { agents.openWindow(for: device, adb: adb, isPrivate: true) }
                                .disabled(!agents.isApproved(device) || agents.mirror == .starting)
                                .help("Use apps in a window while the phone's own screen stays free (Android 10 or later)")
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        }
    }

    private func mirror(adb: ADB) -> some View {
        HStack {
            switch agents.mirror {
            case .off:
                Button("Open all in browser") { agents.openBrowser(adb: adb) }
                    .disabled(!online.contains(where: { agents.isApproved($0) }))
            case .starting:
                ProgressView().controlSize(.small)
                Text("Starting the mirror…").foregroundStyle(.secondary)
            case .running:
                Button("Open all in browser") { agents.openBrowser(adb: adb) }
                Button("Close mirror") { agents.stopMirror() }
            }
            Spacer()
        }
    }

    private func setup(cli: HubCLI, adb: ADB) -> some View {
        GroupBox("Connect an agent (MCP)") {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Use every app on the phone, not only my Flutter project", isOn: $anyApp)
                Toggle("Copy photos, videos and downloads from the phone", isOn: $files)
                Text(anyApp
                    ? "The agent can also see private things such as chats and notifications."
                    : "Run the command inside your Flutter project folder.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Copy Claude Code command") {
                        copy(agents.claudeCommand(cli: cli, adb: adb, anyApp: anyApp, files: files), "Command copied")
                    }
                    if anyApp {
                        Button("Copy JSON for other apps") {
                            copy(agents.jsonConfig(cli: cli, adb: adb, anyApp: anyApp, files: files), "JSON copied")
                        }
                    }
                }
                if let copied { Text(copied).font(.caption).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        }
        .onChange(of: anyApp) { _ in copied = nil }
        .onChange(of: files) { _ in copied = nil }
    }

    @ViewBuilder private var missingCLI: some View {
        if !agents.cliChecked {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Looking for the hub command…").foregroundStyle(.secondary)
            }
        } else if model.adb != nil {
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    Text(agents.cli.map { "hub \($0.version) is too old. Mirroring and agents need \(HubCLI.minimum)." }
                        ?? "Mirroring and agents need the hub command line tool.")
                    HStack {
                        Button("Copy install command") { model.copyToClipboard("dart install hub_flutter") }
                        Button("Retry") { Task { await agents.locateCLI() } }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            }
        }
    }

    private func copy(_ text: String, _ message: String) {
        model.copyToClipboard(text)
        copied = message
    }
}
