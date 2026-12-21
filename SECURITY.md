# Security Policy — OrbPane

## Supported Versions

Security fixes are delivered for the latest minor release of OrbPane on macOS (`arm64`).

## Reporting a Vulnerability (EU CRA 24h / 72h Readiness)

Please report security issues privately via https://crispvanelabs.com/orbpane/support or via Private Vulnerability Reporting on the repository. Do not open public issues for unpatched security vulnerabilities.

## Security Design Invariants

- Least-privilege macOS entitlements and App Sandbox support (`OrbPane-MAS`).
- Zero plaintext API key storage (macOS Keychain only).
- Zero persistent keystroke logging (2-second in-memory visual HUD only).
- Zero telemetry, zero remote executable code.
