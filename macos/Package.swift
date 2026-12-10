// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HoloDisc",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "HoloDiscMac", targets: ["HoloDiscMac"]),
        .executable(name: "HoloDiscLiveActivity", targets: ["HoloDiscLiveActivity"]),
        .executable(name: "holodisc-mcp", targets: ["HoloDiscMCP"]),
        .library(name: "HoloDiscCore", targets: ["HoloDiscCore"]),
    ],
    dependencies: [
        .package(path: "../../../packages/feedback-swift"),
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
            dependencies: [
                "HoloDiscCore",
                .product(name: "CosmoFeedbackCore", package: "feedback-swift"),
                .product(name: "CosmoFeedbackUI", package: "feedback-swift"),
            ],
            resources: [
                .copy("Resources/AppIcons"),
            ],
            linkerSettings: [
                .linkedFramework("MetalKit"),
                .linkedFramework("AppKit"),
                .linkedFramework("AuthenticationServices"),
                .linkedFramework("Network"),
                .linkedFramework("UserNotifications"),
            ]
        ),
        .executableTarget(
            name: "HoloDiscLiveActivity",
            dependencies: ["HoloDiscCore"],
            linkerSettings: [
                .linkedFramework("SwiftUI"),
                .linkedFramework("WidgetKit"),
            ]
        ),
        .executableTarget(
            name: "HoloDiscMCP",
            dependencies: ["HoloDiscCore"]
        ),
        .testTarget(
            name: "HoloDiscTests",
            dependencies: [
                "HoloDiscCore",
                "CHoloDiscFast",
                .product(name: "CosmoFeedbackCore", package: "feedback-swift"),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)
