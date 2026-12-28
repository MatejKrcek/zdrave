# Zdrave

A native iOS health dashboard for Fitbit / Google Health data, with Apple Health as a second source.
It shows daily Recovery, Strain, Sleep, Stress, Energy Bank and a Virtual Age, plus home-screen widgets.

Every score shows its formula and what each input added or took away.

> Zdrave is not a medical device. It does not diagnose or treat anything.

## What it does

- **Data:** your own data from the Google Health API v4 (sleep stages, minute heart rate, HRV, resting heart rate,
  SpO2, breathing rate, skin temperature, steps, workouts). Apple Health fills gaps. Without a Google account the
  app runs on Apple Health only.
- **Privacy:** everything stays on the iPhone. Data is stored with SwiftData in an App Group, and the OAuth refresh
  token is kept in the Keychain. The app has no server and no analytics.
- **Scores:** Recovery (overnight vitals against your own baselines), Strain (heart-rate based), Sleep score, Sleep
  need and sleep debt, Stress, Energy Bank, Virtual Age.
- **Widgets:** configurable metric widgets and dashboard widgets (WidgetKit). Widgets read the shared store and
  never call the network.
- **Notifications:** an optional morning sleep report and a day plan.

## Project layout

```
App/                     the iOS app (SwiftUI)
Widgets/                 the widget extension
Shared/                  code used by both the app and the widgets
Packages/ZdraveCore      models, settings, SwiftData store
Packages/ZdraveScoring   pure scoring engines + tests (no UI, no network)
Config/                  xcconfig files; your own values go in Config/Secrets.xcconfig
scripts/                 install on a device, TestFlight upload
legacy/scriptable/       the original Scriptable widgets this app replaces (credentials removed)
```

## Build

Requirements: Xcode 26 or later (Swift 6, iOS 17+), [XcodeGen](https://github.com/yonaskolb/XcodeGen)
(`brew install xcodegen`).

1. Copy `Config/Secrets.example.xcconfig` to `Config/Secrets.xcconfig` (git-ignored) and fill in:
   - `DEVELOPMENT_TEAM`: your Apple Developer team ID;
   - `GOOGLE_IOS_CLIENT_ID`: an **iOS** OAuth client from your own Google Cloud project. Enable the Google Health
     API and add the `googlehealth.*.readonly` scopes to the consent screen. Leave the placeholder to build an
     Apple-Health-only app.
2. Change the bundle ID and App Group in `Config/Shared.xcconfig` to identifiers you own.
3. Generate the project and open it:

   ```sh
   xcodegen generate
   open Zdrave.xcodeproj
   ```

   Or build and install on a connected iPhone with `scripts/install-iphone.sh`.

Run the scoring tests:

```sh
cd Packages/ZdraveScoring && swift test
```
