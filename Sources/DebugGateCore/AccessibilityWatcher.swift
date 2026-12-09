import AppKit
import ApplicationServices
import Foundation

public struct DebounceTracker: Sendable {
    private var lastApprovedAt: [pid_t: Date] = [:]
    private var lastSkippedAt: [pid_t: Date] = [:]
    public let approvalCooldown: TimeInterval
    public let skipCooldown: TimeInterval

    public init(approvalCooldown: TimeInterval = 2.5, skipCooldown: TimeInterval = 15.0) {
        self.approvalCooldown = approvalCooldown
        self.skipCooldown = skipCooldown
    }

    public mutating func shouldApprove(pid: pid_t, now: Date = Date()) -> Bool {
        if let last = lastApprovedAt[pid], now.timeIntervalSince(last) < approvalCooldown {
            return false
        }
        lastApprovedAt[pid] = now
        return true
    }

    public mutating func shouldLogSkip(pid: pid_t, now: Date = Date()) -> Bool {
        if let last = lastSkippedAt[pid], now.timeIntervalSince(last) < skipCooldown {
            return false
        }
        lastSkippedAt[pid] = now
        return true
    }

    public mutating func prune(validPIDs: Set<pid_t>) {
        lastApprovedAt = lastApprovedAt.filter { validPIDs.contains($0.key) }
        lastSkippedAt = lastSkippedAt.filter { validPIDs.contains($0.key) }
    }
}

public final class AccessibilityWatcher: @unchecked Sendable {
    public typealias EventHandler = @Sendable (ApprovalLogEntry) -> Void

    public static let promptNeedle = "allow remote debugging?"

    private let queue = DispatchQueue(label: "com.debuggate.watcher", qos: .userInitiated)
    private var pollTimer: DispatchSourceTimer?
    private var observers: [pid_t: AXObserver] = [:]
    private var workspaceTokens: [NSObjectProtocol] = []

    private var config: AppConfig = .defaultConfig
    private var isTrusted: Bool = false
    private var debouncer = DebounceTracker()
    private let onEvent: EventHandler

    public init(onEvent: @escaping EventHandler) {
        self.onEvent = onEvent
    }

    deinit {
        stop()
    }

    // MARK: - Permission Helpers

