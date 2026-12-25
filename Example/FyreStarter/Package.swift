// swift-tools-version: 6.4

import PackageDescription

let package = Package(
    name: "FyreStarter",
    platforms: [.iOS(.v18), .macOS(.v15), .tvOS(.v18), .watchOS(.v11), .visionOS(.v2)],
    dependencies: [
        .package(name: "fyre-swiftui", path: "../.."),
    ],
    targets: [
        .executableTarget(
            name: "FyreStarter",
            dependencies: [
                .product(name: "FyreBridge", package: "fyre-swiftui"),
                .product(name: "FyreCraneMock", package: "fyre-swiftui"),
                .product(name: "FyreSwiftUI", package: "fyre-swiftui"),
            ]
        ),
        // The app in the README of Fyre. A test compares the two.
        .executableTarget(
            name: "QuickStart",
            dependencies: [
                .product(name: "FyreCraneMock", package: "fyre-swiftui"),
                .product(name: "FyreSwiftUI", package: "fyre-swiftui"),
            ]
        ),
    ]
)
