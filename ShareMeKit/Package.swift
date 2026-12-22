// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "ShareMeKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "ShareMeKit", targets: ["ShareMeKit"]),
    ],
    targets: [
        .target(name: "ShareMeKit"),
        .testTarget(name: "ShareMeKitTests", dependencies: ["ShareMeKit"]),
    ]
)
