import XCTest
@testable import DebugGateCore

final class DebugGateTests: XCTestCase {
    func testDefaultConfigPresetsAndCodableRoundTrip() throws {
        let config = AppConfig.defaultConfig
        XCTAssertEqual(config.safetyMode, .strict)
        XCTAssertEqual(config.approvedApps.count, 5)
        XCTAssertEqual(config.approvedBrowsers.count, 6)

        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(AppConfig.self, from: data)
        XCTAssertEqual(decoded, config)
    }

    func testParseDevToolsActivePort() {
        XCTAssertEqual(
            ProcessInspector.parseDevToolsActivePort(contents: "\n9222\n/devtools/browser/abc\n"),
            9222
        )
        XCTAssertNil(ProcessInspector.parseDevToolsActivePort(contents: "0\n/devtools/browser/abc\n"))
        XCTAssertNil(ProcessInspector.parseDevToolsActivePort(contents: "not-a-port\n"))
        XCTAssertNil(ProcessInspector.parseDevToolsActivePort(contents: "   \n  "))
    }

    func testParseRemoteDebuggingPortFromArgv() {
        XCTAssertEqual(
            ProcessInspector.parseRemoteDebuggingPort(from: ["Chrome", "--remote-debugging-port=9333"]),
            9333
        )
        XCTAssertEqual(
            ProcessInspector.parseRemoteDebuggingPort(from: ["Chrome", "--remote-debugging-port", "9444"]),
            9444
        )
        XCTAssertNil(ProcessInspector.parseRemoteDebuggingPort(from: ["Chrome", "--headless"]))
    }

    func testParseLsofPIDsExcludesBrowserAndDeduplicates() {
        let sample = """
        p100
        cGoogle Chrome
        p200
        cnode
        p200
        cnode
        p300
        cclaude
        """
        XCTAssertEqual(ProcessInspector.parseLsofPIDs(output: sample, excluding: 100), [200, 300])
    }

    func testProcessMatchingPresetsAndRejections() {
        let presets = AppConfig.builtInApps
        let antigravity = presets.first { $0.id == "builtin.antigravity" }!
        let cursor = presets.first { $0.id == "builtin.cursor" }!
        let claude = presets.first { $0.id == "builtin.claude-code" }!
        let mcp = presets.first { $0.id == "builtin.chrome-devtools-mcp" }!
        let vscode = presets.first { $0.id == "builtin.vscode" }!

        // Antigravity GUI + agy CLI
        XCTAssertTrue(ProcessInspector.matches(
            process: ProcessSnapshot(pid: 10, ppid: 1, bundleIdentifier: "com.google.antigravity", executableName: "Antigravity"),
            app: antigravity
        ))
        XCTAssertTrue(ProcessInspector.matches(
            process: ProcessSnapshot(pid: 11, ppid: 1, executableName: "agy", argv: ["/usr/local/bin/agy"]),
            app: antigravity
        ))
        // Unrelated binary containing "agy" as substring must NOT match
        XCTAssertFalse(ProcessInspector.matches(
            process: ProcessSnapshot(pid: 12, ppid: 1, executableName: "legacy", argv: ["legacy"]),
            app: antigravity
        ))

        // Cursor & VS Code
        XCTAssertTrue(ProcessInspector.matches(
            process: ProcessSnapshot(pid: 13, ppid: 1, bundleIdentifier: "com.todesktop.230313mzl4w4u92", executableName: "Cursor"),
            app: cursor
        ))
        XCTAssertTrue(ProcessInspector.matches(
            process: ProcessSnapshot(pid: 14, ppid: 1, bundleIdentifier: "com.microsoft.VSCode", executableName: "Code"),
            app: vscode
        ))
        // Unrelated Electron app must NOT match VS Code
        XCTAssertFalse(ProcessInspector.matches(
            process: ProcessSnapshot(pid: 15, ppid: 1, bundleIdentifier: "com.example.OtherApp", executableName: "Electron"),
            app: vscode
        ))

        // Claude Code & Chrome DevTools MCP via node argv
        XCTAssertTrue(ProcessInspector.matches(
            process: ProcessSnapshot(pid: 16, ppid: 1, executableName: "node", argv: ["node", "/opt/homebrew/bin/@anthropic-ai/claude-code"]),
            app: claude
        ))
        XCTAssertTrue(ProcessInspector.matches(
            process: ProcessSnapshot(pid: 17, ppid: 1, executableName: "node", argv: ["npx", "-y", "chrome-devtools-mcp@latest"]),
            app: mcp
        ))
    }

    func testAccessibilityDialogMatchersAndWebAreaGuard() {
        XCTAssertTrue(AccessibilityWatcher.matchesPromptText("Allow remote debugging?"))
        XCTAssertTrue(AccessibilityWatcher.matchesPromptText("Allow remote debugging? An external app is requesting access."))
        XCTAssertFalse(AccessibilityWatcher.matchesPromptText("Allow notifications?"))

        XCTAssertTrue(AccessibilityWatcher.matchesAllowButtonTitle("Allow"))
        XCTAssertTrue(AccessibilityWatcher.matchesAllowButtonTitle("  allow "))
        XCTAssertFalse(AccessibilityWatcher.matchesAllowButtonTitle("Allow Once"))
        XCTAssertFalse(AccessibilityWatcher.matchesAllowButtonTitle("Deny"))

        XCTAssertFalse(AccessibilityWatcher.shouldDescend(role: "AXWebArea"))
        XCTAssertTrue(AccessibilityWatcher.shouldDescend(role: "AXSheet"))
        XCTAssertTrue(AccessibilityWatcher.shouldDescend(role: "AXGroup"))
    }

    func testDebounceTrackerCooldowns() {
        var tracker = DebounceTracker(approvalCooldown: 2.5, skipCooldown: 15.0)
        let t0 = Date(timeIntervalSince1970: 1_000)

        XCTAssertTrue(tracker.shouldApprove(pid: 42, now: t0))
        XCTAssertFalse(tracker.shouldApprove(pid: 42, now: t0.addingTimeInterval(1.0)))
        XCTAssertTrue(tracker.shouldApprove(pid: 99, now: t0.addingTimeInterval(1.0)))
        XCTAssertTrue(tracker.shouldApprove(pid: 42, now: t0.addingTimeInterval(2.6)))

        XCTAssertTrue(tracker.shouldLogSkip(pid: 42, now: t0))
        XCTAssertFalse(tracker.shouldLogSkip(pid: 42, now: t0.addingTimeInterval(5.0)))
        XCTAssertTrue(tracker.shouldLogSkip(pid: 42, now: t0.addingTimeInterval(15.1)))
    }
}
