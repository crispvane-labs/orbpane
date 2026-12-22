# OrbPane Threat Model (OWASP / Microsoft SDL)

| Threat Surface | Mitigation |
| :--- | :--- |
| Typed secrets burned into the recording | `KeystrokePrivacyFilter` drops plain typing and all input while a secure field is active. |
| Keystroke HUD misuse / logging | Ephemeral in-memory 2.0 s display only; zero disk persistence; isolated behind `KeystrokeMonitorProtocol` (`Direct` vs `MAS`). |
| BYOK AI API key exposure | Stored exclusively in macOS Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`); masked in UI and never loaded back into the key field; HTTP redirects refused so audio and keys reach only the disclosed host; never written to `UserDefaults` or logs. |
| Unauthorized AI data sharing (Apple 5.1.2(i)) | Captions disabled by default; explicit opt-in disclosure modal required before first HTTPS transmission. |
| YouTube search / embeds | User-initiated only; ephemeral session, non-persistent web data store, `youtube-nocookie.com`, strict host and ID validation. |
| Arbitrary filesystem access | App Sandbox + `NSOpenPanel`/`NSSavePanel` + app-scoped Security-Scoped Bookmarks only. |
| Supply-chain & PII leakage | Zero external dependencies in core app; neutral Git identity; automated pre-release PII & secret audits. |
