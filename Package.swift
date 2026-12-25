// swift-tools-version: 6.4
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "FyreSwiftUI",
    defaultLocalization: "en",
    platforms: [.iOS(.v18), .macOS(.v15), .tvOS(.v18), .watchOS(.v11), .visionOS(.v2)],
    products: [
        .library(
            name: "FyreBridge",
            targets: ["FyreBridge"]
        ),
        .library(
            name: "FyreSwiftUI",
            targets: ["FyreSwiftUI"]
        ),
        .library(
            name: "FyreLocation",
            targets: ["FyreLocation"]
        ),
        .library(
            name: "FyreMotion",
            targets: ["FyreMotion"]
        ),
        .library(
            name: "FyreNotifications",
            targets: ["FyreNotifications"]
        ),
        .library(
            name: "FyreShowcaseKit",
            targets: ["FyreShowcaseKit"]
        ),
        .executable(
            name: "FyrePreviewApp",
            targets: ["FyrePreviewApp"]
        ),
    ],
    dependencies: [],
    targets: [
        .binaryTarget(
            name: "CCraneMock",
            path: "Vendor/CraneMock.xcframework"
        ),
        .target(
            name: "FyreBridge",
            dependencies: ["CCraneMock"],
            resources: [
                .copy("PrivacyInfo.xcprivacy"),
            ]
        ),
        .target(
            name: "FyreSwiftUI",
            dependencies: ["FyreBridge"],
            resources: [
                .copy("PrivacyInfo.xcprivacy"),
                .process("Localizable.xcstrings"),
            ]
        ),
        .target(
            name: "FyreLocation",
            dependencies: ["FyreBridge"]
        ),
        .target(
            name: "FyreMotion",
            dependencies: ["FyreBridge"]
        ),
        .target(
            name: "FyreNotifications",
            dependencies: ["FyreBridge"]
        ),
        .target(
            name: "FyreShowcaseKit",
            dependencies: [
                "FyreBridge",
                "FyreSwiftUI",
            ]
        ),
        .executableTarget(
            name: "FyrePreviewApp",
            dependencies: [
                "FyreShowcaseKit",
            ]
        ),
        // Shared by the test targets below. No product contains it, so apps never build it.
        .target(
            name: "FyreTestSupport",
            dependencies: ["FyreSwiftUI"],
            path: "Tests/FyreTestSupport"
        ),
        .testTarget(
            name: "FyreBridgeTests",
            dependencies: ["FyreBridge"]
        ),
        .testTarget(
            name: "FyreSwiftUITests",
            dependencies: [
                "FyreBridge",
                "FyreSwiftUI",
                "FyreShowcaseKit",
                "FyreTestSupport",
            ],
            // CoverageTests reads them next to itself.
            exclude: ["SwiftUICoverage.txt", "SwiftUIForms.txt"]
        ),
        .testTarget(
            name: "FyreRenderingTests",
            dependencies: [
                "FyreBridge",
                "FyreSwiftUI",
                "FyreTestSupport",
            ]
        ),
        .testTarget(
            name: "FyreCapabilitiesTests",
            dependencies: [
                "FyreBridge",
                "FyreSwiftUI",
                "FyreLocation",
                "FyreMotion",
                "FyreNotifications",
                "FyreTestSupport",
            ]
        ),
        .testTarget(
            name: "FyreTCKTests",
            dependencies: [
                "FyreBridge",
                "FyreSwiftUI",
                "FyreLocation",
                "FyreMotion",
                "FyreNotifications",
                "FyreTestSupport",
            ],
            resources: [
                .copy("fyre-tck"),
            ]
        ),
    ]
)
