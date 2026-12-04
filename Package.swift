// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NetSayac",
    defaultLocalization: "tr",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "NetSayacCore",
            targets: ["NetSayacCore"]
        ),
        .executable(
            name: "NetSayac",
            targets: ["NetSayacApp"]
        )
    ],
    targets: [
        .target(
            name: "NetSayacCore",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("SystemConfiguration")
            ]
        ),
        .executableTarget(
            name: "NetSayacApp",
            dependencies: ["NetSayacCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Charts"),
                .linkedFramework("Network"),
                .linkedFramework("UserNotifications")
            ]
        ),
        .testTarget(
            name: "NetSayacCoreTests",
            dependencies: ["NetSayacCore"]
        )
    ]
)
