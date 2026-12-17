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
        .library(name: "DropZoneTool", targets: ["DropZoneTool"]),
        .library(name: "ShortcutsPickerTool", targets: ["ShortcutsPickerTool"]),
        .library(name: "YTMusicTool", targets: ["YTMusicTool"]),
        .library(name: "AppCleanseTool", targets: ["AppCleanseTool"]),
        .library(name: "SlopperTool", targets: ["SlopperTool"]),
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
        .target(
            name: "DropZoneTool",
            dependencies: ["ShelfCore", "ShelfUI"],
            path: "Sources/Tools/DropZone"
        ),
        .target(
            name: "ShortcutsPickerTool",
            dependencies: ["ShelfCore", "ShelfUI"],
            path: "Sources/Tools/ShortcutsPicker"
        ),
        .target(
            name: "YTMusicTool",
            dependencies: ["ShelfCore", "ShelfUI"],
            path: "Sources/Tools/YTMusic"
        ),
        .target(
            name: "AppCleanseTool",
            dependencies: ["ShelfCore", "ShelfUI"],
            path: "Sources/Tools/AppCleanse"
        ),
        .target(
            name: "SlopperTool",
            dependencies: ["ShelfCore", "ShelfUI"],
            path: "Sources/Tools/Slopper"
        ),
        .executableTarget(
            name: "SlopShelfApp",
            dependencies: [
                "ShelfCore",
                "ShelfUI",
                "VidRippaTool",
                "DropZoneTool",
                "ShortcutsPickerTool",
                "YTMusicTool",
                "AppCleanseTool",
                "SlopperTool"
            ],
            path: "Sources/SlopShelfApp"
        ),
        .testTarget(
            name: "SlopShelfTests",
            dependencies: [
                "ShelfCore",
                "ShelfUI",
                "VidRippaTool",
                "DropZoneTool",
                "ShortcutsPickerTool",
                "YTMusicTool",
                "AppCleanseTool",
                "SlopperTool"
            ],
            path: "Tests/SlopShelfTests"
        )
    ]
)
