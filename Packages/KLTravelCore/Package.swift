// swift-tools-version:5.9
import PackageDescription

// KL Travel core logic, shared by the iPhone app and its widget. No UIKit/SwiftUI here, so it builds and
// tests on Linux too (the Android app's pure Kotlin logic, ported line for line).
let package = Package(
    name: "KLTravelCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "KLTravelCore", targets: ["KLTravelCore"])],
    targets: [
        .target(name: "KLTravelCore", resources: [.copy("Resources/airports_iata.csv")]),
        .testTarget(name: "KLTravelCoreTests", dependencies: ["KLTravelCore"], resources: [.copy("Resources")]),
    ]
)
