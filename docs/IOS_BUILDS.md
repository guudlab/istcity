# iOS builds (unsigned, for sideloading)

GitHub Actions builds an **unsigned** `.ipa` on a macOS runner (`.github/workflows/ios-build.yml`).
No Mac or paid Apple Developer account is needed to *build*; installing needs re-signing on your side.

## Where to download
- **Latest from `main`:** GitHub → Releases → **ios-latest** (pre-release) → `icitylive-<sha>-unsigned.ipa`.
- **For a pull request:** the PR's *Checks* → **iOS build** → *Summary* → Artifacts (zip containing the .ipa). Kept 14 days.

## Installing on an iPhone (free Apple ID)
1. Install [Sideloadly](https://sideloadly.io/) on Windows (it needs iTunes/iCloud from Apple's site, not the Store versions).
2. Connect the iPhone by USB, drag the `.ipa` into Sideloadly, sign in with your Apple ID, press **Start**.
3. On the iPhone: Settings → General → VPN & Device Management → trust your Apple ID. On iOS 16+ also enable **Developer Mode** (Settings → Privacy & Security).
4. Free Apple ID limits: the app expires after **7 days** (re-install to refresh) and max 3 sideloaded apps.

AltStore works the same way and can refresh apps over Wi-Fi.

## Later: signed builds / TestFlight
With a paid Apple Developer account, add the certificate, provisioning profile and App Store Connect API key
as GitHub secrets, set the real Team ID in `client/export_presets.cfg`, and switch the workflow to a signed
`xcodebuild archive` + `-exportArchive`, then upload to TestFlight. No game code changes are needed.

## Notes
- Bundle id: `com.guudlab.icitylive` (earlier builds used `com.guudlab.istcity` and `com.guudlab.kentora`; a new bundle id installs as a separate app, so delete the old IstCity/Kentora app from the phone). Team id `UNSIGNED00` in the preset is a placeholder; signing is disabled in the build.
- `client/icon.png` is the iCityLive app icon (1024 px, opaque, square; iOS rounds the corners). Masters: `docs/brand/`.
- The export excludes `tests/` and `addons/gut/`.
