import AppKit
import SwiftUI
import UniformTypeIdentifiers

public struct SettingsView: View {
    @ObservedObject private var store: AppStore
    @State private var showingAddCLISheet = false

    public init(store: AppStore) {
        self.store = store
    }

    public var body: some View {
        TabView {
            generalTab
                .tabItem {
                    Label("General", systemImage: "gearshape")
                }

            approvedAppsTab
                .tabItem {
                    Label("Approved Apps", systemImage: "checkmark.shield")
                }

            browsersTab
                .tabItem {
                    Label("Browsers", systemImage: "globe")
                }
        }
        .padding(16)
        .frame(width: 580, height: 470)
        .sheet(isPresented: $showingAddCLISheet) {
            AddCLIToolSheet { name, processName, argPattern in
                store.addCLITool(name: name, processName: processName, argumentPattern: argPattern)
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
                            }

                            Text(app.subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer()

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
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var processName = ""
    @State private var argumentPattern = ""

    let onAdd: (String, String, String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add Custom CLI Tool")
                .font(.headline)

            Form {
                TextField("Display Name (e.g. Playwright)", text: $name)
                TextField("Process Name (e.g. playwright)", text: $processName)
                TextField("Command / Argument Pattern (e.g. @playwright/mcp)", text: $argumentPattern)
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
                    onAdd(name, processName, argumentPattern)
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
