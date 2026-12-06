# KL Travel iOS port — progress log

Source of truth: Android KL Travel 5.15.0 (`C:\Users\King Louie\KLTravel`, repo poleman16ft-dev/KLTravel).
iOS repo: KLTravel-iOS (separate). Same version numbers; every change is made in both.

Toolchain here: Swift 6.0.3 for Linux at /home/claude/tools/swift-6.0.3-RELEASE-ubuntu24.04 (core tests).
iOS build + simulator tests: Codemagic (mac_mini_m2), like KL Goals; unsigned IPA for sideloading.

## Layout
- Packages/KLTravelCore — pure logic (Linux-testable). Mirrors Android data/, planner/core, shared/.
- App/ — SwiftUI app (screens, services needing Apple frameworks).
- Widget/ — WidgetKit "Next up".

## Ported (core)
- Support/Time.swift (LocalDate/LocalTime/LocalDateTime like java.time), Support/Compat.swift (Rx regex, javaHashCode)
- data/Models.kt -> Data/Models.swift (entities, TripItem, TripBuilder incl. lateCheckIn + checkout-before-flight, Categories)
- data/Layovers.kt -> Data/Layovers.swift; TimelineScreen buildRows + layover card text -> Data/TimelineRows.swift
- data/SheetParser.kt -> Data/SheetParser.swift
- shared/ Csv, Seats, LoungeProgram + SheetRepository helpers, TravelMode, polyline -> Data/Shared.swift
- net/OriginResolver previousStop, LeaveBy -> Data/Origin.swift
- planner/core/Normalize.kt, Money.kt -> Planner/
Tests ported: SheetParserTest, LayoverTest, TripItemTest, CategoriesTest, CheckoutBeforeFlightTest (+ card wording)

## To do (core)
planner/core Models, Schema, EditMatch, Parsers, MoreParsers, CostFill; ReceiptParser; TripShare; Group; Airlines;
Hotels; TransportImages; Lounge; ConfirmShots; CardInfo; Changelog; SetupLink; Trips; Prefs model; MasterConfig; NetRetry text.
