// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "ARHandKit",
    platforms: [
        .iOS(.v17),
    ],
    products: [
        .library(
            name: "ARHandKit",
            targets: ["ARHandKit"]
        ),
    ],
    targets: [
        .target(name: "ARHandKit"),
        .testTarget(
            name: "ARHandKitTests",
            dependencies: ["ARHandKit"]
        ),
    ]
)
