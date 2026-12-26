// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SottoKit",
    platforms: [.macOS(.v26), .iOS(.v26)],
    products: [
        .library(name: "SottoKit", targets: ["SottoKit"]),
    ],
    targets: [
        .target(name: "SottoKit"),
        .testTarget(name: "SottoKitTests", dependencies: ["SottoKit"]),
    ],
    swiftLanguageModes: [.v5]
)
