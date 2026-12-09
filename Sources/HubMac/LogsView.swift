import AppKit
import SwiftUI

struct LogsView: View {
    @EnvironmentObject private var hub: HubModel
    @EnvironmentObject private var store: LogStore
    @State private var selection: LogEntry.ID?
    @State private var autoScroll = true

    var body: some View {
        NavigationSplitView {
            RouteSidebar()
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 340)
        } content: {
            VStack(spacing: 0) {
                RouteTrail()
                Divider()
                EntryList(selection: $selection, autoScroll: $autoScroll)
                if let msg = store.statusMessage {
                    Divider()
                    Label(msg, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundColor(.orange)
                        .padding(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .navigationSplitViewColumnWidth(min: 440, ideal: 600)
        } detail: {
            EntryDetail(entry: store.entry(id: selection))
                .navigationSplitViewColumnWidth(min: 280, ideal: 380)
        }
        .searchable(text: $store.search, placement: .toolbar, prompt: "Search logs")
        .toolbar { toolbar }
        .navigationTitle("Logs")
        .frame(minWidth: 1050, minHeight: 600)
        .task { await hub.refreshDevices(); autoStart() }
        .onChange(of: store.requestedSerial) { _ in autoStart() }
        .onChange(of: hub.devices) { _ in autoStart() }
        .onDisappear { store.stop() }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Picker("Device", selection: deviceBinding) {
                if store.serial == nil { Text("No device").tag("") }
                ForEach(hub.devices.filter(\.isOnline)) { d in
                    Label(d.displayName, systemImage: d.isWireless ? "wifi" : "cable.connector").tag(d.serial)
                }
            }
            .frame(width: 180)
            .help("Device to read logs from")

            Picker("App", selection: $store.packageName) {
                Text("All apps").tag("")
                if !store.packageName.isEmpty && !store.packages.contains(store.packageName) {
                    Text(store.packageName).tag(store.packageName)
                }
                ForEach(store.packages, id: \.self) { Text($0).tag($0) }
            }
            .frame(width: 230)
            .help("Only show logs from this app")

            Button {
                Task { await store.useForegroundApp() }
            } label: {
                Image(systemName: "scope")
            }
            .help("Use the app that's currently open on the phone")
            .disabled(!store.isRunning)
        }

        ToolbarItemGroup {
            ForEach(LogLevel.allCases) { level in
                Toggle(isOn: levelBinding(level)) {
                    Image(systemName: level.symbol)
                        .foregroundColor(store.enabledLevels.contains(level) ? level.color : .secondary)
                }
                .toggleStyle(.button)
                .help(level.label)
            }

            Divider()

            Toggle(isOn: $store.isPaused) {
                Image(systemName: store.isPaused ? "play.fill" : "pause.fill")
            }
            .toggleStyle(.button)
            .help(store.isPaused ? "Resume" : "Pause")

            Toggle(isOn: $autoScroll) {
                Image(systemName: "arrow.down.to.line")
            }
            .toggleStyle(.button)
            .help("Auto-scroll to newest")

            Button {
                store.clear()
                selection = nil
            } label: {
                Image(systemName: "trash")
            }
            .help("Clear")
        }
    }

    private var deviceBinding: Binding<String> {
        Binding(
            get: { store.serial ?? "" },
            set: { serial in
                guard let adb = hub.adb, !serial.isEmpty else { return }
                selection = nil
                store.start(adb: adb, serial: serial)
            }
        )
    }

    private func levelBinding(_ level: LogLevel) -> Binding<Bool> {
        Binding(
            get: { store.enabledLevels.contains(level) },
            set: { on in
                if on { store.enabledLevels.insert(level) } else { store.enabledLevels.remove(level) }
            }
        )
    }

    private func autoStart() {
        guard let adb = hub.adb else { return }
        let online = hub.devices.filter(\.isOnline)
        if let requested = store.requestedSerial, online.contains(where: { $0.serial == requested }) {
            store.requestedSerial = nil
            if store.serial != requested || !store.isRunning {
                selection = nil
                store.start(adb: adb, serial: requested)
            }
            return
        }
        if !store.isRunning, let first = online.first {
            store.start(adb: adb, serial: first.serial)
        }
    }
}

// MARK: - Sidebar

private struct RouteSidebar: View {
    @EnvironmentObject private var store: LogStore
    @State private var showGuide = false
    private static let allKey = "\u{0}all"

    var body: some View {
        let summaries = store.routeSummaries
        List(selection: routeSelection) {
            Section("Overview") {
                RouteRow(name: "All routes", icon: "square.stack.3d.up", counts: store.totalCounts)
                    .tag(Self.allKey)
            }
            Section("Routes") {
                if summaries.isEmpty {
                    Text("Waiting for logs…").foregroundStyle(.secondary)
                }
                ForEach(summaries) { s in
                    RouteRow(
                        name: s.name,
                        icon: s.worst == .crash ? "flame.fill" : "signpost.right",
                        iconColor: s.worst?.color ?? .secondary,
                        counts: s.counts
                    )
                    .tag(s.name)
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            Button {
                showGuide = true
            } label: {
                Label("Track Flutter routes", systemImage: "questionmark.circle")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.borderless)
            .padding(10)
            .popover(isPresented: $showGuide, arrowEdge: .trailing) { RouteGuide() }
        }
    }

    private var routeSelection: Binding<String?> {
        Binding(
            get: { store.selectedRoute ?? Self.allKey },
            set: { store.selectedRoute = ($0 == Self.allKey) ? nil : $0 }
        )
    }
}

private struct RouteRow: View {
    let name: String
    var icon: String
    var iconColor: Color = .secondary
    let counts: [LogLevel: Int]

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon).foregroundColor(iconColor).frame(width: 16)
            Text(name).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            ForEach([LogLevel.info, .warning, .error, .crash]) { level in
                if let n = counts[level], n > 0 {
                    Badge(count: n, color: level.color)
                }
            }
        }
    }
}

private struct Badge: View {
    let count: Int
    let color: Color

