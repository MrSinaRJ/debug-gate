import AppKit
import Combine
import Foundation
import ServiceManagement
import UserNotifications

@MainActor
public final class AppStore: ObservableObject {
    private enum StorageKey {
        static let config = "DebugGate.config.v1"
        static let logs = "DebugGate.logs.v1"
    }

    @Published public var config: AppConfig {
        didSet {
            guard config != oldValue else { return }
            if !config.isEnabled && config.armedUntil != nil {
                config.armedUntil = nil
            }
            saveConfig()
            syncWatcher()
            if config.notificationsEnabled && !oldValue.notificationsEnabled {
                requestNotificationPermission()
            }
        }
    }

    @Published public private(set) var logs: [ApprovalLogEntry] = []
    @Published public private(set) var isAccessibilityTrusted: Bool
    @Published public private(set) var launchAtLogin: Bool
    @Published public var launchAtLoginError: String?

    private let defaults: UserDefaults
    private var watcher: AccessibilityWatcher?
    private var trustPollTimer: Timer?
    private var activeObserver: NSObjectProtocol?

    public init(defaults: UserDefaults = .standard, startWatcher: Bool = true) {
        self.defaults = defaults
        self.config = Self.loadConfig(from: defaults)
        self.logs = Self.loadLogs(from: defaults)
        self.isAccessibilityTrusted = AccessibilityWatcher.isTrusted(prompt: false)
        self.launchAtLogin = Self.readLaunchAtLoginStatus()

        if startWatcher {
            self.watcher = AccessibilityWatcher { [weak self] entry in
                Task { @MainActor [weak self] in
                    self?.recordEvent(entry)
                }
            }
            syncWatcher()
            startTrustMonitoring()
        }
    }

    deinit {
        trustPollTimer?.invalidate()
        if let activeObserver {
            NotificationCenter.default.removeObserver(activeObserver)
        }
    }

    // MARK: - Status

    public var statusIconName: String {
        if !isAccessibilityTrusted {
            return "exclamationmark.shield.fill"
        }
        return config.isEnabled ? "checkmark.shield.fill" : "shield.slash"
    }

    public var statusText: String {
        if !isAccessibilityTrusted {
            return "Permission Needed"
        }
        return config.isEnabled ? "Active" : "Paused"
    }

    public var isRunningAsAppBundle: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    // MARK: - Actions

    public func toggleEnabled() {
        config.isEnabled.toggle()
        if !config.isEnabled {
            config.armedUntil = nil
        }
    }

    public func arm(for duration: TimeInterval?) {
        config.armedUntil = duration.map { Date().addingTimeInterval($0) }
        config.isEnabled = true
    }

