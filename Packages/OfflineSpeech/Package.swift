// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "OfflineSpeech",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "OfflineSpeech", targets: ["OfflineSpeech"])],
    dependencies: [
        .package(path: "../FlowVoiceCore"),
        // Speech recognition only: no text-to-speech, speaker detection or prebuilt binary.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8", traits: []),
    ],
    targets: [
        .target(name: "OfflineSpeech", dependencies: ["FlowVoiceCore", "FluidAudio"], swiftSettings: [.swiftLanguageMode(.v5)]),
        // Transcribes a folder of recordings on a Mac: OfflineSpeechCheck <model folder> <recordings> <output> [whole]
        .executableTarget(name: "OfflineSpeechCheck", dependencies: ["OfflineSpeech"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
