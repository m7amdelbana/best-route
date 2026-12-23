// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BestRoute",
    platforms: [.iOS(.v15), .macOS(.v12), .tvOS(.v15), .watchOS(.v8), .visionOS(.v1)],
    products: [
        .library(name: "BestRoute", targets: ["BestRoute"]),
    ],
    targets: [
        .target(name: "BestRoute"),
        .testTarget(name: "BestRouteTests", dependencies: ["BestRoute"]),
    ]
)
