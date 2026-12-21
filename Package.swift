// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Docko",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Docko", targets: ["Docko"])
    ],
    targets: [
        .executableTarget(
            name: "Docko",
            path: "Sources/Docko"
        )
    ]
)
