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
            dependencies: ["SlopWire"],
            path: "Sources/ShelfCore"
        ),
        .target(
            name: "ShelfUI",
            dependencies: ["ShelfCore"],
            path: "Sources/ShelfUI"
        ),
        // The messages between the shelf and a tool's brain
        .target(name: "SlopWire", path: "Sources/SlopWire"),
        // What a brain is written with. Also copied into the app and compiled into personal tools.
        .target(name: "SlopKit", dependencies: ["SlopWire"], path: "Sources/SlopKit"),
        .target(
            name: "ShelfBrains",
            dependencies: ["ShelfCore", "ShelfUI", "SlopWire"],
            path: "Sources/ShelfBrains"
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
            dependencies: ["ShelfCore", "ShelfUI", "SlopKit"],
            path: "Sources/Tools/YTMusic"
        ),
        .target(
            name: "AppCleanseTool",
            dependencies: ["ShelfCore", "ShelfUI"],
            path: "Sources/Tools/AppCleanse"
        ),
        .target(
            name: "SlopperTool",
            dependencies: ["ShelfCore", "ShelfUI", "ShelfBrains"],
            path: "Sources/Tools/Slopper"
        ),
        .executableTarget(
            name: "SlopShelfApp",
            dependencies: [
                "ShelfCore",
                "ShelfUI",
                "ShelfBrains",
                "SlopWire",
                "SlopKit",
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
                "ShelfBrains",
                "SlopWire",
                "SlopKit",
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
