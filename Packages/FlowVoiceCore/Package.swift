// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "FlowVoiceCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(name: "FlowVoiceCore", targets: ["FlowVoiceCore"])
    ],
    targets: [
        .target(
            name: "FlowVoiceCore",
            path: "Sources/FlowVoiceCore",
            resources: [.copy("Resources/Words.tsv"), .copy("Resources/Swipe.tsv")]
        ),
        .testTarget(
            name: "FlowVoiceCoreTests",
            dependencies: ["FlowVoiceCore"],
            path: "Tests/FlowVoiceCoreTests",
            resources: [.copy("Fixtures/swipes.json")]
        )
    ]
)
