// swift-tools-version: 6.4

import PackageDescription

let package = Package(
    name: "FyreStarter",
    platforms: [.iOS(.v26), .macOS(.v26), .tvOS(.v26), .watchOS(.v26), .visionOS(.v26)],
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