    var body: some View {
        Text(count > 999 ? "999+" : "\(count)")
            .font(.caption2.weight(.semibold).monospacedDigit())
            .foregroundColor(.white)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(color))
    }
}

// MARK: - Route trail

private struct RouteTrail: View {
    @EnvironmentObject private var store: LogStore

    var body: some View {
        let worst = store.worstByVisit
        let visits = Array(store.visits.suffix(40))
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    if visits.count <= 1 {
                        Text(visits.isEmpty ? "Route trail appears here as you move around the app."
                                            : "No route changes yet. Add HubRouteObserver to your app (see sidebar).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(Array(visits.enumerated()), id: \.element.id) { i, visit in
                        if i > 0 {
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                        }
                        let level = worst[visit.id]
                        Button {
                            store.selectedRoute = visit.name
                        } label: {
                            HStack(spacing: 3) {
                                if let level { Image(systemName: level.symbol) }
                                Text(visit.name)
                            }
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .foregroundColor(level == nil ? .primary : .white)
                            .background(Capsule().fill(level?.color ?? Color.secondary.opacity(0.15)))
                        }
                        .buttonStyle(.plain)
                        .help("\(visit.name) at \(visit.time)")
                        .id(visit.id)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .onChange(of: store.visits.last?.id) { id in
                if let id { withAnimation { proxy.scrollTo(id, anchor: .trailing) } }
            }
        }
    }
}

// MARK: - Entry list

private struct EntryList: View {
    @EnvironmentObject private var store: LogStore
    @Binding var selection: LogEntry.ID?
    @Binding var autoScroll: Bool

