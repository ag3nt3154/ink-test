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
            displayVersion: "0.1",
            bundleVersion: "1",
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
            ]
        )
    ],
    targets: [
        .executableTarget(
            name: "AppModule",
            path: "."
        )
    ]
)
