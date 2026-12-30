// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Eevee",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(
            name: "Eevee",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "EeveeTests", dependencies: ["Eevee"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
