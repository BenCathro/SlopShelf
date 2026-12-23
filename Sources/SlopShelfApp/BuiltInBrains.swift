import AppCleanseTool
import AppKit
import DropZoneTool
import ShelfBrains
import ShelfCore
import ShelfUI
import ShortcutsPickerTool
import SlopKit
import SlopperTool
import SwiftUI
import VidRippaTool
import YTMusicTool

/// Built-in tools, each running as a separate program. They all use the app's own code, started with `--brain <id>`.
/// Being the same app, they share its permissions, settings and sign-ins.
@MainActor
enum BuiltInBrain {
    static let playr = tool(YTMusicTool.toolManifest)
    static let droppr = tool(DropZoneTool.toolManifest, permissions: DropZoneTool.permissions, match: DropZoneTool.match) { AnyView(DropprIconView(size: $0)) }

    static let vidrippr = tool(VidRippaTool.toolManifest, permissions: VidRippaTool.permissions, match: VidRippaTool.match) { AnyView(VidRipprIconView(size: $0)) }
    static let deletr = tool(AppCleanseTool.toolManifest, permissions: AppCleanseTool.permissions, match: AppCleanseTool.match) { AnyView(DeletrIconView(size: $0)) }
    static let shortcuttr = tool(ShortcutsPickerTool.toolManifest, match: ShortcutsPickerTool.match)

    static func sloppr(previews: ToolPreviews) -> BrainTool {
        let t = tool(SlopprBrain.manifest, icon: { AnyView(SlopprIconView(size: $0)) })
        t.previews = previews
        return t
    }

    static func tool(
        _ manifest: ShelfToolManifest, permissions: [ShelfPermissionRequirement] = [],
        match: ((ShelfInput) -> ShelfInputMatch)? = nil, icon: ((CGFloat) -> AnyView)? = nil
    ) -> BrainTool {
        BrainTool(
            // Everything being tried out starts switched on
            manifest: ShelfConfig.isTrial ? manifest.enabledByDefault : manifest,
            source: .program(program(for: manifest), args: ["--brain", manifest.id]),
            dataFolder: ShelfPaths.support.appendingPathComponent("ToolData/\(manifest.id)", isDirectory: true),
            icon: icon, permissions: permissions, match: match
        )
    }

    /// The app holds a small program for each tool, so each has its own name in Activity Monitor.
    static var programNames: [String] { all.map { BrainBuilder.programName($0.name) } }
    private static let all = [YTMusicTool.toolManifest, VidRippaTool.toolManifest, DropZoneTool.toolManifest, AppCleanseTool.toolManifest, ShortcutsPickerTool.toolManifest, SlopprBrain.manifest]
    private static func program(for manifest: ShelfToolManifest) -> URL {
        let shelf = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
        let own = shelf.deletingLastPathComponent().appendingPathComponent(BrainBuilder.programName(manifest.name))
        return FileManager.default.isExecutableFile(atPath: own.path) ? own : shelf
    }

    static func run(_ id: String) -> Never {
        ShelfLogger.shared.sendToStderrOnly()
        switch id {
        case YTMusicTool.toolManifest.id:
            // Playr has a window of its own, so it needs the full app machinery
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            AppDelegate.installEditMenu()
            ShelfEventForwarder.shared.install()
            PlayrBrain.startBrain()
            app.run()
        case DropZoneTool.toolManifest.id: DropprBrain.main()
        case VidRippaTool.toolManifest.id: VidRipprBrain.main()
        case AppCleanseTool.toolManifest.id: DeletrBrain.main()
        case ShortcutsPickerTool.toolManifest.id: ShortcuttrBrain.main()
        case SlopprBrain.manifest.id:
            SlopprBrain.builtIn = all.filter { $0.id != id }
            SlopprBrain.main()
        default: break
        }
        exit(2)
    }
}

/// macOS sees Playr's program as a second Slop Shelf, so "quit" and "open" requests meant for the shelf can arrive here. Pass them on.
@MainActor private final class ShelfEventForwarder: NSObject {
    static let shared = ShelfEventForwarder()

    func install() {
        // Afterwards, because launching puts in the standard handlers
        NotificationCenter.default.addObserver(forName: NSApplication.didFinishLaunchingNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                Self.shared.takeOwnName()
                for id in [kAEQuitApplication, kAEReopenApplication] {
                    NSAppleEventManager.shared().setEventHandler(Self.shared, andSelector: #selector(Self.passOn(_:reply:)), forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(id))
                }
            }
        }
    }

    /// Activity Monitor would otherwise call this “Slop Shelf”. There is no public way to change it, so carry on without if this one goes.
    private func takeOwnName() {
        typealias Current = @convention(c) () -> CFTypeRef?
        typealias SetItem = @convention(c) (Int32, CFTypeRef, CFString, CFString, UnsafeMutableRawPointer?) -> OSStatus
        guard let services = CFBundleGetBundleWithIdentifier("com.apple.LaunchServices" as CFString),
              let current = CFBundleGetFunctionPointerForName(services, "_LSGetCurrentApplicationASN" as CFString),
              let setItem = CFBundleGetFunctionPointerForName(services, "_LSSetApplicationInformationItem" as CFString),
              let key = CFBundleGetDataPointerForName(services, "_kLSDisplayNameKey" as CFString),
              let app = unsafeBitCast(current, to: Current.self)() else { return }
        let name = BrainBuilder.programName(YTMusicTool.toolManifest.name)
        _ = unsafeBitCast(setItem, to: SetItem.self)(-2, app, key.load(as: CFString.self), name as CFString, nil)
    }

    @objc private func passOn(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        // Someone ending Playr itself. The shelf then starts it afresh.
        if event.eventID == kAEQuitApplication, let sender = event.attributeDescriptor(forKeyword: keySenderPIDAttr)?.int32Value,
           NSRunningApplication(processIdentifier: sender)?.bundleIdentifier == "com.apple.ActivityMonitor" { exit(1) }
        let shelf = getppid()
        // The shelf has already gone, so there is nothing to pass it to
        guard shelf > 1 else { exit(0) }
        let copy = NSAppleEventDescriptor(eventClass: event.eventClass, eventID: event.eventID, targetDescriptor: NSAppleEventDescriptor(processIdentifier: shelf),
                                          returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        do { try copy.sendEvent(options: [.noReply, .canInteract], timeout: 5) } catch {
            shelfLog("Couldn't pass a request on to the shelf: \(error.localizedDescription)", category: "Brains")
        }
    }
}

private extension ShelfToolManifest {
    var enabledByDefault: ShelfToolManifest {
        ShelfToolManifest(id: id, name: name, tagline: tagline, details: details, symbol: symbol, category: category, accent: accent, maturity: maturity,
                          preferredSize: preferredSize, inPicker: inPicker, defaultEnabled: true, defaultPinned: defaultPinned, version: version)
    }
}
