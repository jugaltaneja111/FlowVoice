// swift-tools-version: 6.0
import PackageDescription
// Trial only: how large is the shared Swift code as an Android library?
let package = Package(
    name: "Bridge",
    platforms: [.macOS(.v14)],
    products: [.library(name: "Bridge", type: .dynamic, targets: ["Bridge"])],
    dependencies: [.package(path: "../../Packages/FlowVoiceCore")],
    targets: [.executableTarget(name: "letters", dependencies: ["FlowVoiceCore"]), .target(name: "Bridge", dependencies: ["FlowVoiceCore"], swiftSettings: [.swiftLanguageMode(.v5)])]
)