    public func setAppExpiration(id: String, duration: TimeInterval?) {
        guard let index = config.approvedApps.firstIndex(where: { $0.id == id }) else { return }
        config.approvedApps[index].expiresAt = duration.map { Date().addingTimeInterval($0) }
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        launchAtLoginError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = Self.readLaunchAtLoginStatus()
        } catch {
            launchAtLogin = Self.readLaunchAtLoginStatus()
            launchAtLoginError = "Requires installed DebugGate.app (\(error.localizedDescription))"
        }
    }

    public func requestAccessibilityPermission() {
        _ = AccessibilityWatcher.isTrusted(prompt: true)
        refreshAccessibilityStatus()
    }

    public func openAccessibilitySettings() {
        AccessibilityWatcher.openAccessibilitySettings()
    }

    public func refreshAccessibilityStatus() {
        let trusted = AccessibilityWatcher.isTrusted(prompt: false)
        if trusted != isAccessibilityTrusted {
            isAccessibilityTrusted = trusted
            syncWatcher()
        }
    }

    public func toggleApp(id: String) {
        guard let index = config.approvedApps.firstIndex(where: { $0.id == id }) else { return }
        config.approvedApps[index].isEnabled.toggle()
    }

    @discardableResult
    public func addMacApp(from url: URL) -> Bool {
        let bundle = Bundle(url: url)
        let bundleID = bundle?.bundleIdentifier
        let info = bundle?.infoDictionary
        let displayName = (info?["CFBundleDisplayName"] as? String)
            ?? (info?["CFBundleName"] as? String)
            ?? url.deletingPathExtension().lastPathComponent
        let executableName = (info?["CFBundleExecutable"] as? String)
            ?? url.deletingPathExtension().lastPathComponent

        guard !displayName.isEmpty else { return false }

        let sig = ProcessInspector.inspectBundleSignature(at: url)
        let requireSig = (sig?.isValid == true) && !(sig?.teamIdentifier ?? "").isEmpty

        if let existingIndex = config.approvedApps.firstIndex(where: {
            if let bundleID, let existingBundle = $0.bundleIdentifier {
                return existingBundle.caseInsensitiveCompare(bundleID) == .orderedSame
            }
            return $0.name.caseInsensitiveCompare(displayName) == .orderedSame
        }) {
            config.approvedApps[existingIndex].isEnabled = true
            if let sig, sig.isValid {
                config.approvedApps[existingIndex].teamIdentifier = sig.teamIdentifier
                config.approvedApps[existingIndex].signingIdentifier = sig.signingIdentifier
                config.approvedApps[existingIndex].requireValidSignature = requireSig
            }
            return true
        }

        let newApp = ApprovedApp(
            name: displayName,
            kind: .macApp,
            bundleIdentifier: bundleID,
            processNames: [executableName].filter { !$0.isEmpty },
            argumentPatterns: [],
            teamIdentifier: sig?.teamIdentifier,
            signingIdentifier: sig?.signingIdentifier,
            requireValidSignature: requireSig,
            isEnabled: true,
            isBuiltIn: false
        )
        config.approvedApps.append(newApp)
        return true
    }

    public func addCLITool(
        name: String,
        processName: String,
        argumentPattern: String,
        expiresAfter: TimeInterval? = nil
    ) {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanProc = processName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanArg = argumentPattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty, (!cleanProc.isEmpty || !cleanArg.isEmpty) else { return }

        let newTool = ApprovedApp(
            name: cleanName,
            kind: .cliTool,
            bundleIdentifier: nil,
            processNames: cleanProc.isEmpty ? [] : [cleanProc],
            argumentPatterns: cleanArg.isEmpty ? [] : [cleanArg],
            expiresAt: expiresAfter.map { Date().addingTimeInterval($0) },
            isEnabled: true,
            isBuiltIn: false
        )
        config.approvedApps.append(newTool)
    }

    public func removeApp(id: String) {
        config.approvedApps.removeAll { $0.id == id && !$0.isBuiltIn }
    }

    public func toggleBrowser(id: String) {
        guard let index = config.approvedBrowsers.firstIndex(where: { $0.id == id }) else { return }
        config.approvedBrowsers[index].isEnabled.toggle()
    }

    public func resetDefaultApps() {
        let customApps = config.approvedApps.filter { !$0.isBuiltIn }
        config.approvedApps = AppConfig.builtInApps + customApps
    }

    public func clearLogs() {
        logs.removeAll()
        defaults.removeObject(forKey: StorageKey.logs)
    }

    // MARK: - Private Helpers

    private func recordEvent(_ entry: ApprovalLogEntry) {
        logs.insert(entry, at: 0)
        if logs.count > 100 {
            logs.removeLast(logs.count - 100)
        }
        saveLogs()

        if entry.action == .approved && config.notificationsEnabled {
            sendNotification(for: entry)
        }
    }

    private func syncWatcher() {
        watcher?.update(config: config, isTrusted: isAccessibilityTrusted)
    }

    private func startTrustMonitoring() {
        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshAccessibilityStatus()
                self?.launchAtLogin = Self.readLaunchAtLoginStatus()
            }
        }

        trustPollTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.refreshAccessibilityStatus()
                if self.config.isEnabled,
                   let until = self.config.armedUntil,
                   until <= Date() {
                    self.config.isEnabled = false
                    self.config.armedUntil = nil
                }
            }
        }
    }

    private func requestNotificationPermission() {
        guard isRunningAsAppBundle else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func sendNotification(for entry: ApprovalLogEntry) {
        guard isRunningAsAppBundle else { return }
        let content = UNMutableNotificationContent()
        content.title = "DebugGate Approved"
        content.body = "Allowed remote debugging in \(entry.browserName) for \(entry.matchedApp)."
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: entry.id.uuidString,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    private static func readLaunchAtLoginStatus() -> Bool {
        SMAppService.mainApp.status == .enabled
    }

    private static func loadConfig(from defaults: UserDefaults) -> AppConfig {
        guard let data = defaults.data(forKey: StorageKey.config),
              let decoded = try? JSONDecoder().decode(AppConfig.self, from: data) else {
            return .defaultConfig
        }
        return decoded.mergingMissingPresets()
    }

    private func saveConfig() {
        if let data = try? JSONEncoder().encode(config) {
            defaults.set(data, forKey: StorageKey.config)
        }
    }

    private static func loadLogs(from defaults: UserDefaults) -> [ApprovalLogEntry] {
        guard let data = defaults.data(forKey: StorageKey.logs),
              let decoded = try? JSONDecoder().decode([ApprovalLogEntry].self, from: data) else {
            return []
        }
        return decoded
    }

    private func saveLogs() {
        if let data = try? JSONEncoder().encode(logs) {
            defaults.set(data, forKey: StorageKey.logs)
        }
    }
}
