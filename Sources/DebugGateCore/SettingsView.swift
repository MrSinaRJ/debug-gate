import AppKit
import SwiftUI
import UniformTypeIdentifiers

public struct SettingsView: View {
    private enum LogFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case approved = "Allowed"
        case skipped = "Skipped"
        var id: String { rawValue }
    }

    @ObservedObject private var store: AppStore
    @State private var showingAddCLISheet = false
    @State private var logSearch = ""
    @State private var logFilter: LogFilter = .all

    public init(store: AppStore) {
        self.store = store
    }

    public var body: some View {
        TabView(selection: $store.selectedSettingsTab) {
            generalTab
                .tabItem {
                    Label("General", systemImage: "gearshape")
                }
                .tag(SettingsTab.general)

            approvedAppsTab
                .tabItem {
                    Label("Approved Apps", systemImage: "checkmark.shield")
                }
                .tag(SettingsTab.approvedApps)

            browsersTab
                .tabItem {
                    Label("Browsers", systemImage: "globe")
                }
                .tag(SettingsTab.browsers)

            logsTab
                .tabItem {
                    Label("Logs", systemImage: "list.bullet.rectangle")
                }
                .tag(SettingsTab.logs)
        }
        .padding(16)
        .frame(minWidth: 640, idealWidth: 720, minHeight: 500, idealHeight: 560)
        .sheet(isPresented: $showingAddCLISheet) {
            AddCLIToolSheet { name, processName, argPattern, expiresAfter in
                store.addCLITool(
                    name: name,
                    processName: processName,
                    argumentPattern: argPattern,
                    expiresAfter: expiresAfter
                )
            }
        }
    }

    // MARK: - General Tab

    private var generalTab: some View {
        Form {
            Section("Safety Mode") {
                Picker(
                    "Approval Policy",
                    selection: Binding(
                        get: { store.config.safetyMode },
                        set: { store.config.safetyMode = $0 }
                    )
                ) {
                    ForEach(SafetyMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.radioGroup)

                Text(store.config.safetyMode.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if store.config.safetyMode == .strict {
                    Toggle(
                        "Require active DevTools socket peer",
                        isOn: Binding(
                            get: { store.config.requireActiveSocketPeer },
                            set: { store.config.requireActiveSocketPeer = $0 }
                        )
                    )
                    Text("Blocks background-running approved apps unless they actively hold a local TCP connection to the browser's DevToolsActivePort.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Behavior") {
                Toggle(
                    "Enable Auto-Approval",
                    isOn: Binding(
                        get: { store.config.isEnabled },
                        set: { store.config.isEnabled = $0 }
                    )
                )

                Toggle(
                    "Show Notification When Approved",
                    isOn: Binding(
                        get: { store.config.notificationsEnabled },
                        set: { store.config.notificationsEnabled = $0 }
                    )
                )

                Toggle(
                    "Launch at Login",
                    isOn: Binding(
                        get: { store.launchAtLogin },
                        set: { store.setLaunchAtLogin($0) }
                    )
                )

                if let error = store.launchAtLoginError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            Section("Accessibility Permission") {
                HStack {
                    Image(systemName: store.isAccessibilityTrusted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(store.isAccessibilityTrusted ? .green : .orange)
                    Text(store.isAccessibilityTrusted ? "Granted" : "Not Granted")
                    Spacer()
                    Button("Open System Settings") {
                        store.requestAccessibilityPermission()
                        store.openAccessibilitySettings()
                    }
                    Button("Refresh") {
                        store.refreshAccessibilityStatus()
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Approved Apps Tab

    private var approvedAppsTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("In Strict mode, DebugGate only clicks Allow when one of these enabled apps or CLI tools is actively running or connected to the browser's debugging port.")
                .font(.caption)
                .foregroundStyle(.secondary)

            List {
                ForEach(store.config.approvedApps) { app in
                    HStack(spacing: 10) {
                        Toggle(
                            "",
                            isOn: Binding(
                                get: { app.isEnabled },
                                set: { _ in store.toggleApp(id: app.id) }
                            )
                        )
                        .labelsHidden()
                        .toggleStyle(.switch)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(app.name)
                                    .font(.body.weight(.medium))

                                Text(app.kind.badgeText)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(Color.secondary.opacity(0.15), in: Capsule())

                                if app.isBuiltIn {
                                    Text("Preset")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }

                                if app.requireValidSignature {
                                    Label("Signed", systemImage: "lock.shield.fill")
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.green)
                                }

                                if let expiresAt = app.expiresAt {
                                    let expired = app.isExpired()
                                    Text(expired ? "Expired" : "Exp \(expiresAt.formatted(date: .omitted, time: .shortened))")
                                        .font(.caption2.weight(.medium))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background((expired ? Color.red : Color.orange).opacity(0.15), in: Capsule())
                                        .foregroundStyle(expired ? .red : .orange)
                                }
                            }

                            Text(app.subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer()

                        Menu {
                            Button("No Expiry") { store.setAppExpiration(id: app.id, duration: nil) }
                            Divider()
                            Button("15 Minutes") { store.setAppExpiration(id: app.id, duration: 15 * 60) }
                            Button("1 Hour") { store.setAppExpiration(id: app.id, duration: 60 * 60) }
                            Button("8 Hours") { store.setAppExpiration(id: app.id, duration: 8 * 60 * 60) }
                            Button("24 Hours") { store.setAppExpiration(id: app.id, duration: 24 * 60 * 60) }
                        } label: {
                            Image(systemName: "clock")
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .help("Set expiration time")

                        if !app.isBuiltIn {
                            Button(role: .destructive) {
                                store.removeApp(id: app.id)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .help("Remove custom entry")
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))

            HStack {
                Button("Add App (.app)...") {
                    pickApplicationBundle()
                }
                Button("Add CLI Tool...") {
                    showingAddCLISheet = true
                }
                Spacer()
                Button("Reset Presets") {
                    store.resetDefaultApps()
                }
            }
        }
        .padding(.top, 8)
    }

    // MARK: - Browsers Tab

    private var browsersTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("DebugGate only monitors enabled Chromium browsers for the native \"Allow remote debugging?\" prompt.")
                .font(.caption)
                .foregroundStyle(.secondary)

            List {
                ForEach(store.config.approvedBrowsers) { browser in
                    HStack(spacing: 10) {
                        Toggle(
                            "",
                            isOn: Binding(
                                get: { browser.isEnabled },
                                set: { _ in store.toggleBrowser(id: browser.id) }
                            )
                        )
                        .labelsHidden()
                        .toggleStyle(.switch)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(browser.name)
                                .font(.body.weight(.medium))
                            Text("\(browser.bundleIdentifier) • ~/Library/Application Support/\(browser.userDataSubpath)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
        }
        .padding(.top, 8)
    }

    // MARK: - Logs Tab

    private var filteredLogs: [ApprovalLogEntry] {
        let query = logSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.logs.filter { entry in
            switch logFilter {
            case .all: break
            case .approved: if entry.action != .approved { return false }
            case .skipped: if entry.action != .skippedNoApprovedApp { return false }
            }
            guard !query.isEmpty else { return true }
            return entry.browserName.localizedCaseInsensitiveContains(query)
                || entry.matchedApp.localizedCaseInsensitiveContains(query)
                || (entry.detail?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    private var logsTab: some View {
        let entries = filteredLogs
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                TextField("Search browser, client, or details...", text: $logSearch)
                    .textFieldStyle(.roundedBorder)

                Picker("Filter", selection: $logFilter) {
                    ForEach(LogFilter.allCases) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 210)
            }

            if entries.isEmpty {
                VStack(spacing: 6) {
                    Spacer()
                    Text(store.logs.isEmpty ? "No remote debugging prompts recorded yet." : "No log entries match your filter.")
                        .foregroundStyle(.secondary)
                    Text(store.logFileURL.path)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .textSelection(.enabled)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(entries) { entry in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text(entry.browserName)
                                    .font(.body.weight(.semibold))

                                Text(entry.action.label)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(
                                        (entry.action == .approved ? Color.green : Color.orange).opacity(0.15),
                                        in: Capsule()
                                    )
                                    .foregroundStyle(entry.action == .approved ? .green : .orange)

                                Spacer()

                                Text(entry.timestamp.formatted(date: .abbreviated, time: .standard))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }

                            Text("Client: \(entry.matchedApp)")
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)

                            if let detail = entry.detail, !detail.isEmpty {
                                Text(detail)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
            }

            HStack(spacing: 10) {
                Text("\(entries.count) of \(store.logs.count) entries")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()

                Button("Copy") {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(store.formattedLogsText(entries: entries), forType: .string)
                }
                .disabled(entries.isEmpty)

                Button("Reveal File") {
                    store.revealLogFile()
                }

                Button("Clear Log", role: .destructive) {
                    store.clearLogs()
                }
                .disabled(store.logs.isEmpty)
            }
        }
        .padding(.top, 8)
    }

    private func pickApplicationBundle() {
        let panel = NSOpenPanel()
        panel.title = "Select an Approved Application"
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)

        if panel.runModal() == .OK, let url = panel.url {
            _ = store.addMacApp(from: url)
        }
    }
}

private struct AddCLIToolSheet: View {
    private enum ExpiryOption: String, CaseIterable, Identifiable {
        case none = "No Expiry"
        case m15 = "15 Minutes"
        case h1 = "1 Hour"
        case h8 = "8 Hours"
        case h24 = "24 Hours"

        var id: String { rawValue }

        var duration: TimeInterval? {
            switch self {
            case .none: return nil
            case .m15: return 15 * 60
            case .h1: return 60 * 60
            case .h8: return 8 * 60 * 60
            case .h24: return 24 * 60 * 60
            }
        }
    }

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var processName = ""
    @State private var argumentPattern = ""
    @State private var expiry: ExpiryOption = .none

    let onAdd: (String, String, String, TimeInterval?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add Custom CLI Tool")
                .font(.headline)

            Form {
                TextField("Display Name (e.g. Playwright)", text: $name)
                TextField("Process Name (e.g. playwright)", text: $processName)
                TextField("Command / Argument Pattern (e.g. @playwright/mcp)", text: $argumentPattern)
                Picker("Expires", selection: $expiry) {
                    ForEach(ExpiryOption.allCases) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
            }
            .formStyle(.grouped)

            Text("Provide at least a process name or an argument pattern to match in Strict mode.")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Add") {
                    onAdd(name, processName, argumentPattern, expiry.duration)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(
                    name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || (processName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        && argumentPattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                )
            }
        }
        .padding(18)
        .frame(width: 440)
    }
}
