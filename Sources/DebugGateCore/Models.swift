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
    public var teamIdentifier: String?
    public var signingIdentifier: String?
    public var requireValidSignature: Bool
    public var expiresAt: Date?
    public var isEnabled: Bool
    public var isBuiltIn: Bool

    public init(
        id: String = UUID().uuidString,
        name: String,
        kind: ApprovedAppKind,
        bundleIdentifier: String? = nil,
        processNames: [String] = [],
        argumentPatterns: [String] = [],
        teamIdentifier: String? = nil,
        signingIdentifier: String? = nil,
        requireValidSignature: Bool = false,
        expiresAt: Date? = nil,
        isEnabled: Bool = true,
        isBuiltIn: Bool = false
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.bundleIdentifier = bundleIdentifier
        self.processNames = processNames
        self.argumentPatterns = argumentPatterns
        self.teamIdentifier = teamIdentifier
        self.signingIdentifier = signingIdentifier
        self.requireValidSignature = requireValidSignature
        self.expiresAt = expiresAt
        self.isEnabled = isEnabled
        self.isBuiltIn = isBuiltIn
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        kind = try c.decode(ApprovedAppKind.self, forKey: .kind)
        bundleIdentifier = try c.decodeIfPresent(String.self, forKey: .bundleIdentifier)
        processNames = try c.decodeIfPresent([String].self, forKey: .processNames) ?? []
        argumentPatterns = try c.decodeIfPresent([String].self, forKey: .argumentPatterns) ?? []
        teamIdentifier = try c.decodeIfPresent(String.self, forKey: .teamIdentifier)
        signingIdentifier = try c.decodeIfPresent(String.self, forKey: .signingIdentifier)
        requireValidSignature = try c.decodeIfPresent(Bool.self, forKey: .requireValidSignature) ?? false
        expiresAt = try c.decodeIfPresent(Date.self, forKey: .expiresAt)
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        isBuiltIn = try c.decodeIfPresent(Bool.self, forKey: .isBuiltIn) ?? false
    }

    public func isExpired(at now: Date = Date()) -> Bool {
        expiresAt.map { $0 <= now } ?? false
    }

    public var subtitle: String {
        var parts: [String] = []
        if let bundleIdentifier, !bundleIdentifier.isEmpty {
            parts.append(bundleIdentifier)
        }
        if let teamIdentifier, !teamIdentifier.isEmpty {
            parts.append("team: \(teamIdentifier)")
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
    public var requireActiveSocketPeer: Bool
    public var armedUntil: Date?
    public var notificationsEnabled: Bool
    public var approvedApps: [ApprovedApp]
    public var approvedBrowsers: [ApprovedBrowser]

    public init(
        isEnabled: Bool = true,
        safetyMode: SafetyMode = .strict,
        requireActiveSocketPeer: Bool = false,
        armedUntil: Date? = nil,
        notificationsEnabled: Bool = false,
        approvedApps: [ApprovedApp] = AppConfig.builtInApps,
        approvedBrowsers: [ApprovedBrowser] = AppConfig.builtInBrowsers
    ) {
        self.isEnabled = isEnabled
        self.safetyMode = safetyMode
        self.requireActiveSocketPeer = requireActiveSocketPeer
        self.armedUntil = armedUntil
        self.notificationsEnabled = notificationsEnabled
        self.approvedApps = approvedApps
        self.approvedBrowsers = approvedBrowsers
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        safetyMode = try c.decodeIfPresent(SafetyMode.self, forKey: .safetyMode) ?? .strict
        requireActiveSocketPeer = try c.decodeIfPresent(Bool.self, forKey: .requireActiveSocketPeer) ?? false
        armedUntil = try c.decodeIfPresent(Date.self, forKey: .armedUntil)
        notificationsEnabled = try c.decodeIfPresent(Bool.self, forKey: .notificationsEnabled) ?? false
        approvedApps = try c.decodeIfPresent([ApprovedApp].self, forKey: .approvedApps) ?? Self.builtInApps
        approvedBrowsers = try c.decodeIfPresent([ApprovedBrowser].self, forKey: .approvedBrowsers) ?? Self.builtInBrowsers
    }

    public static let builtInApps: [ApprovedApp] = [
        ApprovedApp(
            id: "builtin.antigravity",
            name: "Antigravity",
            kind: .macApp,
            bundleIdentifier: "com.google.antigravity",
            processNames: ["Antigravity", "agy"],
            argumentPatterns: [],
            teamIdentifier: "EQHXZ8M8AV",
            signingIdentifier: nil,
            requireValidSignature: true,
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
            teamIdentifier: "VDXQ22DGB9",
            signingIdentifier: nil,
            requireValidSignature: true,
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
            teamIdentifier: nil,
            signingIdentifier: nil,
            requireValidSignature: false,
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
            teamIdentifier: nil,
            signingIdentifier: nil,
            requireValidSignature: false,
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
            teamIdentifier: "UBF8T346G9",
            signingIdentifier: nil,
            requireValidSignature: true,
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

    /// Preserves user toggles & custom entries while appending new presets and backfilling signing metadata on built-ins.
    public func mergingMissingPresets() -> AppConfig {
        var copy = self
        let builtInByID = Dictionary(uniqueKeysWithValues: Self.builtInApps.map { ($0.id, $0) })
        for idx in copy.approvedApps.indices {
            let app = copy.approvedApps[idx]
            if app.isBuiltIn, app.teamIdentifier == nil, let preset = builtInByID[app.id], preset.teamIdentifier != nil {
                copy.approvedApps[idx].teamIdentifier = preset.teamIdentifier
                copy.approvedApps[idx].requireValidSignature = preset.requireValidSignature
            }
        }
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
