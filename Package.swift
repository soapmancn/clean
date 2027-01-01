// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Clean",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "CleanCore",
            targets: ["CleanCore"]
        ),
        .executable(
            name: "Clean",
            targets: ["Clean"]
        )
    ],
    targets: [
        .target(
            name: "CleanCore",
            dependencies: [],
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("AppKit")
            ]
        ),
        .executableTarget(
            name: "Clean",
            dependencies: ["CleanCore"],
            linkerSettings: [
                .linkedFramework("ServiceManagement")
            ]
        ),
        .testTarget(
            name: "CleanCoreTests",
            dependencies: ["CleanCore"]
        )
    ]
)
