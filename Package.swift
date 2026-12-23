// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Unprompted",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "UnpromptedCore"),
        .executableTarget(name: "Unprompted", dependencies: ["UnpromptedCore"]),
        .testTarget(name: "UnpromptedCoreTests", dependencies: ["UnpromptedCore"]),
    ]
)