    public static func isTrusted(prompt: Bool = false) -> Bool {
        let options = ["AXTrustedCheckOptionPrompt" as CFString: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    public static func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    // MARK: - Pure Dialog Matchers

    public static func matchesPromptText(_ text: String) -> Bool {
        text.range(of: promptNeedle, options: .caseInsensitive) != nil
    }

    public static func matchesAllowButtonTitle(_ title: String) -> Bool {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare("allow") == .orderedSame
    }

    /// Never descend into web page content (`AXWebArea`) so websites cannot spoof Chrome's native dialog.
    public static func shouldDescend(role: String?) -> Bool {
        role != "AXWebArea"
    }

    // MARK: - Lifecycle

    public func update(config: AppConfig, isTrusted: Bool) {
        queue.async { [weak self] in
            guard let self else { return }
            self.config = config
            self.isTrusted = isTrusted
            let shouldRun = isTrusted && config.isEnabled
            if shouldRun {
                self.startIfNeeded()
                self.scanAllEnabledBrowsers()
            } else {
                self.stopLocked()
            }
        }
    }

    public func stop() {
        queue.async { [weak self] in
            self?.stopLocked()
        }
    }

    private func startIfNeeded() {
        if pollTimer == nil {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 0.35, repeating: .milliseconds(500), leeway: .milliseconds(100))
            timer.setEventHandler { [weak self] in
                self?.scanAllEnabledBrowsers()
            }
            timer.resume()
            pollTimer = timer
        }

        if workspaceTokens.isEmpty {
            let center = NSWorkspace.shared.notificationCenter
            let launchToken = center.addObserver(
                forName: NSWorkspace.didLaunchApplicationNotification,
                object: nil,
                queue: nil
            ) { [weak self] _ in
                self?.queue.async { self?.syncObservers() }
            }
            let termToken = center.addObserver(
                forName: NSWorkspace.didTerminateApplicationNotification,
                object: nil,
                queue: nil
            ) { [weak self] _ in
                self?.queue.async { self?.syncObservers() }
            }
            workspaceTokens = [launchToken, termToken]
        }

        syncObservers()
    }

    private func stopLocked() {
        pollTimer?.cancel()
        pollTimer = nil

        let center = NSWorkspace.shared.notificationCenter
        for token in workspaceTokens {
            center.removeObserver(token)
        }
        workspaceTokens.removeAll()

        let existing = observers
        observers.removeAll()
        if !existing.isEmpty {
            DispatchQueue.main.async {
                for observer in existing.values {
                    CFRunLoopRemoveSource(
                        CFRunLoopGetMain(),
                        AXObserverGetRunLoopSource(observer),
                        .defaultMode
                    )
                }
            }
        }
    }

    // MARK: - Browser Observer Management

    private func enabledBrowsersMap() -> [String: ApprovedBrowser] {
        var map: [String: ApprovedBrowser] = [:]
        for browser in config.approvedBrowsers where browser.isEnabled {
            map[browser.bundleIdentifier.lowercased()] = browser
        }
        return map
    }

    private func runningEnabledBrowsers() -> [(pid: pid_t, browser: ApprovedBrowser)] {
        let enabledMap = enabledBrowsersMap()
        guard !enabledMap.isEmpty else { return [] }

        return NSWorkspace.shared.runningApplications.compactMap { app in
            guard let bundleID = app.bundleIdentifier?.lowercased(),
                  let browser = enabledMap[bundleID],
                  app.processIdentifier > 0 else {
                return nil
            }
            return (app.processIdentifier, browser)
        }
    }

    private func syncObservers() {
        let running = runningEnabledBrowsers()
        let activePIDs = Set(running.map(\.pid))
        debouncer.prune(validPIDs: activePIDs)

        let stalePIDs = observers.keys.filter { !activePIDs.contains($0) }
        var toRemove: [AXObserver] = []
        for pid in stalePIDs {
            if let obs = observers.removeValue(forKey: pid) {
                toRemove.append(obs)
            }
        }

        let newPIDs = running.map(\.pid).filter { observers[$0] == nil }
        let selfRef = Unmanaged.passUnretained(self).toOpaque()

        for pid in newPIDs {
            var observerRef: AXObserver?
            let err = AXObserverCreate(pid, axObserverCallback, &observerRef)
            guard err == .success, let observer = observerRef else { continue }

            let appElement = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(appElement, 0.5)

            let notifications: [String] = [
                kAXWindowCreatedNotification,
                kAXSheetCreatedNotification,
                kAXFocusedWindowChangedNotification,
            ]
            for notification in notifications {
                AXObserverAddNotification(observer, appElement, notification as CFString, selfRef)
            }

            observers[pid] = observer
            DispatchQueue.main.async {
                CFRunLoopAddSource(
                    CFRunLoopGetMain(),
                    AXObserverGetRunLoopSource(observer),
                    .defaultMode
                )
            }
        }

        if !toRemove.isEmpty {
            DispatchQueue.main.async {
                for observer in toRemove {
                    CFRunLoopRemoveSource(
                        CFRunLoopGetMain(),
                        AXObserverGetRunLoopSource(observer),
                        .defaultMode
                    )
                }
            }
        }
    }

    fileprivate func handleObserverNotification(pid: pid_t) {
        queue.async { [weak self] in
            guard let self, self.isTrusted, self.config.isEnabled else { return }
            guard let match = self.runningEnabledBrowsers().first(where: { $0.pid == pid }) else { return }
            self.inspectBrowser(pid: match.pid, browser: match.browser)
        }
    }

    // MARK: - AX Scanning & Approval

    private func scanAllEnabledBrowsers() {
        guard isTrusted, config.isEnabled else { return }
        for (pid, browser) in runningEnabledBrowsers() {
            inspectBrowser(pid: pid, browser: browser)
        }
    }

    private func inspectBrowser(pid: pid_t, browser: ApprovedBrowser) {
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.5)

        var candidates: [AXUIElement] = []
        if let windows = copyElementArray(appElement, attribute: kAXWindowsAttribute) {
            candidates.append(contentsOf: windows)
        }
        if let focused = copyElement(appElement, attribute: kAXFocusedWindowAttribute) {
            candidates.append(focused)
        }

        for window in candidates {
            // Check explicit AXSheets attached to the window first, then the window itself if dialog-like.
            if let sheets = copyElementArray(window, attribute: "AXSheets") {
                for sheet in sheets {
                    if let allowButton = findRemoteDebuggingAllowButton(in: sheet) {
                        handleMatchedDialog(allowButton: allowButton, pid: pid, browser: browser)
                        return
                    }
                }
            }

            let role = copyString(window, attribute: kAXRoleAttribute)
            let subrole = copyString(window, attribute: kAXSubroleAttribute)
            let isDialogWindow = role == "AXSheet"
                || subrole == "AXDialog"
                || subrole == "AXSystemDialog"
                || subrole == "AXSheet"

            if isDialogWindow {
                if let allowButton = findRemoteDebuggingAllowButton(in: window) {
                    handleMatchedDialog(allowButton: allowButton, pid: pid, browser: browser)
                    return
                }
            } else if let children = copyElementArray(window, attribute: kAXChildrenAttribute) {
                // Chromium Views modals are sometimes exposed as an AXSheet/AXDialog child of AXWindow.
                for child in children {
                    let childRole = copyString(child, attribute: kAXRoleAttribute)
                    let childSubrole = copyString(child, attribute: kAXSubroleAttribute)
                    if childRole == "AXSheet" || childSubrole == "AXDialog" || childSubrole == "AXSheet" {
                        if let allowButton = findRemoteDebuggingAllowButton(in: child) {
                            handleMatchedDialog(allowButton: allowButton, pid: pid, browser: browser)
                            return
                        }
                    }
                }
            }
        }
    }

