// swift-tools-version: 6.0
import PackageDescription
// Trial only.
let package = Package(name: "Trial", platforms: [.macOS(.v14)], dependencies: [.package(path: "../Packages/FlowVoiceCore")],
    targets: [.executableTarget(name: "letters", dependencies: ["FlowVoiceCore"])])
