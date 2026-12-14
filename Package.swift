// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Dab",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Dab", targets: ["Dab"])
    ],
    targets: [
        .executableTarget(
            name: "Dab",
            path: "Sources/Dab"
        )
    ]
)
