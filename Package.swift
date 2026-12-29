// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "scrump",
    platforms: [.macOS(.v14)],
    dependencies: [.package(url: "https://github.com/apple/swift-argument-parser", from: "1.5.0")],
    targets: [
        .target(name: "ScrumpCore"),
        .executableTarget(
            name: "scrump",
            dependencies: ["ScrumpCore", .product(name: "ArgumentParser", package: "swift-argument-parser")],
            swiftSettings: [.swiftLanguageMode(.v5)],
            // macOS reads the permission text from this embedded plist.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist",
                                           "-Xlinker", "Support/Info.plist"])]
        ),
        .testTarget(name: "ScrumpCoreTests", dependencies: ["ScrumpCore"]),
    ]
)
