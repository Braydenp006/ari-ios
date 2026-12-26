// swift-tools-version:5.9
import PackageDescription

// ls, grep, tar and the rest for the terminal on the phone itself, from ios_system (BSD-3-Clause). Its newest release, 3.0.7, came without files.
// Without its curl: that needs OpenSSL and libssh2 frameworks beside it, and Apple refuses the app when they're missing.
// Apart from AriKit, because these only exist for Apple's systems.
let commands = [
    ("awk", "675d3b2e3b5ba60ae1a727528b2cf5e11eda262d404c1e9708dc7e061898df86"),
    ("files", "5db63958f686cc79f107bafd0d50feff32fb2b64d0dd976478c5dd405f7600b0"),
    ("ios_system", "c9c6dc4cde45cc271ccc8bd0553ce4d3149eced1f0ee3d9e0ce01885d93526e6"),
    ("shell", "89da3b8bd7f83e42a2311aeac54c38acc7a2f9c2fc0d0d27f75897b393cdfec2"),
    ("tar", "74146ae19720d3d885d181bce4be2b6b92f11d306a47aa07486bf0dd35fc8f68"),
    ("text", "9eef16c23ddaa03d5f28ce2183737b1dbdcfb06e6dc46035a404d9e0f3828604"),
]

let package = Package(
    name: "PhoneCommands",
    platforms: [.iOS(.v17)],
    products: [.library(name: "PhoneCommands", targets: commands.map(\.0))],
    targets: commands.map { .binaryTarget(name: $0.0, url: "https://github.com/holzschu/ios_system/releases/download/v3.0.6/\($0.0).xcframework.zip", checksum: $0.1) }
)
