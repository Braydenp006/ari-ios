// swift-tools-version:6.0
import PackageDescription

// The app's logic without Apple's frameworks, so it can be tested on Linux: swift test
let package = Package(
    name: "AriKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "AriKit", targets: ["AriKit"]), .library(name: "AriSSH", targets: ["AriSSH"])],   // apart, so the widgets and other extensions stay small
    dependencies: [
        .package(path: "Vendor/swift-nio-ssh"),   // Apple's, with keyboard-interactive login
        .package(url: "https://github.com/apple/swift-nio", from: "2.81.0"),
    ],
    targets: [
        .target(name: "AriKit"),
        .target(name: "AriSSH", dependencies: [.product(name: "NIOSSH", package: "swift-nio-ssh"), .product(name: "NIOCore", package: "swift-nio"), .product(name: "NIOPosix", package: "swift-nio")], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "AriKitTests", dependencies: ["AriKit"]),
        .testTarget(name: "AriSSHTests", dependencies: ["AriKit", "AriSSH"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
