import Foundation

/// Controls when DebugGate auto-approves the browser's remote debugging prompt.
public enum SafetyMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case strict
    case anyApprovedBrowser

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .strict:
            return "Strict (Recommended)"
        case .anyApprovedBrowser:
            return "Any Approved Browser"
        }
    }

    public var shortLabel: String {
        switch self {
        case .strict:
            return "Strict"
        case .anyApprovedBrowser:
            return "Browser Only"
        }
    }

    public var summary: String {
        switch self {
        case .strict:
            return "Only click Allow when \"Allow remote debugging?\" appears AND an approved app or CLI tool is actively running or connected to the browser's debugging port."
        case .anyApprovedBrowser:
            return "Auto-approve \"Allow remote debugging?\" in any enabled browser regardless of which client requested it."
        }
    }
}

public enum ApprovedAppKind: String, Codable, Equatable, Hashable, Sendable {
    case macApp
    case cliTool

    public var badgeText: String {
        switch self {
        case .macApp: return "App"
        case .cliTool: return "CLI"
        }
    }
}

/// An application or CLI tool permitted to trigger remote-debugging approval in Strict mode.
public struct ApprovedApp: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: String
    public var name: String
    public var kind: ApprovedAppKind
    public var bundleIdentifier: String?
    public var processNames: [String]
    public var argumentPatterns: [String]
    public var isEnabled: Bool
    public var isBuiltIn: Bool

    public init(
        id: String = UUID().uuidString,
        name: String,
        kind: ApprovedAppKind,
        bundleIdentifier: String? = nil,
        processNames: [String] = [],
        argumentPatterns: [String] = [],
        isEnabled: Bool = true,
        isBuiltIn: Bool = false
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.bundleIdentifier = bundleIdentifier
        self.processNames = processNames
        self.argumentPatterns = argumentPatterns
        self.isEnabled = isEnabled
        self.isBuiltIn = isBuiltIn
    }

    public var subtitle: String {
        var parts: [String] = []
        if let bundleIdentifier, !bundleIdentifier.isEmpty {
            parts.append(bundleIdentifier)
        }
        if !processNames.isEmpty {
            parts.append("proc: \(processNames.joined(separator: ", "))")
        }
        if !argumentPatterns.isEmpty {
            parts.append("args: \(argumentPatterns.joined(separator: ", "))")
        }
        return parts.joined(separator: " • ")
    }
}

/// A Chromium-based browser whose remote debugging dialog DebugGate may monitor.
public struct ApprovedBrowser: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: String
    public var name: String
    public var bundleIdentifier: String
    public var processName: String
    public var userDataSubpath: String
    public var isEnabled: Bool

    public init(
        id: String,
        name: String,
        bundleIdentifier: String,
        processName: String,
        userDataSubpath: String,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.processName = processName
        self.userDataSubpath = userDataSubpath
        self.isEnabled = isEnabled
    }
}

public enum ApprovalAction: String, Codable, Equatable, Sendable {
    case approved
    case skippedNoApprovedApp

    public var label: String {
        switch self {
        case .approved:
            return "Allowed"
        case .skippedNoApprovedApp:
            return "Skipped"
        }
    }
}

public struct ApprovalLogEntry: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let browserName: String
    public let matchedApp: String
    public let detail: String?
    public let action: ApprovalAction

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        browserName: String,
        matchedApp: String,
        detail: String? = nil,
        action: ApprovalAction
    ) {
        self.id = id
        self.timestamp = timestamp
        self.browserName = browserName
        self.matchedApp = matchedApp
        self.detail = detail
        self.action = action
    }
}

