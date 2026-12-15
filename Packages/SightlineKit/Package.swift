// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SightlineKit",
    platforms: [
        .macOS(.v15),
        .iOS(.v18),
    ],
    products: [
        .library(name: "SightlineProtocol", targets: ["SightlineProtocol"]),
        .library(name: "SightlineTransport", targets: ["SightlineTransport"]),
        .library(name: "SightlineSecurity", targets: ["SightlineSecurity"]),
        .library(name: "SightlineDiscovery", targets: ["SightlineDiscovery"]),
        .library(name: "SightlineCapture", targets: ["SightlineCapture"]),
        .library(name: "SightlineInput", targets: ["SightlineInput"]),
        .library(name: "SightlineRender", targets: ["SightlineRender"]),
        .library(name: "SightlineUI", targets: ["SightlineUI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/stasel/WebRTC.git", exact: "157.0.0"),
    ],
    targets: [
        .target(name: "SightlineProtocol"),
        .target(
            name: "SightlineTransport",
            dependencies: [
                "SightlineProtocol",
                "SightlineSecurity",
                .product(name: "WebRTC", package: "WebRTC"),
            ]
        ),
        .target(name: "SightlineSecurity", dependencies: ["SightlineProtocol"]),
        .target(name: "SightlineDiscovery", dependencies: ["SightlineProtocol"]),
        .target(
            name: "SightlineCapture",
            dependencies: ["SightlineProtocol"],
            linkerSettings: [
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("VideoToolbox"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("AVFoundation"),
            ]
        ),
        .target(
            name: "SightlineInput",
            dependencies: ["SightlineProtocol"],
            linkerSettings: [
                .linkedFramework("ApplicationServices"),
                .linkedFramework("CoreGraphics"),
            ]
        ),
        .target(
            name: "SightlineRender",
            dependencies: ["SightlineProtocol"],
            linkerSettings: [
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("VideoToolbox"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
            ]
        ),
        .target(name: "SightlineUI", dependencies: ["SightlineProtocol"]),
        .testTarget(name: "SightlineProtocolTests", dependencies: ["SightlineProtocol"]),
        .testTarget(
            name: "SightlineTransportTests",
            dependencies: [
                "SightlineTransport",
                "SightlineSecurity",
                "SightlineProtocol",
                "SightlineCapture",
                "SightlineRender",
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)
