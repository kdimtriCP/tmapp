// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Troublemaker",
    platforms: [.macOS("27.0"), .iOS("26.0")],
    products: [
        .library(name: "Troublemaker", targets: ["Troublemaker"]),
        .library(name: "TroublemakerReport", targets: ["TroublemakerReport"]),
    ],
    targets: [
        .target(name: "Troublemaker", dependencies: ["TroublemakerReport"], path: "ios/Sources/Troublemaker"),
        .testTarget(name: "TroublemakerTests", dependencies: ["Troublemaker"], path: "ios/Tests/TroublemakerTests"),
        .target(name: "TroublemakerReport", path: "shared/Sources/TroublemakerReport"),
        .testTarget(name: "TroublemakerReportTests", dependencies: ["TroublemakerReport"], path: "shared/Tests/TroublemakerReportTests"),
    ]
)