    private func handleMatchedDialog(allowButton: AXUIElement, pid: pid_t, browser: ApprovedBrowser) {
        if let until = config.armedUntil, until <= Date() {
            return
        }

        let matchedName: String
        let detail: String?

        switch config.safetyMode {
        case .strict:
            guard let caller = ProcessInspector.findAuthorizedCaller(
                for: browser,
                browserPID: pid,
                approvedApps: config.approvedApps,
                requireActiveSocketPeer: config.requireActiveSocketPeer
            ) else {
                if debouncer.shouldLogSkip(pid: pid) {
                    let msg = config.requireActiveSocketPeer
                        ? "Blocked in Strict+ mode (no verified socket peer on DevToolsActivePort)"
                        : "Blocked in Strict mode (no verified approved app/process active)"
                    onEvent(
                        ApprovalLogEntry(
                            browserName: browser.name,
                            matchedApp: "None",
                            detail: msg,
                            action: .skippedNoApprovedApp
                        )
                    )
                }
                return
            }
            matchedName = caller.app.name
            detail = caller.reason

        case .anyApprovedBrowser:
            matchedName = "Any Approved Browser"
            detail = "Browser-only safety mode"
        }

        guard debouncer.shouldApprove(pid: pid) else { return }

        let result = AXUIElementPerformAction(allowButton, kAXPressAction as CFString)
        if result == .success {
            onEvent(
                ApprovalLogEntry(
                    browserName: browser.name,
                    matchedApp: matchedName,
                    detail: detail,
                    action: .approved
                )
            )
        }
    }

    private func findRemoteDebuggingAllowButton(in root: AXUIElement) -> AXUIElement? {
        var foundPrompt = false
        var allowButton: AXUIElement?
        var visited = 0
        var stack: [(element: AXUIElement, depth: Int)] = [(root, 0)]

        while let (element, depth) = stack.popLast(), visited < 300 {
            visited += 1
            let role = copyString(element, attribute: kAXRoleAttribute)
            if !Self.shouldDescend(role: role) {
                continue
            }

            if !foundPrompt {
                for attr in [kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute] {
                    if let text = copyString(element, attribute: attr), Self.matchesPromptText(text) {
                        foundPrompt = true
                        break
                    }
                }
            }

            if allowButton == nil && role == kAXButtonRole {
                let isEnabled = copyBool(element, attribute: kAXEnabledAttribute) ?? true
                if isEnabled {
                    let title = copyString(element, attribute: kAXTitleAttribute)
                        ?? copyString(element, attribute: kAXDescriptionAttribute)
                    if let title, Self.matchesAllowButtonTitle(title) {
                        allowButton = element
                    }
                }
            }

            if foundPrompt, let allowButton {
                return allowButton
            }

            if depth < 14, let children = copyElementArray(element, attribute: kAXChildrenAttribute) {
                for child in children.reversed() {
                    stack.append((child, depth + 1))
                }
            }
        }

        return foundPrompt ? allowButton : nil
    }

    // MARK: - AX Attribute Helpers

    private func copyString(_ element: AXUIElement, attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return value as? String
    }

    private func copyBool(_ element: AXUIElement, attribute: String) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return (value as? NSNumber)?.boolValue
    }

    private func copyElement(_ element: AXUIElement, attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let cfValue = value,
              CFGetTypeID(cfValue) == AXUIElementGetTypeID() else {
            return nil
        }
        return unsafeDowncast(cfValue, to: AXUIElement.self)
    }

    private func copyElementArray(_ element: AXUIElement, attribute: String) -> [AXUIElement]? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return value as? [AXUIElement]
    }
}

private func axObserverCallback(
    _ observer: AXObserver,
    _ element: AXUIElement,
    _ notification: CFString,
    _ refcon: UnsafeMutableRawPointer?
) {
    guard let refcon else { return }
    var pid: pid_t = 0
    guard AXUIElementGetPid(element, &pid) == .success, pid > 0 else { return }
    let watcher = Unmanaged<AccessibilityWatcher>.fromOpaque(refcon).takeUnretainedValue()
    watcher.handleObserverNotification(pid: pid)
}
