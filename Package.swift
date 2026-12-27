// swift-tools-version: 6.4
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "FyreSwiftUI",
    defaultLocalization: "en",
    platforms: [.iOS(.v26), .macOS(.v26), .tvOS(.v26), .watchOS(.v26), .visionOS(.v26)],
    products: [
        .library(
            name: "FyreBridge",
            targets: ["FyreBridge"]
        ),
        .library(
            name: "FyreCraneMock",
            targets: ["FyreCraneMock"]
        ),
        .library(
            name: "FyreSwiftUI",
            targets: ["FyreSwiftUI"]
        ),
        .library(
            name: "FyreCharts",
            targets: ["FyreCharts"]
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
        // For the tests of a library that brings more elements. No app should link it: scripts/audit-release.sh looks for it.
        .library(
            name: "FyreTestSupport",
            targets: ["FyreTestSupport"]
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
            name: "FyreBridge"
        ),
        .target(
            name: "FyreCraneMock",
            dependencies: [
                "CCraneMock",
                "FyreBridge",
            ],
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
            name: "FyreCharts",
            dependencies: ["FyreSwiftUI"]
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
                "FyreCraneMock",
                "FyreSwiftUI",
            ]
        ),
        .executableTarget(
            name: "FyrePreviewApp",
            dependencies: [
                "FyreShowcaseKit",
            ]
        ),
        // Shared by the test targets below, and by those of add-on libraries.
        .target(
            name: "FyreTestSupport",
            dependencies: [
                "FyreCraneMock",
                "FyreSwiftUI",
            ],
            path: "Tests/FyreTestSupport"
        ),
        .testTarget(
            name: "FyreBridgeTests",
            dependencies: [
                "FyreBridge",
                "FyreCraneMock",
            ]
        ),
        // It must not depend on FyreCraneMock: it shows that an app with an engine of its own needs no mock.
        .testTarget(
            name: "FyreOwnEngineTests",
            dependencies: [
                "FyreBridge",
                "FyreSwiftUI",
            ]
        ),
        // Without access to what is `package`, it sees as much as a library in a repository of its own.
        .testTarget(
            name: "FyreLibraryTests",
            dependencies: [
                "FyreBridge",
                "FyreCraneMock",
                "FyreSwiftUI",
                "FyreTestSupport",
            ],
            packageAccess: false
        ),
        .testTarget(
            name: "FyreSwiftUITests",
            dependencies: [
                "FyreBridge",
                "FyreCharts",
                "FyreCraneMock",
                "FyreSwiftUI",
                "FyreShowcaseKit",
                "FyreTestSupport",
            ],
            // CoverageTests and XcodeProjectTests read them next to themselves.
            exclude: ["NotOnIOS.txt", "SwiftUICoverage.txt", "SwiftUIForms.txt"]
        ),
        .testTarget(
            name: "FyreRenderingTests",
            dependencies: [
                "FyreBridge",
                "FyreCharts",
                "FyreCraneMock",
                "FyreSwiftUI",
                "FyreTestSupport",
            ]
        ),
        .testTarget(
            name: "FyreCapabilitiesTests",
            dependencies: [
                "FyreBridge",
                "FyreCraneMock",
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
                "FyreCraneMock",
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
