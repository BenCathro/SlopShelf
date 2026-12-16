// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SlopShelf",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "ShelfCore", targets: ["ShelfCore"]),
        .library(name: "ShelfUI", targets: ["ShelfUI"]),
        .library(name: "VidRippaTool", targets: ["VidRippaTool"]),
        .executable(name: "SlopShelf", targets: ["SlopShelfApp"])
    ],
    targets: [
        .target(
            name: "ShelfCore",
            path: "Sources/ShelfCore"
        ),
        .target(
            name: "ShelfUI",
            dependencies: ["ShelfCore"],
            path: "Sources/ShelfUI"
        ),
        .target(
            name: "VidRippaTool",
            dependencies: ["ShelfCore", "ShelfUI"],
            path: "Sources/Tools/VidRippa"
        ),
        .executableTarget(
            name: "SlopShelfApp",
            dependencies: ["ShelfCore", "ShelfUI", "VidRippaTool"],
            path: "Sources/SlopShelfApp"
        ),
        .testTarget(
            name: "SlopShelfTests",
            dependencies: ["ShelfCore", "VidRippaTool"],
            path: "Tests/SlopShelfTests"
        )
    ]
)
