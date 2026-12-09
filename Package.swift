// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Clearway",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "ClearwayCore", path: "Sources/ClearwayCore"),
        .executableTarget(name: "Clearway", dependencies: ["ClearwayCore"], path: "Sources/Clearway"),
        // No XCTest/Swift Testing with Command Line Tools only: checks run as an executable.
        .executableTarget(name: "ClearwayChecks", dependencies: ["ClearwayCore"], path: "Sources/ClearwayChecks"),
    ]
)
