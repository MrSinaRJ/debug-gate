# Security Policy

## Supported Versions

| Version | Supported |
| --- | --- |
| `0.2.x` | Yes |
| `< 0.2.0` | No (please upgrade to `v0.2.0+`) |

## Reporting a Vulnerability

Please **do not** open a public GitHub issue for security vulnerabilities, bypasses, or UI spoofing findings.

Instead, report them privately via [GitHub Security Advisories](https://github.com/MrSinaRJ/debug-gate/security/advisories/new). Include:
- macOS version and architecture (`arm64` or `x86_64`)
- DebugGate version and safety mode configuration
- Reproduction steps or proof-of-concept details

## Threat Model & Known Scope

- **Webpage Spoofing:** `AccessibilityWatcher` halts traversal at `AXWebArea` so web content cannot mimic Chrome's native dialog.
- **Process Provenance (User Space):** Signed macOS apps and native CLIs are verified via `Security.framework` (`SecCodeCopyGuestWithAttributes`, `SecCodeCheckValidity`, Apple Team ID) with `pbi_start_tvsec` / `pbi_start_tvusec` checks before and after validation to mitigate PID reuse.
- **Platform Boundary:** Because DebugGate runs in user space without root or Endpoint Security entitlements, macOS does not expose kernel `audit_token_t` peer binding across another browser's loopback socket. Use **"Require active DevTools socket peer"** and **Timed Arming / Expiring Grants** when running high-sensitivity workflows.
