import AppKit
import SwiftUI

public struct MenuBarView: View {
    @ObservedObject private var store: AppStore
    private let openSettings: () -> Void

    public init(store: AppStore, openSettings: @escaping () -> Void) {
        self.store = store
        self.openSettings = openSettings
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection

            if !store.isAccessibilityTrusted {
                accessibilityBanner
            }

            Divider()

            controlsSection

            Divider()

            recentLogsSection

            Divider()

            footerSection
        }
        .padding(14)
        .frame(width: 360)
    }

    private var headerSection: some View {
        HStack(spacing: 10) {
            Image(systemName: store.statusIconName)
                .font(.title2)
                .foregroundStyle(statusColor)

            VStack(alignment: .leading, spacing: 2) {
                Text("DebugGate")
                    .font(.headline)
                HStack(spacing: 6) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 7, height: 7)
                    Text(store.statusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Text(store.config.safetyMode.shortLabel)
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.accentColor.opacity(0.14), in: Capsule())
                .foregroundStyle(Color.accentColor)
        }
    }

    private var accessibilityBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Accessibility Permission Required", systemImage: "hand.raised.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.orange)

            Text("DebugGate needs Accessibility access to inspect browser prompts and click \"Allow\" for approved apps.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button("Open Accessibility Settings") {
                    store.requestAccessibilityPermission()
                    store.openAccessibilitySettings()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button("Re-check") {
                    store.refreshAccessibilityStatus()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(10)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
    }

    private var controlsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(
                "Auto-Approve Debugging",
                isOn: Binding(
                    get: { store.config.isEnabled },
                    set: { store.config.isEnabled = $0 }
                )
            )
            .toggleStyle(.switch)

            HStack(spacing: 6) {
                Text("Arm:")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("15m") { store.arm(for: 15 * 60) }
                Button("1h") { store.arm(for: 60 * 60) }
                Button("4h") { store.arm(for: 4 * 60 * 60) }
                Button("Always") { store.arm(for: nil) }
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)

            if store.config.isEnabled, let until = store.config.armedUntil {
                HStack(spacing: 4) {
                    Image(systemName: "timer")
                    Text("Auto-pauses at \(until, style: .time)")
                }
                .font(.caption2)
                .foregroundStyle(.orange)
            }

            Toggle(
                "Launch at Login",
                isOn: Binding(
                    get: { store.launchAtLogin },
                    set: { store.setLaunchAtLogin($0) }
                )
            )
            .toggleStyle(.switch)

            if let error = store.launchAtLoginError {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var recentLogsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Recent Approvals")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button("Clear Log") {
                    store.clearLogs()
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .disabled(store.logs.isEmpty)
            }

            if store.logs.isEmpty {
                Text("No remote debugging prompts handled yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 18)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(store.logs) { entry in
                            logRow(entry)
                        }
                    }
                }
                .frame(maxHeight: 200)
            }
        }
    }

    private func logRow(_ entry: ApprovalLogEntry) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(entry.browserName)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)

                Spacer()

                Text(entry.action.label)
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        (entry.action == .approved ? Color.green : Color.orange).opacity(0.15),
                        in: Capsule()
                    )
                    .foregroundStyle(entry.action == .approved ? .green : .orange)

                Text(entry.timestamp, style: .time)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 4) {
                Text("Client: \(entry.matchedApp)")
                    .font(.caption2)
                    .foregroundStyle(.primary)
                if let detail = entry.detail, !detail.isEmpty {
                    Text("• \(detail)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(7)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
    }

    private var footerSection: some View {
        HStack {
            Button("Settings...") {
                openSettings()
            }
            .keyboardShortcut(",", modifiers: .command)

            Spacer()

            Button("Quit") {
                NSApp.terminate(nil)
            }
            .keyboardShortcut("q", modifiers: .command)
        }
    }

    private var statusColor: Color {
        if !store.isAccessibilityTrusted {
            return .orange
        }
        return store.config.isEnabled ? .green : .secondary
    }
}
