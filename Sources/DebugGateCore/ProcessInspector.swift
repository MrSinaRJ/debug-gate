import AppKit
import Darwin
import Foundation
import Security

public struct CodeSignatureInfo: Equatable, Sendable {
    public let isValid: Bool
    public let signingIdentifier: String?
    public let teamIdentifier: String?

    public init(isValid: Bool, signingIdentifier: String? = nil, teamIdentifier: String? = nil) {
        self.isValid = isValid
        self.signingIdentifier = signingIdentifier
        self.teamIdentifier = teamIdentifier
    }
}

public struct ProcessSnapshot: Equatable, Sendable {
    public let pid: pid_t
    public let ppid: pid_t
    public let bundleIdentifier: String?
    public let executableName: String
    public let argv: [String]
    public let commandLine: String
    public let codeSignature: CodeSignatureInfo?
    public let startTime: UInt64?

    public init(
        pid: pid_t,
        ppid: pid_t,
        bundleIdentifier: String? = nil,
        executableName: String,
        argv: [String] = [],
        commandLine: String? = nil,
        codeSignature: CodeSignatureInfo? = nil,
        startTime: UInt64? = nil
    ) {
        self.pid = pid
        self.ppid = ppid
        self.bundleIdentifier = bundleIdentifier
        self.executableName = executableName
        self.argv = argv
        self.commandLine = commandLine ?? argv.joined(separator: " ")
        self.codeSignature = codeSignature
        self.startTime = startTime
    }

    func withCodeSignature(_ signature: CodeSignatureInfo?) -> ProcessSnapshot {
        ProcessSnapshot(
            pid: pid,
            ppid: ppid,
            bundleIdentifier: bundleIdentifier,
            executableName: executableName,
            argv: argv,
            commandLine: commandLine,
            codeSignature: signature,
            startTime: startTime
        )
    }
}

public struct CallerMatch: Equatable, Sendable {
    public let app: ApprovedApp
    public let reason: String

    public init(app: ApprovedApp, reason: String) {
        self.app = app
        self.reason = reason
    }
}