    var body: some View {
        let visible = store.visibleEntries
        ScrollViewReader { proxy in
            List(visible, selection: $selection) { entry in
                EntryRow(entry: entry).id(entry.id)
            }
            .overlay {
                if visible.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: store.isRunning ? "text.alignleft" : "iphone.slash")
                            .font(.largeTitle).foregroundStyle(.tertiary)
                        Text(store.isRunning ? "No matching logs yet." : "Connect a device to see its logs.")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .onChange(of: store.entries.last?.id) { _ in
                guard autoScroll, !store.isPaused, let last = visible.last else { return }
                proxy.scrollTo(last.id, anchor: .bottom)
            }
        }
    }
}

private struct EntryRow: View {
    let entry: LogEntry

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: entry.isRoute ? "arrow.turn.down.right" : entry.level.symbol)
                .foregroundColor(entry.isRoute ? .accentColor : entry.level.color)
                .frame(width: 16)
            Text(entry.time)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Text(entry.route)
                .font(.caption2.weight(.medium))
                .lineLimit(1)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(Capsule().fill(Color.secondary.opacity(0.15)))
                .frame(maxWidth: 110, alignment: .leading)
            if let kind = entry.kind, !entry.isRoute {
                Text(kind)
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(entry.level.color)
            }
            Text(entry.title)
                .font(entry.isRoute ? .callout.weight(.semibold) : .callout)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            if entry.lines.count > 1 {
                Text("+\(entry.lines.count - 1)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
            Text(entry.tag)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(maxWidth: 120, alignment: .trailing)
        }
        .padding(.vertical, 1)
    }
}

// MARK: - Detail

private struct EntryDetail: View {
    @EnvironmentObject private var store: LogStore
    let entry: LogEntry?

    var body: some View {
        if let entry {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        Image(systemName: entry.level.symbol)
                            .font(.title2)
                            .foregroundColor(entry.level.color)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.kind ?? entry.level.label).font(.headline)
                            Text(entry.title).font(.callout).textSelection(.enabled)
                        }
                    }

                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                        GridRow { label("Route"); Text(entry.route).fontWeight(.medium) }
                        GridRow { label("Time"); Text(entry.time).monospacedDigit() }
                        GridRow { label("Level"); Text(entry.level.label) }
                        GridRow { label("Tag"); Text(entry.tag).font(.body.monospaced()) }
                        GridRow { label("PID"); Text(String(entry.pid)).monospacedDigit() }
                    }
                    .font(.callout)

                    HStack {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(copyText(entry), forType: .string)
                        } label: {
                            Label("Copy", systemImage: "doc.on.doc")
                        }
                        Button {
                            store.selectedRoute = entry.route
                        } label: {
                            Label("Show this route", systemImage: "signpost.right")
                        }
                    }

                    Divider()

                    Text(entry.detail)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(16)
            }
        } else {
            VStack(spacing: 8) {
                Image(systemName: "sidebar.right").font(.largeTitle).foregroundStyle(.tertiary)
                Text("Select a log entry to see the full message and stack trace.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func label(_ s: String) -> some View {
        Text(s).foregroundStyle(.secondary)
    }

    private func copyText(_ e: LogEntry) -> String {
        "[\(e.level.label)] \(e.kind ?? "") @ \(e.route) \(e.time) \(e.tag) (pid \(e.pid))\n\(e.detail)"
    }
}

// MARK: - Guide

struct RouteGuide: View {
    static let snippet = """
    import 'package:flutter/foundation.dart';
    import 'package:flutter/widgets.dart';

    /// Tells Hub which screen is showing.
    void hubRoute(String name) => debugPrint('[hub:route] $name');

    class HubRouteObserver extends NavigatorObserver {
      void _log(Route<dynamic>? r) {
        final name = r?.settings.name;
        if (name != null) hubRoute(name);
      }

      @override
      void didPush(Route route, Route? previousRoute) => _log(route);
      @override
      void didPop(Route route, Route? previousRoute) => _log(previousRoute);
      @override
      void didReplace({Route? newRoute, Route? oldRoute}) => _log(newRoute);
    }

    // MaterialApp(navigatorObservers: [HubRouteObserver()], ...)

    // Bottom navigation bar tabs aren't routes, so log them yourself:
    // onDestinationSelected: (i) {
    //   hubRoute(['/home', '/preview', '/profile'][i]);
    //   setState(() => index = i);
    // }
    """

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Track routes in your Flutter app").font(.headline)
            Text("Hub detects routes from go_router (`debugLogDiagnostics: true`) and native Android activities automatically. For Navigator routes and bottom-nav tabs, add this to your app:")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                Text(Self.snippet)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .frame(height: 300)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.08)))
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(Self.snippet, forType: .string)
            } label: {
                Label("Copy code", systemImage: "doc.on.doc")
            }
        }
        .padding(16)
        .frame(width: 480)
    }
}
