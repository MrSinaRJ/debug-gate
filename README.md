# DebugGate

[![CI](https://github.com/MrSinaRJ/debug-gate/actions/workflows/ci.yml/badge.svg)](https://github.com/MrSinaRJ/debug-gate/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/MrSinaRJ/debug-gate)](https://github.com/MrSinaRJ/debug-gate/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![macOS 13+](https://img.shields.io/badge/macOS-13%2B-informational)](https://github.com/MrSinaRJ/debug-gate/releases)

A lightweight macOS 13+ menu-bar app (`LSUIElement = true`, no Dock icon) that safely auto-approves Chromium's **"Allow remote debugging?"** dialog **only** when a user-approved application or CLI tool is active.

> **Why this exists & how it was built:**
> DebugGate started as a simple idea — wanting a safe way on macOS to stop manually clicking Chrome's `"Allow remote debugging?"` prompt every time an AI agent or DevTools client connects, without blindly leaving remote debugging wide open. Because nothing similar existed on macOS, I decided to build it from scratch.
>
> **Developed with [Google Antigravity](https://antigravity.google/) using Gemini 4 Neon:** Every line of Swift, the native Accessibility watcher, `libproc` / `lsof` caller verification, CoreGraphics icon generator, Universal2 DMG packaging script, unit tests, and GitHub Actions release pipeline was generated and verified in a single Antigravity session from the prompt below — with zero third-party dependencies.

## Features

- **Menu-Bar Status & Controls:** Live status icon (Active, Paused, Permission Needed), quick Enable/Pause toggle, **Timed Arming** (`15m`, `1h`, `4h`, `Always`), Launch at Login (`SMAppService.mainApp`), Recent Approvals log with Clear Log, and SwiftUI Settings window.
- **Per-App & Browser Allowlist:**
  - Built-in app presets: **Antigravity** (`Antigravity` / `agy`, Team ID verified), **Cursor** (Team ID verified), **Claude Code** (`claude`), **Chrome DevTools MCP** (`chrome-devtools-mcp`), **VS Code** (`Code`, Team ID verified).
  - Add any macOS `.app` via file picker (`NSOpenPanel`, automatically captures code-signing Team ID & signing identifier) or custom CLI process / argument patterns.
  - **Expiring Grants (TTL):** Set per-app expiration (`15m`, `1h`, `8h`, `24h`) on any built-in or custom allowlist entry.
  - Built-in browser presets: **Google Chrome**, **Chrome Canary**, **Brave**, **Microsoft Edge**, **Arc**, **Chromium**.
- **Two Safety Modes + Socket-Peer Strictness:**
  - **Strict (Recommended):** Only clicks **Allow** when the native browser dialog matches `"Allow remote debugging?"` **and** an enabled, unexpired approved app/CLI passes verification (`DevToolsActivePort` via `lsof`, `libproc`, and code-signature / Apple Team ID validation). Includes an optional **"Require active DevTools socket peer"** toggle to reject background running apps unless they hold an active TCP socket on `DevToolsActivePort`.
  - **Any Approved Browser:** Auto-approves `"Allow remote debugging?"` in enabled browsers regardless of the requesting client.
- **Optional macOS Notifications:** Local notification via `UNUserNotificationCenter` whenever an approval is clicked.

## Security Model

1. **No Web Content Inspection (`AXWebArea` Guard):** DebugGate stops accessibility tree traversal before entering `AXWebArea`, preventing malicious web pages from spoofing an HTML `"Allow"` button.
2. **Strict Dialog & Button Matching:** Requires both a non-web dialog/sheet containing `"Allow remote debugging?"` and an enabled `AXButton` titled `"Allow"`.
3. **Code-Signature Provenance & Caller Verification (Strict Mode):** Inspects the browser's `DevToolsActivePort` (or `--remote-debugging-port` flag) and local TCP peer PIDs via `/usr/sbin/lsof`, plus running user processes via `proc_listpids`, `proc_pidinfo`, `proc_pidpath`, and `KERN_PROCARGS2` (argument-bounded, never scanning environment variables), walking up to 4 parent ancestors (`ppid`). Signed macOS apps and binaries (such as Antigravity, Cursor, VS Code, and any `.app` added via the picker) are validated in user space via `Security.framework` (`SecCodeCopyGuestWithAttributes` + `SecCodeCheckValidity` + Team ID check), bounded before/after by `pbi_start_tvsec`/`pbi_start_tvusec` to mitigate PID-reuse races. *(Note: macOS restricts kernel `audit_token_t` peer binding across another app's loopback socket to privileged Endpoint Security / Network Extensions, so DebugGate pairs user-space code-signature validation with expiring TTLs and socket-peer-only mode.)*
4. **Expiring Grants & Timed Arming:** Arm DebugGate for `15m`, `1h`, or `4h` from the menu bar, or attach per-app expiration times in Settings so permissions automatically expire.
5. **Debounce & Timeouts:** Uses a 0.5s `AXUIElement` messaging timeout and per-browser approval debouncing (`2.5s` for approvals, `15s` for blocked-skip logs) to prevent double-clicks or UI stalls.

## Architecture & Implementation Details

| File | Responsibility |
| --- | --- |
| [`Package.swift`](Package.swift) | Swift 5.9+ package (`macOS 13+`) with `DebugGateCore`, `DebugGate`, and `DebugGateTests` targets — zero external dependencies |
| [`Sources/DebugGateCore/Models.swift`](Sources/DebugGateCore/Models.swift) | `SafetyMode`, `ApprovedApp` presets, `ApprovedBrowser` presets, `ApprovalLogEntry`, `AppConfig` |
| [`Sources/DebugGateCore/ProcessInspector.swift`](Sources/DebugGateCore/ProcessInspector.swift) | `DevToolsActivePort` / `--remote-debugging-port` parser, `lsof` TCP peer lookup, `libproc` + `KERN_PROCARGS2` process matching |
| [`Sources/DebugGateCore/AccessibilityWatcher.swift`](Sources/DebugGateCore/AccessibilityWatcher.swift) | `AXIsProcessTrustedWithOptions`, `AXObserver` + 500ms fallback scanner, `AXWebArea` isolation, `DebounceTracker` |
| [`Sources/DebugGateCore/AppStore.swift`](Sources/DebugGateCore/AppStore.swift) | `UserDefaults` JSON persistence, `SMAppService.mainApp` Launch at Login, Accessibility trust polling, notifications |
| [`Sources/DebugGateCore/MenuBarView.swift`](Sources/DebugGateCore/MenuBarView.swift) | Menu-bar popover UI, Accessibility onboarding banner, controls, and Recent Approvals log |
| [`Sources/DebugGateCore/SettingsView.swift`](Sources/DebugGateCore/SettingsView.swift) | SwiftUI Settings window (General, Approved Apps with `.app` picker + custom CLI sheet, Browsers) |
| [`Sources/DebugGate/DebugGateApp.swift`](Sources/DebugGate/DebugGateApp.swift) | `@main` `MenuBarExtra(.window)` entry point and `NSApp.setActivationPolicy(.accessory)` |
| [`Tests/DebugGateTests/DebugGateTests.swift`](Tests/DebugGateTests/DebugGateTests.swift) | XCTest suite covering presets, port parsing, `lsof` parsing, process matching, `AXWebArea` guard, and debouncing |
| [`scripts/generate-icon.swift`](scripts/generate-icon.swift) | Headless CoreGraphics + ImageIO iconset renderer (16px to 1024px) |
| [`scripts/build-release.sh`](scripts/build-release.sh) | Builds `x86_64` + `arm64`, merges via `lipo`, generates `Info.plist` + `.icns`, signs, and creates 3 DMGs + `SHA256SUMS.txt` |
| [`.github/workflows/release.yml`](.github/workflows/release.yml) | Automated `macos-26-intel` GitHub Release workflow triggered on `v*` tags |

## Installation (DMG)

Download the DMG matching your Mac from the [GitHub Releases](https://github.com/MrSinaRJ/debug-gate/releases) page:

- `DebugGate-<version>-universal.dmg` — Recommended (Apple Silicon + Intel)
- `DebugGate-<version>-arm64.dmg` — Apple Silicon only
- `DebugGate-<version>-x86_64.dmg` — Intel only

1. Open the `.dmg` and drag **DebugGate.app** into **Applications**.
2. If the release build is ad-hoc signed (not notarized), clear the Gatekeeper quarantine attribute before first launch:
   ```bash
   xattr -cr /Applications/DebugGate.app
   ```
3. Launch **DebugGate** from `/Applications`.
4. Click the menu-bar shield icon and choose **Open Accessibility Settings** to grant DebugGate access under **System Settings > Privacy & Security > Accessibility**.

## Building from Source

Requires macOS 13+ and Xcode / Swift 5.9+.

```bash
# Debug build & unit tests
swift build
swift test

# Build Universal2, arm64, and x86_64 DMGs + SHA256SUMS.txt
./scripts/build-release.sh 0.1.0
```

To sign with your own Developer ID certificate:

```bash
DEVELOPER_ID="Developer ID Application: Your Name (TEAMID)" ./scripts/build-release.sh 0.1.0
```

## Publishing a Release

Tagging `v*` triggers `.github/workflows/release.yml` on `macos-26-intel`, which builds all three DMGs plus `SHA256SUMS.txt` and attaches them to the GitHub Release:

```bash
git tag v0.1.0
git push origin v0.1.0
```

## The Prompt That Built DebugGate

<details open>
<summary>Original prompt given to Google Antigravity (Gemini 4 Neon)</summary>

````markdown
Build an open-source macOS menu-bar application in Swift (SwiftUI + AppKit, macOS 13+) named "DebugGate" that safely auto-approves Chrome's "Allow remote debugging?" dialog ONLY when a user-approved application or CLI tool is active.

### Core Requirements
1. **Menu-Bar App (LSUIElement = true, no Dock icon):**
   - Menu bar status icon (active, paused, or missing Accessibility permission indicator).
   - Quick toggle: Enable / Pause auto-approval.
   - Launch at Login toggle (`SMAppService.mainApp`).
   - Recent Approvals log (timestamp, browser name, matched approved app/process, action taken) with a "Clear Log" button.
   - "Settings..." window built in SwiftUI.

2. **Per-App & Browser Allowlist (Settings UI):**
   - **Approved Requesting Apps / Tools list** (persisted in UserDefaults / JSON):
     - Built-in presets (toggleable): Antigravity (`Antigravity` / `agy`), Cursor (`Cursor`), Claude Code (`claude`), Chrome DevTools MCP (`chrome-devtools-mcp`), VS Code (`Code`).
     - Ability to add any macOS `.app` via file picker (stores bundle ID + process name) or add a custom CLI process/argument pattern.
   - **Approved Browsers list** (toggleable): Google Chrome, Chrome Canary, Brave, Microsoft Edge, Arc, Chromium.
   - **Safety Mode toggle:**
     - "Strict (Recommended)": Only click Allow if the dialog matches Chrome's exact "Allow remote debugging?" prompt AND a user-approved app/process is actively running or holding a local connection to the browser's remote debugging port (inspect via `lsof` / `proc_listpids` against `DevToolsActivePort` or process list).
     - "Any Approved Browser": Auto-approve for enabled browsers regardless of caller.
   - Optional macOS notification when an approval is clicked.

3. **Accessibility Watcher (`AXUIElement`):**
   - Guided onboarding check for macOS Accessibility permission (`AXIsProcessTrustedWithOptions`) with a button that opens System Settings > Privacy & Security > Accessibility.
   - Lightweight observer/poller watching enabled browsers for a sheet/dialog containing "Allow remote debugging?" and an "Allow" button.
   - Debounce approvals (avoid double-clicking) and log every click with the matched approved app name.

4. **Universal Binary (`x86_64` + `arm64`) & DMG Build Scripts:**
   - Structure as a clean Swift Package (`Package.swift`) with an app bundle assembly script `scripts/build-release.sh` that works on BOTH Intel Macs (like a 2019 Intel i9 MBP) and Apple Silicon Macs:
     - Builds `x86_64-apple-macosx` and `arm64-apple-macosx` release binaries.
     - Merges them with `lipo -create` into a Universal2 binary inside `DebugGate.app`.
     - Generates `Info.plist`, app icon assets, and ad-hoc signs with `codesign --force --deep --sign -` (supporting optional `DEVELOPER_ID` env var for notarized builds).
     - Packages three DMGs in `dist/` using native `hdiutil` (with Applications symlink layout):
       - `DebugGate-<version>-universal.dmg` (Intel + Apple Silicon)
       - `DebugGate-<version>-arm64.dmg` (Apple Silicon)
       - `DebugGate-<version>-x86_64.dmg` (Intel)
     - Generates `dist/SHA256SUMS.txt`.

5. **Open-Source Repo & GitHub Release Automation:**
   - Add `LICENSE` (MIT), `.gitignore`, and a clean `README.md` (features, security model, how to install the DMG, Gatekeeper note for unsigned builds `xattr -cr /Applications/DebugGate.app`, and build-from-source steps).
   - Add `.github/workflows/release.yml` triggered on `v*` tags (`macos-15` runner) that runs `scripts/build-release.sh` and publishes all 3 DMGs + `SHA256SUMS.txt` to the GitHub Release page automatically.

### Verification Before Finishing
- Run `swift build` and verify zero compiler warnings or errors.
- Run `scripts/build-release.sh 0.1.0` locally and verify with `lipo -info` that the universal binary contains both `x86_64` and `arm64`, and verify the `.dmg` mounts cleanly.
````

</details>

## Contributing & Security

- Contributions and pull requests are welcome — see [CONTRIBUTING.md](CONTRIBUTING.md) and our [Code of Conduct](CODE_OF_CONDUCT.md).
- To report a security issue privately, see [SECURITY.md](SECURITY.md).

## License

MIT — see [LICENSE](LICENSE).
