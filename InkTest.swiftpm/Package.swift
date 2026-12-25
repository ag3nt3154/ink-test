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
            displayVersion: "1.0",
            bundleVersion: "14",
            appIcon: .asset("AppIcon"),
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
                    purposeString: "The app sends your pages to your own PC, where Claude Code reads them.",
                    bonjourServiceTypes: []
                ),
                .appTransportSecurity(
                    configuration: .init(
                        allowsLocalNetworking: true,
                        // Tailscale addresses are not local for iOS. Tailscale encrypts the data.
                        exceptionDomains: [
                            .init(domainName: "100.64.0.0/10", exceptionAllowsInsecureHTTPLoads: true)
                        ]
                    )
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
