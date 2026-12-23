// swift-tools-version:5.10
import PackageDescription

// iOS has CryptoKit. This is the same code for Linux, where the tests run; the app never fetches or contains it.
#if os(Linux)
let crypto: [Package.Dependency] = [.package(url: "https://github.com/apple/swift-crypto.git", exact: "4.5.2")]
let cryptoProduct: [Target.Dependency] = [.product(name: "Crypto", package: "swift-crypto")]
#else
let crypto: [Package.Dependency] = []
let cryptoProduct: [Target.Dependency] = []
#endif

let package = Package(
    name: "ShareMeKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "ShareMeKit", targets: ["ShareMeKit"]),
    ],
    dependencies: crypto,
    targets: [
        .target(name: "ShareMeKit", dependencies: cryptoProduct),
        .testTarget(name: "ShareMeKitTests", dependencies: ["ShareMeKit"]),
    ]
)
