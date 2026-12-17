// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "GVMultiChat",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(
            name: "GVMultiChatCore",
            targets: ["GVMultiChatCore"]
        ),
        .executable(
            name: "GVMultiChat",
            targets: ["GVMultiChat"]
        )
    ],
    targets: [
        .target(
            name: "GVMultiChatCore",
            resources: [
                .copy("Resources/ChannelIcons")
            ],
            linkerSettings: [
                .linkedFramework("Foundation"),
                .linkedFramework("WebKit"),
                .linkedFramework("UserNotifications")
            ]
        ),
        .executableTarget(
            name: "GVMultiChat",
            dependencies: ["GVMultiChatCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("WebKit"),
                .linkedFramework("UserNotifications")
            ]
        ),
        .testTarget(
            name: "GVMultiChatTests",
            dependencies: ["GVMultiChatCore"]
        )
    ]
)
