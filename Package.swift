// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Poleiro",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Poleiro",
            path: "Sources/Poleiro",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
