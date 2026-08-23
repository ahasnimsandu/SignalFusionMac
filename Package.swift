// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SignalFusionMac",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "SignalFusion", targets: ["SignalFusion"])
    ],
    targets: [
        .executableTarget(
            name: "SignalFusion",
            linkerSettings: [
                .linkedFramework("CoreBluetooth"),
                .linkedFramework("CoreWLAN"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("AppKit")
            ]
        )
    ],
    swiftLanguageVersions: [.v5]
)