public struct AppConfig: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var safetyMode: SafetyMode
    public var notificationsEnabled: Bool
    public var approvedApps: [ApprovedApp]
    public var approvedBrowsers: [ApprovedBrowser]

    public init(
        isEnabled: Bool = true,
        safetyMode: SafetyMode = .strict,
        notificationsEnabled: Bool = false,
        approvedApps: [ApprovedApp] = AppConfig.builtInApps,
        approvedBrowsers: [ApprovedBrowser] = AppConfig.builtInBrowsers
    ) {
        self.isEnabled = isEnabled
        self.safetyMode = safetyMode
        self.notificationsEnabled = notificationsEnabled
        self.approvedApps = approvedApps
        self.approvedBrowsers = approvedBrowsers
    }

    public static let builtInApps: [ApprovedApp] = [
        ApprovedApp(
            id: "builtin.antigravity",
            name: "Antigravity",
            kind: .macApp,
            bundleIdentifier: "com.google.antigravity",
            processNames: ["Antigravity", "agy"],
            argumentPatterns: [],
            isEnabled: true,
            isBuiltIn: true
        ),
        ApprovedApp(
            id: "builtin.cursor",
            name: "Cursor",
            kind: .macApp,
            bundleIdentifier: "com.todesktop.230313mzl4w4u92",
            processNames: ["Cursor"],
            argumentPatterns: [],
            isEnabled: true,
            isBuiltIn: true
        ),
        ApprovedApp(
            id: "builtin.claude-code",
            name: "Claude Code",
            kind: .cliTool,
            bundleIdentifier: nil,
            processNames: ["claude"],
            argumentPatterns: ["@anthropic-ai/claude-code", "claude-code"],
            isEnabled: true,
            isBuiltIn: true
        ),
        ApprovedApp(
            id: "builtin.chrome-devtools-mcp",
            name: "Chrome DevTools MCP",
            kind: .cliTool,
            bundleIdentifier: nil,
            processNames: ["chrome-devtools-mcp"],
            argumentPatterns: ["chrome-devtools-mcp"],
            isEnabled: true,
            isBuiltIn: true
        ),
        ApprovedApp(
            id: "builtin.vscode",
            name: "VS Code",
            kind: .macApp,
            bundleIdentifier: "com.microsoft.VSCode",
            processNames: ["Code"],
            argumentPatterns: [],
            isEnabled: true,
            isBuiltIn: true
        ),
    ]

    public static let builtInBrowsers: [ApprovedBrowser] = [
        ApprovedBrowser(
            id: "browser.chrome",
            name: "Google Chrome",
            bundleIdentifier: "com.google.Chrome",
            processName: "Google Chrome",
            userDataSubpath: "Google/Chrome",
            isEnabled: true
        ),
        ApprovedBrowser(
            id: "browser.chrome-canary",
            name: "Chrome Canary",
            bundleIdentifier: "com.google.Chrome.canary",
            processName: "Google Chrome Canary",
            userDataSubpath: "Google/Chrome Canary",
            isEnabled: true
        ),
        ApprovedBrowser(
            id: "browser.brave",
            name: "Brave",
            bundleIdentifier: "com.brave.Browser",
            processName: "Brave Browser",
            userDataSubpath: "BraveSoftware/Brave-Browser",
            isEnabled: true
        ),
        ApprovedBrowser(
            id: "browser.edge",
            name: "Microsoft Edge",
            bundleIdentifier: "com.microsoft.edgemac",
            processName: "Microsoft Edge",
            userDataSubpath: "Microsoft Edge",
            isEnabled: true
        ),
        ApprovedBrowser(
            id: "browser.arc",
            name: "Arc",
            bundleIdentifier: "company.thebrowser.Browser",
            processName: "Arc",
            userDataSubpath: "Arc/User Data",
            isEnabled: true
        ),
        ApprovedBrowser(
            id: "browser.chromium",
            name: "Chromium",
            bundleIdentifier: "org.chromium.Chromium",
            processName: "Chromium",
            userDataSubpath: "Chromium",
            isEnabled: true
        ),
    ]

    public static let defaultConfig = AppConfig()

    /// Preserves user toggles & custom entries while appending any newly added built-in presets.
    public func mergingMissingPresets() -> AppConfig {
        var copy = self
        let existingAppIDs = Set(copy.approvedApps.map(\.id))
        for preset in Self.builtInApps where !existingAppIDs.contains(preset.id) {
            copy.approvedApps.append(preset)
        }
        let existingBrowserIDs = Set(copy.approvedBrowsers.map(\.id))
        for browser in Self.builtInBrowsers where !existingBrowserIDs.contains(browser.id) {
            copy.approvedBrowsers.append(browser)
        }
        return copy
    }
}