public enum ProcessInspector {
    /// Parses Chrome's `DevToolsActivePort` file where line 1 is the TCP port.
    public static func parseDevToolsActivePort(contents: String) -> UInt16? {
        for rawLine in contents.split(whereSeparator: \.isNewline) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            guard let port = UInt16(trimmed), port > 0 else { return nil }
            return port
        }
        return nil
    }

    /// Parses `--remote-debugging-port=9222` or `--remote-debugging-port 9222` from argv.
    public static func parseRemoteDebuggingPort(from argv: [String]) -> UInt16? {
        let prefix = "--remote-debugging-port="
        for (index, arg) in argv.enumerated() {
            if arg.hasPrefix(prefix) {
                let raw = String(arg.dropFirst(prefix.count))
                if let port = UInt16(raw), port > 0 { return port }
            } else if arg == "--remote-debugging-port", index + 1 < argv.count {
                if let port = UInt16(argv[index + 1]), port > 0 { return port }
            }
        }
        return nil
    }

    /// Extracts unique PIDs from `lsof -nP -iTCP:<port> -F pc` output, excluding `excludePID`.
    public static func parseLsofPIDs(output: String, excluding excludePID: pid_t) -> [pid_t] {
        var seen = Set<pid_t>()
        var result: [pid_t] = []
        for line in output.split(whereSeparator: \.isNewline) {
            guard line.first == "p" else { continue }
            guard let pid = pid_t(line.dropFirst()), pid > 0, pid != excludePID else { continue }
            if seen.insert(pid).inserted {
                result.append(pid)
            }
        }
        return result
    }

    public static func matchesIdentity(process: ProcessSnapshot, app: ApprovedApp) -> Bool {
        if let targetBundle = app.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
           !targetBundle.isEmpty,
           let procBundle = process.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
           procBundle.caseInsensitiveCompare(targetBundle) == .orderedSame {
            return true
        }

        let argv0Name = process.argv.first.map { URL(fileURLWithPath: $0).lastPathComponent }
        for candidate in app.processNames {
            let target = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !target.isEmpty else { continue }
            if process.executableName.caseInsensitiveCompare(target) == .orderedSame {
                return true
            }
            if let argv0Name, argv0Name.caseInsensitiveCompare(target) == .orderedSame {
                return true
            }
        }

        if !process.commandLine.isEmpty {
            for pattern in app.argumentPatterns {
                let target = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !target.isEmpty else { continue }
                if process.commandLine.range(of: target, options: .caseInsensitive) != nil {
                    return true
                }
            }
        }

        return false
    }

    public static func matches(process: ProcessSnapshot, app: ApprovedApp, now: Date = Date()) -> Bool {
        guard !app.isExpired(at: now) else { return false }
        guard matchesIdentity(process: process, app: app) else { return false }

        let expectedTeam = app.teamIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines)
        let expectedSignID = app.signingIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines)
        let needsSignature = app.requireValidSignature
            || !(expectedTeam ?? "").isEmpty
            || !(expectedSignID ?? "").isEmpty

        guard needsSignature else { return true }

        guard let sig = process.codeSignature, sig.isValid else {
            return false
        }
        if let expectedTeam, !expectedTeam.isEmpty {
            guard let actualTeam = sig.teamIdentifier,
                  actualTeam.caseInsensitiveCompare(expectedTeam) == .orderedSame else {
                return false
            }
        }
        if let expectedSignID, !expectedSignID.isEmpty {
            guard let actualSignID = sig.signingIdentifier,
                  actualSignID.caseInsensitiveCompare(expectedSignID) == .orderedSame else {
                return false
            }
        }
        return true
    }

    public static func inspectCodeSignature(pid: pid_t, expectedStartTime: UInt64? = nil) -> CodeSignatureInfo? {
        guard let initialStart = readProcessStartTime(pid: pid) else { return nil }
        if let expectedStartTime, initialStart != expectedStartTime {
            return nil
        }

        var code: SecCode?
        let attrs: NSDictionary = [kSecGuestAttributePid as String: NSNumber(value: pid)]
        guard SecCodeCopyGuestWithAttributes(nil, attrs, [], &code) == errSecSuccess,
              let code else {
            return nil
        }

        let isValid = SecCodeCheckValidity(code, [], nil) == errSecSuccess

        var staticCode: SecStaticCode?
        var signingIdentifier: String?
        var teamIdentifier: String?
        if SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode {
            (signingIdentifier, teamIdentifier) = copySigningMetadata(for: staticCode)
        }

        // Guard against PID reuse during validation by confirming process start time is unchanged.
        guard let finalStart = readProcessStartTime(pid: pid), finalStart == initialStart else {
            return nil
        }

        return CodeSignatureInfo(
            isValid: isValid,
            signingIdentifier: signingIdentifier,
            teamIdentifier: teamIdentifier
        )
    }

    public static func inspectBundleSignature(at url: URL) -> CodeSignatureInfo? {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &staticCode) == errSecSuccess,
              let staticCode else {
            return nil
        }
        let isValid = SecStaticCodeCheckValidity(staticCode, [], nil) == errSecSuccess
        let (signingIdentifier, teamIdentifier) = copySigningMetadata(for: staticCode)
        return CodeSignatureInfo(
            isValid: isValid,
            signingIdentifier: signingIdentifier,
            teamIdentifier: teamIdentifier
        )
    }

    private static func copySigningMetadata(for staticCode: SecStaticCode) -> (String?, String?) {
        var infoRef: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(staticCode, flags, &infoRef) == errSecSuccess,
              let dict = infoRef as? [String: Any] else {
            return (nil, nil)
        }
        let signingID = dict[kSecCodeInfoIdentifier as String] as? String
        let teamID = dict[kSecCodeInfoTeamIdentifier as String] as? String
        return (signingID, teamID)
    }

    private static func readProcessStartTime(pid: pid_t) -> UInt64? {
        var bsdInfo = proc_bsdinfo()
        let bsdSize = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsdInfo, bsdSize) == bsdSize else {
            return nil
        }
        return UInt64(bsdInfo.pbi_start_tvsec) &* 1_000_000 &+ UInt64(bsdInfo.pbi_start_tvusec)
    }

    public static func readDevToolsPort(for browser: ApprovedBrowser, browserPID: pid_t) -> UInt16? {
        let appSupport = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)
            .appendingPathComponent(browser.userDataSubpath, isDirectory: true)
            .appendingPathComponent("DevToolsActivePort", isDirectory: false)

        if let contents = try? String(contentsOf: appSupport, encoding: .utf8),
           let port = parseDevToolsActivePort(contents: contents) {
            return port
        }

        let browserArgs = readProcessArguments(pid: browserPID)
        return parseRemoteDebuggingPort(from: browserArgs)
    }

    public static func findAuthorizedCaller(
        for browser: ApprovedBrowser,
        browserPID: pid_t,
        approvedApps: [ApprovedApp],
        requireActiveSocketPeer: Bool = false,
        now: Date = Date()
    ) -> CallerMatch? {
        let enabledApps = approvedApps.filter { $0.isEnabled && !$0.isExpired(at: now) }
        guard !enabledApps.isEmpty else { return nil }

        let workspaceApps = runningWorkspaceSnapshots()
        let workspaceByPID = Dictionary(uniqueKeysWithValues: workspaceApps.map { ($0.pid, $0) })
        let processes = listUserProcesses(bundleIDsByPID: workspaceByPID.mapValues { $0.bundleIdentifier })
        let processByPID = Dictionary(uniqueKeysWithValues: processes.map { ($0.pid, $0) })
        var signatureCache: [pid_t: CodeSignatureInfo?] = [:]

        // 1. Prefer processes holding an active TCP socket on the browser's DevTools port.
        if let port = readDevToolsPort(for: browser, browserPID: browserPID) {
            let peerPIDs = connectedPeerPIDs(port: port, excluding: browserPID)
            for peerPID in peerPIDs {
                if let matched = matchWithAncestors(
                    startPID: peerPID,
                    processByPID: processByPID,
                    workspaceByPID: workspaceByPID,
                    enabledApps: enabledApps,
                    signatureCache: &signatureCache,
                    now: now
                ) {
                    let sigTag = formatSignatureTag(matched.snapshot.codeSignature, app: matched.app)
                    return CallerMatch(app: matched.app, reason: "\(sigTag)port \(port) (pid \(peerPID))")
                }
            }
        }

        if requireActiveSocketPeer {
            return nil
        }

        // 2. Fallback: check running approved GUI apps and CLI processes owned by the user.
        for wsApp in workspaceApps {
            if let matched = matchSnapshot(wsApp, against: enabledApps, signatureCache: &signatureCache, now: now) {
                let sigTag = formatSignatureTag(matched.snapshot.codeSignature, app: matched.app)
                return CallerMatch(app: matched.app, reason: "\(sigTag)active app (pid \(wsApp.pid))")
            }
        }

        for proc in processes {
            if let matched = matchSnapshot(proc, against: enabledApps, signatureCache: &signatureCache, now: now) {
                let sigTag = formatSignatureTag(matched.snapshot.codeSignature, app: matched.app)
                return CallerMatch(app: matched.app, reason: "\(sigTag)active process (pid \(proc.pid))")
            }
        }

        return nil
    }

    private static func formatSignatureTag(_ sig: CodeSignatureInfo?, app: ApprovedApp) -> String {
        if let team = sig?.teamIdentifier, sig?.isValid == true {
            return "Verified team \(team) • "
        }
        if app.requireValidSignature, sig?.isValid == true {
            return "Verified signature • "
        }
        return ""
    }

    private static func matchWithAncestors(
        startPID: pid_t,
        processByPID: [pid_t: ProcessSnapshot],
        workspaceByPID: [pid_t: ProcessSnapshot],
        enabledApps: [ApprovedApp],
        signatureCache: inout [pid_t: CodeSignatureInfo?],
        now: Date
    ) -> (app: ApprovedApp, snapshot: ProcessSnapshot)? {
        var currentPID = startPID
        var visited = Set<pid_t>()

        for _ in 0..<5 {
            guard currentPID > 1, visited.insert(currentPID).inserted else { break }

            if let snapshot = processByPID[currentPID] ?? workspaceByPID[currentPID],
               let matched = matchSnapshot(snapshot, against: enabledApps, signatureCache: &signatureCache, now: now) {
                return matched
            }

            guard let nextPPID = processByPID[currentPID]?.ppid, nextPPID > 1 else { break }
            currentPID = nextPPID
        }
        return nil
    }

    private static func matchSnapshot(
        _ snapshot: ProcessSnapshot,
        against enabledApps: [ApprovedApp],
        signatureCache: inout [pid_t: CodeSignatureInfo?],
        now: Date
    ) -> (app: ApprovedApp, snapshot: ProcessSnapshot)? {
        let candidates = enabledApps.filter { matchesIdentity(process: snapshot, app: $0) }
        guard !candidates.isEmpty else { return nil }

        let sig: CodeSignatureInfo?
        if let cached = signatureCache[snapshot.pid] {
            sig = cached
        } else {
            let loaded = inspectCodeSignature(pid: snapshot.pid, expectedStartTime: snapshot.startTime)
            signatureCache[snapshot.pid] = loaded
            sig = loaded
        }

        let enriched = snapshot.withCodeSignature(sig)
        guard let matchedApp = candidates.first(where: { matches(process: enriched, app: $0, now: now) }) else {
            return nil
        }
        return (matchedApp, enriched)
    }

    private static func runningWorkspaceSnapshots() -> [ProcessSnapshot] {
        let selfPID = getpid()
        return NSWorkspace.shared.runningApplications.compactMap { app in
            let pid = app.processIdentifier
            guard pid > 0, pid != selfPID else { return nil }
            let name = app.executableURL?.lastPathComponent ?? app.localizedName ?? ""
            return ProcessSnapshot(
                pid: pid,
                ppid: 0,
                bundleIdentifier: app.bundleIdentifier,
                executableName: name,
                argv: []
            )
        }
    }

    public static func listUserProcesses(bundleIDsByPID: [pid_t: String?] = [:]) -> [ProcessSnapshot] {
        let initialBytes = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard initialBytes > 0 else { return [] }

        let capacity = Int(initialBytes) / MemoryLayout<pid_t>.stride + 64
        var pids = [pid_t](repeating: 0, count: capacity)
        let filledBytes = pids.withUnsafeMutableBytes { buf in
            proc_listpids(UInt32(PROC_ALL_PIDS), 0, buf.baseAddress, Int32(buf.count))
        }
        guard filledBytes > 0 else { return [] }

        let count = Int(filledBytes) / MemoryLayout<pid_t>.stride
        let currentUID = getuid()
        let selfPID = getpid()

        var results: [ProcessSnapshot] = []
        results.reserveCapacity(count)

        for pid in pids.prefix(count) where pid > 0 && pid != selfPID {
            var bsdInfo = proc_bsdinfo()
            let bsdSize = Int32(MemoryLayout<proc_bsdinfo>.size)
            let readSize = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsdInfo, bsdSize)
            guard readSize == bsdSize, bsdInfo.pbi_uid == currentUID else { continue }

            let execPath = readProcessPath(pid: pid)
            let argv = readProcessArguments(pid: pid)
            let execName: String
            if let execPath, !execPath.isEmpty {
                execName = URL(fileURLWithPath: execPath).lastPathComponent
            } else if let argv0 = argv.first, !argv0.isEmpty {
                execName = URL(fileURLWithPath: argv0).lastPathComponent
            } else {
                execName = withUnsafePointer(to: bsdInfo.pbi_comm) { ptr in
                    ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN)) {
                        String(cString: $0)
                    }
                }
            }

            let bundleID = bundleIDsByPID[pid] ?? nil
            let startTime = UInt64(bsdInfo.pbi_start_tvsec) &* 1_000_000 &+ UInt64(bsdInfo.pbi_start_tvusec)
            results.append(
                ProcessSnapshot(
                    pid: pid,
                    ppid: pid_t(bsdInfo.pbi_ppid),
                    bundleIdentifier: bundleID,
                    executableName: execName,
                    argv: argv,
                    startTime: startTime
                )
            )
        }

        return results
    }

    private static func readProcessPath(pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }

    private static func readProcessArguments(pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size: size_t = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else {
            return []
        }

        var data = Data(count: size)
        let ok = data.withUnsafeMutableBytes { buf in
            sysctl(&mib, 3, buf.baseAddress, &size, nil, 0) == 0
        }
        guard ok, size > MemoryLayout<Int32>.size else { return [] }
        data.count = size

        return data.withUnsafeBytes { rawBuf -> [String] in
            guard let base = rawBuf.baseAddress else { return [] }
            let argc = Int(base.assumingMemoryBound(to: Int32.self).pointee)
            guard argc > 0, argc <= 512 else { return [] }

            let bytes = rawBuf.bindMemory(to: UInt8.self)
            var index = MemoryLayout<Int32>.size

            // Skip exec_path and trailing NUL padding before argv[0].
            while index < bytes.count && bytes[index] != 0 { index += 1 }
            while index < bytes.count && bytes[index] == 0 { index += 1 }

            var args: [String] = []
            args.reserveCapacity(min(argc, 32))

            // Stop strictly after `argc` arguments so environment variables are never scanned.
            for _ in 0..<argc {
                guard index < bytes.count else { break }
                let start = index
                while index < bytes.count && bytes[index] != 0 { index += 1 }
                let slice = bytes[start..<index]
                args.append(String(decoding: slice, as: UTF8.self))
                while index < bytes.count && bytes[index] == 0 { index += 1 }
            }

            return args
        }
    }

    public static func connectedPeerPIDs(port: UInt16, excluding browserPID: pid_t) -> [pid_t] {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        task.arguments = ["-nP", "-iTCP:\(port)", "-F", "pc"]

        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice

        do {
            try task.run()
        } catch {
            return []
        }

        let deadline = Date().addingTimeInterval(1.5)
        while task.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        if task.isRunning {
            task.terminate()
            return []
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let output = String(data: data, encoding: .utf8) ?? ""
        return parseLsofPIDs(output: output, excluding: browserPID)
    }
}
