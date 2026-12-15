// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MealViewer",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "MealModel", swiftSettings: [.unsafeFlags(["-Ounchecked"])]),
        .executableTarget(name: "mealgen", dependencies: ["MealModel"]),
        .executableTarget(name: "mealrender", dependencies: ["MealModel"]),
        .executableTarget(name: "MealViewer")
    ]
)
