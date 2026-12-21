// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BarGoals",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "BarGoals", targets: ["BarGoals"]),
        .library(name: "BarGoalsKit", targets: ["BarGoalsKit"]),
    ],
    targets: [
        .target(name: "BarGoalsKit"),
        .executableTarget(name: "BarGoals", dependencies: ["BarGoalsKit"]),
        .testTarget(name: "BarGoalsKitTests", dependencies: ["BarGoalsKit"]),
    ]
)
