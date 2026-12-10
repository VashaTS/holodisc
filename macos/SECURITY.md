# Security Policy

## Supported Versions

Security fixes are applied to the latest release on the default branch.

| Version | Supported |
| --- | --- |
| 2.x (latest) | Yes |
| < 2.0 | No |

## Reporting a Vulnerability

Please do **not** open public GitHub issues for security vulnerabilities.

1. Use **GitHub Security Advisories** ("Report a vulnerability" in the repository's **Security** tab) to submit a private report.
2. Include reproduction steps, affected macOS / Swift versions, and potential impact.
3. You can expect an acknowledgment within 72 hours and a coordinated remediation plan before public disclosure.

## Security & Privacy Architecture

HoloDisc is designed to work **100% offline** by default for designing, previewing, exporting `.iso` images, exporting Zoetrope decals, and burning BD-R discs.

### Why HoloDisc Is Unsandboxed
- Direct optical burning uses Apple's `IOKit` `SCSITask` MMC-5 interface (`Sources/CSCSIBurner`), which macOS App Sandbox blocks.
- HoloDisc only opens optical MMC-5 burner devices explicitly selected by the user and defaults to a safe in-memory **Virtual Dry-Run** drive when no physical burner is attached.

### Hardware Burn Safety Invariants
- Never initiates a physical write without explicit user confirmation in the Burn sheet.
- Verifies blank single-layer 25 GB BD-R media starting at LBA 0 with zero spare areas before writing.
- Enforces single-owner drive locking so concurrent probes cannot interrupt an active burn.

### Credentials & Optional AI Integrations
- **No Keychain ACL popups or proprietary vaults:** Optional API keys (Gemini, Vercel AI Gateway, Meshy) are read from standard environment variables or stored locally in `~/Library/Application Support/HoloDisc/credentials.json` with strict owner-only `0600` file permissions.
- **Zero subscription token access:** Local agent integrations (Antigravity, Codex, Claude) invoke each provider's official CLI headlessly; HoloDisc never reads, copies, or stores CLI OAuth tokens.
- **Isolated testing:** Set `HOLODISC_SUPPORT_DIR=/path/to/scratch` to isolate all state, caches, and credentials (used automatically by `./script/e2e.sh`).
- **Automated hygiene gate:** `./script/e2e.sh` checks every build to ensure zero private secret managers, hardcoded credentials, or Keychain ACL APIs enter the source tree.

### Release Integrity
- Official releases ship with `SHA256SUMS.txt`. Verify downloads with `shasum -a 256 --check SHA256SUMS.txt` before launching.
