// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "MiMenu",
    platforms: [.macOS(.v15)],
    targets: [.executableTarget(name: "MiMenu", path: "Sources", swiftSettings: [.swiftLanguageMode(.v5)])]
)
