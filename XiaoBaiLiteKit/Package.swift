// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "XiaoBaiLiteKit",
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [
        .library(name: "XiaoBaiLiteKit", targets: ["XiaoBaiLiteKit"])
    ],
    targets: [
        .target(
            name: "XiaoBaiLiteKit",
            path: "Sources/XiaoBaiLiteKit"
        ),
        .testTarget(
            name: "XiaoBaiLiteKitTests",
            dependencies: ["XiaoBaiLiteKit"],
            path: "Tests/XiaoBaiLiteKitTests"
        )
    ]
)
