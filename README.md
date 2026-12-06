# KL Travel v5.15.0

KL Travel for iPhone: the same app as the Android version (repo poleman16ft-dev/KLTravel), written in Swift/SwiftUI.
Both apps share the same version numbers; every change is made in both.

## Layout
- `Packages/KLTravelCore` — all the logic (sheets, timeline, layovers, receipts, planner parsers, email, Google, group, sharing),
  tested on Linux and in Codemagic: `cd Packages/KLTravelCore && swift test`.
- `App/` — the SwiftUI app. `Widget/` — the "Next up" home-screen widget. `AppTests/` — simulator tests.
- `project.yml` — XcodeGen project (run `xcodegen generate` on a Mac).
- `codemagic.yaml` — builds on Codemagic (mac_mini_m2): core tests, simulator tests, then an unsigned .ipa pushed to the
  `ipa-builds` branch, like KL Goals.

## Settings Codemagic needs
- Environment group `notify` with `NOTIFY_EMAIL` (build emails).
- Optional build settings: `GOOGLE_IOS_CLIENT_ID` (Google sign-in for the Planner), `GIVEAWAY_REDEEM_URL`, `MAPS_API_KEY`.

## Files kept identical
`CHANGELOG.md` here and `App/Resources/CHANGELOG.md` (the in-app "What's new").
