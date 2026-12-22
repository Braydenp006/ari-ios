// swift-tools-version:6.0
import PackageDescription

// The app's logic without Apple's frameworks, so it can be tested on Linux: swift test
let package = Package(
    name: "AriKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "AriKit", targets: ["AriKit"])],
    targets: [.target(name: "AriKit"), .testTarget(name: "AriKitTests", dependencies: ["AriKit"])]
)
