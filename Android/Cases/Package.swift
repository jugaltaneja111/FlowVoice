// swift-tools-version: 6.0
import PackageDescription

// Writes down what the iPhone app's cleanup answers, so the checks can hold the Android app to the same answers.
let package = Package(
    name: "Cases",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../../Packages/FlowVoiceCore")],
    targets: [.executableTarget(name: "cases", dependencies: ["FlowVoiceCore"])]
)
