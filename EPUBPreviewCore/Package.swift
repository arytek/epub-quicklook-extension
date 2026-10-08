// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "EPUBPreviewCore",
    platforms: [.macOS(.v12)],
    products: [
        .library(name: "EPUBPreviewCore", targets: ["EPUBPreviewCore"]),
        .executable(name: "epub-preview-check", targets: ["EPUBPreviewCheck"])
    ],
    dependencies: [
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", .upToNextMinor(from: "0.9.20"))
    ],
    targets: [
        .target(name: "EPUBPreviewCore", dependencies: ["ZIPFoundation"]),
        .executableTarget(name: "EPUBPreviewCheck", dependencies: ["EPUBPreviewCore"]),
        .testTarget(name: "EPUBPreviewCoreTests", dependencies: ["EPUBPreviewCore", "ZIPFoundation"],
                    resources: [.copy("Fixtures")])
    ]
)
