# OrbPane — macOS Shoestring Pre-Flight & Release Test Checklist

## Stage 1 — Pre-Flight Check ($0)

1. **Clean macOS User Account Test:**
   - Create a brand-new standard macOS user account (zero pre-existing `UserDefaults`, Keychain entries, or TCC permissions).
   - Launch the **Release** build of `OrbPane.app` (`arm64`).
   - Verify clean first-run permission prompts for **Screen & System Audio Recording**, **Microphone**, **Camera**, and (on Direct channel) **Input Monitoring**, plus graceful fallback notices when any permission is declined.
2. **App Sandbox & Entitlements Verification (Mac App Store Channel):**
   - Confirm `Config/OrbPane-MAS.entitlements` contains only required least-privilege keys (`app-sandbox`, `device.camera`, `device.audio-input`, `network.client`, `files.user-selected.read-write`, `files.bookmarks.app-scope`).
   - Verify **Sandbox = Yes** in Activity Monitor and zero `Console.app` sandbox denial logs.
3. **Apple Reviewer "Invisible Window" & Menu Bar Checks:**
   - Close the main window via red `X` → verify reopening via **Dock icon click** and **`Window` → `Show Main Window`**.
   - Verify alphabetized top-level menus after `OrbPane`: `Edit`, `File`, `Help`, `Settings`, `View`, `Window`.
   - Verify `About OrbPane` is under `OrbPane` (not `Help`), and every nested `Help` item opens only its own window.
4. **Automated XCTest Suite:**
   - Run `swift test` and confirm all `65/65` tests pass with `0` failures and `0` warnings.

## Stage 2 — TestFlight Beta ($0)

- Archive & upload signed `MAS-Release` build to **TestFlight for Mac** (human developer manually clicks Submit in App Store Connect).
- Pass Apple **Beta App Review** and invite volunteer Mac users (`r/macapps`, `r/AlphaAndBetaUsers`) to validate real-world displays, webcams, and BYOK caption providers.

## Stage 3 — Paid Independent Audit (~$100–$200)

- After volunteer fixes are locked, onboard **5 Mac testers on BetaTesting.com under private NDA** via the official **TestFlight link** to collect recorded UX walkthroughs and structured bug reports.
