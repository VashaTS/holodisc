// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HoloDisc",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "HoloDiscMac", targets: ["HoloDiscMac"]),
        .library(name: "HoloDiscCore", targets: ["HoloDiscCore"]),
    ],
    targets: [
        .target(
            name: "CSCSIBurner",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("CoreFoundation"),
            ]
        ),
        .target(
            name: "CHoloDiscFast",
            cSettings: [
                .unsafeFlags(["-O3"]),
            ]
        ),
        .target(
            name: "HoloDiscCore",
            dependencies: ["CSCSIBurner", "CHoloDiscFast"],
            linkerSettings: [
                .linkedFramework("CoreText"),
                .linkedFramework("ModelIO"),
                .linkedFramework("Metal"),
                .linkedFramework("ImageIO"),
                .linkedFramework("Security"),
                .linkedFramework("CoreML"),
            ]
        ),
        .executableTarget(
            name: "HoloDiscMac",
            dependencies: ["HoloDiscCore"],
            resources: [
                .copy("Resources/AppIcons"),
            ],
            linkerSettings: [
                .linkedFramework("MetalKit"),
                .linkedFramework("AppKit"),
                .linkedFramework("AuthenticationServices"),
                .linkedFramework("Network"),
            ]
        ),
        .testTarget(
            name: "HoloDiscTests",
            dependencies: ["HoloDiscCore", "CHoloDiscFast"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
