# Contributing to DebugGate

Contributions, bug reports, security hardening proposals, and pull requests are welcome!

## Development Requirements

- macOS 13+
- Xcode / Swift 5.9+ (tested with Swift 6.3 / Xcode 26)
- Zero third-party dependencies (use native Apple frameworks and macOS stdlib only)

## Local Setup & Verification

```bash
git clone https://github.com/MrSinaRJ/debug-gate.git
cd debug-gate

# Build with zero compiler warnings
swift build

# Run unit tests
swift test

# Optional: assemble Universal2, arm64, and x86_64 DMGs locally
./scripts/build-release.sh 0.2.0-dev
```

## Pull Request Guidelines

1. Fork the repository and create a topic branch from `main`.
2. Keep changes focused, minimal, and free of compiler warnings.
3. Add or update XCTest coverage in `Tests/DebugGateTests/` for any logic changes.
4. Never weaken `AXWebArea` isolation, signature/Team ID checks, or argument-bounded `KERN_PROCARGS2` parsing.
5. Open a PR targeting `main` using the PR template. All PRs must pass the **Build & Test** GitHub Actions check and maintainer review before merging.

## Reporting Bugs or Ideas

Please use our structured issue forms on the [Issues](https://github.com/MrSinaRJ/debug-gate/issues/new/choose) page so every report starts with clear reproduction and triage details. For security vulnerabilities, see [SECURITY.md](SECURITY.md).
