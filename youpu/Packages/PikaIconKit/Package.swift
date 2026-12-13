// swift-tools-version: 5.9
// PikaIconKit · 1225+ 枚 24×24 stroke 模板矢量图标，随包分发，可染色可缩放
import PackageDescription

let package = Package(
    name: "PikaIconKit",
    defaultLocalization: "en",
    platforms: [
        .iOS(.v15),
        .macOS(.v12)
    ],
    products: [
        .library(name: "PikaIconKit", targets: ["PikaIconKit"])
    ],
    targets: [
        .target(
            name: "PikaIconKit",
            path: "Sources/PikaIconKit",
            resources: [
                .process("PikaIcons.xcassets")
            ]
        )
    ]
)
