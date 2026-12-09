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

        // Antigravity GUI + agy CLI (valid Google LLC Team ID)
        let googleSig = CodeSignatureInfo(isValid: true, signingIdentifier: "com.google.antigravity", teamIdentifier: "EQHXZ8M8AV")
        let agySig = CodeSignatureInfo(isValid: true, signingIdentifier: "cli", teamIdentifier: "EQHXZ8M8AV")
        XCTAssertTrue(ProcessInspector.matches(
            process: ProcessSnapshot(pid: 10, ppid: 1, bundleIdentifier: "com.google.antigravity", executableName: "Antigravity", codeSignature: googleSig),
            app: antigravity
        ))
        XCTAssertTrue(ProcessInspector.matches(
            process: ProcessSnapshot(pid: 11, ppid: 1, executableName: "agy", argv: ["/usr/local/bin/agy"], codeSignature: agySig),
            app: antigravity
        ))
        // Unrelated binary containing "agy" as substring must NOT match
        XCTAssertFalse(ProcessInspector.matches(
            process: ProcessSnapshot(pid: 12, ppid: 1, executableName: "legacy", argv: ["legacy"], codeSignature: agySig),
            app: antigravity
        ))

        // Cursor & VS Code (valid Team IDs)
        let cursorSig = CodeSignatureInfo(isValid: true, signingIdentifier: "com.todesktop.230313mzl4w4u92", teamIdentifier: "VDXQ22DGB9")
        let vscodeSig = CodeSignatureInfo(isValid: true, signingIdentifier: "com.microsoft.VSCode", teamIdentifier: "UBF8T346G9")
        XCTAssertTrue(ProcessInspector.matches(
            process: ProcessSnapshot(pid: 13, ppid: 1, bundleIdentifier: "com.todesktop.230313mzl4w4u92", executableName: "Cursor", codeSignature: cursorSig),
            app: cursor
        ))
        XCTAssertTrue(ProcessInspector.matches(
            process: ProcessSnapshot(pid: 14, ppid: 1, bundleIdentifier: "com.microsoft.VSCode", executableName: "Code", codeSignature: vscodeSig),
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

    func testCodeSignatureAndTeamIDVerification() {
        let strictApp = ApprovedApp(
            id: "test.signed",
            name: "Signed Tool",
            kind: .macApp,
            bundleIdentifier: "com.example.tool",
            processNames: ["Tool"],
            teamIdentifier: "TEAM123456",
            signingIdentifier: "com.example.tool",
            requireValidSignature: true
        )

        // Spoofed/unsigned process claiming the exact bundle ID & name must fail
        XCTAssertFalse(ProcessInspector.matches(
            process: ProcessSnapshot(pid: 100, ppid: 1, bundleIdentifier: "com.example.tool", executableName: "Tool", codeSignature: nil),
            app: strictApp
        ))
        XCTAssertFalse(ProcessInspector.matches(
            process: ProcessSnapshot(
                pid: 101, ppid: 1, bundleIdentifier: "com.example.tool", executableName: "Tool",
                codeSignature: CodeSignatureInfo(isValid: false, signingIdentifier: "com.example.tool", teamIdentifier: "TEAM123456")
            ),
            app: strictApp
        ))
        // Wrong Team ID must fail
        XCTAssertFalse(ProcessInspector.matches(
            process: ProcessSnapshot(
                pid: 102, ppid: 1, bundleIdentifier: "com.example.tool", executableName: "Tool",
                codeSignature: CodeSignatureInfo(isValid: true, signingIdentifier: "com.example.tool", teamIdentifier: "EVIL999999")
            ),
            app: strictApp
        ))
        // Wrong signing ID must fail
        XCTAssertFalse(ProcessInspector.matches(
            process: ProcessSnapshot(
                pid: 103, ppid: 1, bundleIdentifier: "com.example.tool", executableName: "Tool",
                codeSignature: CodeSignatureInfo(isValid: true, signingIdentifier: "com.evil.impostor", teamIdentifier: "TEAM123456")
            ),
            app: strictApp
        ))
        // Valid signature + matching Team ID + matching signing ID must succeed
        XCTAssertTrue(ProcessInspector.matches(
            process: ProcessSnapshot(
                pid: 104, ppid: 1, bundleIdentifier: "com.example.tool", executableName: "Tool",
                codeSignature: CodeSignatureInfo(isValid: true, signingIdentifier: "com.example.tool", teamIdentifier: "TEAM123456")
            ),
            app: strictApp
        ))
    }

    func testExpiringAllowlistEntry() {
        let now = Date(timeIntervalSince1970: 10_000)
        let activeTool = ApprovedApp(
            name: "Temp CLI",
            kind: .cliTool,
            processNames: ["playwright"],
            expiresAt: now.addingTimeInterval(600)
        )
        let expiredTool = ApprovedApp(
            name: "Expired CLI",
            kind: .cliTool,
            processNames: ["playwright"],
            expiresAt: now.addingTimeInterval(-1)
        )
        let snapshot = ProcessSnapshot(pid: 200, ppid: 1, executableName: "playwright")

        XCTAssertTrue(ProcessInspector.matches(process: snapshot, app: activeTool, now: now))
        XCTAssertFalse(ProcessInspector.matches(process: snapshot, app: expiredTool, now: now))
    }

    func testBackwardCompatibleV1ConfigDecodeAndPresetBackfill() throws {
        let v1JSON = """
        {
          "isEnabled": true,
          "safetyMode": "strict",
          "notificationsEnabled": false,
          "approvedApps": [
            {
              "id": "builtin.antigravity",
              "name": "Antigravity",
              "kind": "macApp",
              "bundleIdentifier": "com.google.antigravity",
              "processNames": ["Antigravity", "agy"],
              "argumentPatterns": [],
              "isEnabled": false,
              "isBuiltIn": true
            }
          ],
          "approvedBrowsers": []
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(AppConfig.self, from: v1JSON)
        XCTAssertFalse(decoded.requireActiveSocketPeer)
        XCTAssertNil(decoded.armedUntil)

        let merged = decoded.mergingMissingPresets()
        let antigravity = merged.approvedApps.first { $0.id == "builtin.antigravity" }!
        // Preserves user's toggle while backfilling Team ID & signature requirement
        XCTAssertFalse(antigravity.isEnabled)
        XCTAssertEqual(antigravity.teamIdentifier, "EQHXZ8M8AV")
        XCTAssertTrue(antigravity.requireValidSignature)
        XCTAssertEqual(merged.approvedApps.count, 5)
        XCTAssertEqual(merged.approvedBrowsers.count, 6)
    }

    func testInspectOwnProcessSignature() {
        let sig = ProcessInspector.inspectCodeSignature(pid: getpid())
        XCTAssertNotNil(sig)
    }

    @MainActor
    func testPermanentJSONLLogPersistenceAndMigration() throws {
        let suiteName = "DebugGateTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DebugGateLogTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let logURL = tempDir.appendingPathComponent("approval-log.jsonl")

        // Seed legacy UserDefaults log entry (newest-first)
        let legacyOlder = ApprovalLogEntry(
            timestamp: Date(timeIntervalSince1970: 1_000),
            browserName: "Google Chrome",
            matchedApp: "Antigravity",
            detail: "Legacy 1",
            action: .approved
        )
        let legacyNewer = ApprovalLogEntry(
            timestamp: Date(timeIntervalSince1970: 2_000),
            browserName: "Brave",
            matchedApp: "Cursor",
            detail: "Legacy 2",
            action: .approved
        )
        let legacyData = try JSONEncoder().encode([legacyNewer, legacyOlder])
        defaults.set(legacyData, forKey: "DebugGate.logs.v1")

        let store1 = AppStore(defaults: defaults, logFileURL: logURL, startWatcher: false)
        XCTAssertEqual(store1.logs.map(\.detail), ["Legacy 2", "Legacy 1"])
        XCTAssertNil(defaults.data(forKey: "DebugGate.logs.v1"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: logURL.path))

        // Append 120 new entries (>100 cap) and verify all 122 reload newest-first
        for i in 1...120 {
            store1.appendLog(
                ApprovalLogEntry(
                    timestamp: Date(timeIntervalSince1970: Double(3_000 + i)),
                    browserName: "Google Chrome",
                    matchedApp: "Client \(i)",
                    detail: "Detail \(i)",
                    action: i % 5 == 0 ? .skippedNoApprovedApp : .approved
                )
            )
        }
        XCTAssertEqual(store1.logs.count, 122)

        let store2 = AppStore(defaults: defaults, logFileURL: logURL, startWatcher: false)
        XCTAssertEqual(store2.logs.count, 122)
        XCTAssertEqual(store2.logs.first?.matchedApp, "Client 120")
        XCTAssertEqual(store2.logs.last?.detail, "Legacy 1")

        store2.clearLogs()
        XCTAssertTrue(store2.logs.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: logURL.path))
    }
}
