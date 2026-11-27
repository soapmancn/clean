// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MoleUI",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "MoleUICore",
            targets: ["MoleUICore"]
        ),
        .executable(
            name: "MoleUI",
            targets: ["MoleUI"]
        )
    ],
    targets: [
        .target(
            name: "MoleUICore",
            dependencies: [],
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("AppKit")
            ]
        ),
        .executableTarget(
            name: "MoleUI",
            dependencies: ["MoleUICore"]
        ),
        .testTarget(
            name: "MoleUICoreTests",
            dependencies: ["MoleUICore"]
        )
    ]
)
