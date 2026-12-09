## Summary
<!-- Briefly describe what this PR changes and why. -->

## Related Issue
<!-- Link any related issue, e.g. Closes #12 -->

## Verification
- [ ] `swift build` passes with zero compiler warnings or errors
- [ ] `swift test` passes locally
- [ ] Tested on macOS (`version` / `arm64` or `x86_64`)

## Security Checklist (required if touching `AccessibilityWatcher`, `ProcessInspector`, or signing)
- [ ] Does not inspect or traverse `AXWebArea` web DOM content
- [ ] Does not weaken signature / Team ID / socket-peer checks or add implicit trust fallbacks
- [ ] Keeps zero third-party dependencies
