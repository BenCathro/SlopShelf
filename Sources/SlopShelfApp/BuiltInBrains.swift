import AppKit
import ShelfBrains
import ShelfCore
import SlopKit
import YTMusicTool

/// Built-in tools whose work runs in a second copy of this same program, started with `--brain <id>`.
/// Being the same app, they share its permissions, settings and sign-ins.
@MainActor
enum BuiltInBrain {
    static let playr = tool(YTMusicTool.toolManifest)

    static func tool(_ manifest: ShelfToolManifest) -> BrainTool {
        BrainTool(
            manifest: manifest,
            source: .program(Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0]), args: ["--brain", manifest.id]),
            dataFolder: ShelfPaths.support.appendingPathComponent("ToolData/\(manifest.id)", isDirectory: true)
        )
    }

    static func run(_ id: String) -> Never {
        ShelfLogger.shared.sendToStderrOnly()
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        AppDelegate.installEditMenu()
        switch id {
        case YTMusicTool.toolManifest.id: PlayrBrain.startBrain()
        default: exit(2)
        }
        app.run()
        exit(0)
    }
}
