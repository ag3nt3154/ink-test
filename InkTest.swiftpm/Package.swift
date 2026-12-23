// swift-tools-version: 5.9

import PackageDescription
import AppleProductTypes

let package = Package(
    name: "InkTest",
    platforms: [
        .iOS("17.0")
    ],
    products: [
        .iOSApplication(
            name: "InkTest",
            targets: ["AppModule"],
            bundleIdentifier: "com.example.inktest",
            displayVersion: "0.10",
            bundleVersion: "10",
            appIcon: .placeholder(icon: .pencil),
            accentColor: .presetColor(.blue),
            supportedDeviceFamilies: [
                .pad
            ],
            supportedInterfaceOrientations: [
                .portrait,
                .landscapeRight,
                .landscapeLeft,
                .portraitUpsideDown
            ],
            capabilities: [
                .outgoingNetworkConnections(),
                .localNetwork(
                    purposeString: "The app sends pages to your PC when you tap Ask.",
                    bonjourServiceTypes: []
                ),
                .appTransportSecurity(
                    configuration: .init(allowsLocalNetworking: true)
                )
            ]
        )
    ],
    targets: [
        .executableTarget(
            name: "AppModule",
            path: ".",
            resources: [
                .process("Resources")
            ]
        )
    ]
)
