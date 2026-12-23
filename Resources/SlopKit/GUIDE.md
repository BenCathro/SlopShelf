# Writing a Slop Shelf tool

A tool is one small Swift program, its "brain". It describes what should be on screen and Slop Shelf draws it, so every
tool matches the shelf and a crash never affects anything else. You never draw, style or open windows yourself.

## Files

- `Tool.swift`: the code. You can add more `.swift` files beside it.
- `tool.json`: the name, tagline, SF Symbol and accent colour. Change those freely, but leave `id`, `kind` and `entrypoint` alone.

Slop Shelf rebuilds the tool about a second after you save. If your change doesn't compile, it keeps showing the last
version that worked.

## Example

```swift
import Foundation

@main
final class Counter: SlopTool {
    @Saved("count") var count = 0        // remembered for next time
    @Live var busyNow = false            // redraws when changed, forgotten when the tool stops

    var body: [UI] {
        Row {
            Text("Count: \(count)").style(.title)
            Spacer()
            Button("Add One", symbol: "plus") { self.count += 1 }.tint(.blue)
        }
    }
}
```

Use `self.` inside actions. Everything runs on the main actor: do slow work in a `Task` with `await`, never block.
A tool that doesn't answer for 4 seconds is shown as "not responding".

## What can go on screen

- Layout: `Column(spacing:align:)`, `Row`, `Card`, `Grid(minWidth:)`, `Tile`, `ScrollList(height:)`, `Strip` (scrolls sideways), `Spacer()`, `Divider()`
- Lists: `ForEach(items, key: { $0.id }) { item in … }`. Keys must be unique.
- Showing: `Text`, `Symbol("sf.symbol")`, `Banner("…", tone: .info/.success/.warning/.error)`, `Progress(0.4)` or `Progress(nil)`,
  `Dial(0.4, "40%")`, `CountdownDial(from:until:)`, `Countdown(until:)`, `Stopwatch(from:)`, `Picture("https://… or /path")`, `FileIcon("/path")`, `Equaliser(playing:)`
- Controls: `Button("Title", symbol:) { }`, `IconButton("sf.symbol", "Spoken name") { }`, `TextBox("Prompt", text, onSubmit:) { }`,
  `Toggle("Title", on) { }`, `Slider(value, in: 0...1, step:) { }`, `Choice("Name", options, selected:) { }`, `Pills(options, selected:) { }`,
  `PlaybackBar(position:at:duration:playing:) { }`, `DropArea("Drop files here", detail:, release:)`
- Changes to any of them: `.tint(.blue)`, `.style(.title/.body/.caption/.number/.mono)`, `.size(20)`, `.width(60)`, `.lines(1)`, `.disabled(true)`,
  `.bold()`, `.cutMiddle()`, `.help("…")`, `.key("…")`, `.onRemove("…") { }` (a small cross on hover), `.onTap { }`, `.menu { Button("…") { } }` (right-click), `.dragsOut([path]) { }`

Countdowns, stopwatches and playback bars move by themselves, so don't redraw on a timer.

## Other parts you can add

```swift
var settings: [UI] { SettingRow("Sound") { Toggle("", sound) { self.sound = $0 } } }   // Slop Shelf's Settings page
var accepts: Set<SlopInput> { [.files, .text, .urls] }    // what can be dropped on the shelf
var links: [String] { ["example.com"] }                   // links that always belong to this tool
var menuBar: [UI] { Button("Do It") { self.go() } }       // Slop Shelf's menu bar menu
var menuBarTitle: String? { "42%" }
var askBeforeQuitting: Bool { saving }

func started() {}                    // the brain has just started
func opened() {}                     // the user is looking at the tool
func closed() {}
func dropped(files: [String]) {}
func dropped(text: String) {}        // text or a link
func stopping() {}                   // last chance to tidy up
```

You can call: `badge = SlopBadge(kind: "live", text: "3:20")` (kinds: live, recording, progress with `value`, ready, done, failed; `nil` clears),
`notify("Done")`, `open(pathOrLink)`, `reveal([path])`, `share([path])`, `copy("text")`, `closeShelf()`, `log("…")`,
`await chooseFiles()`, `await chooseFolder()`, `await confirm("Title", "Detail", button: "Delete")`, and `folder` for the tool's own files.

Set `busy = true` while work must continue with the shelf closed, such as a running timer. Otherwise the brain is stopped
after a minute to save memory and started again when needed. `@Saved` values survive that; `@Live` values don't.

## Rules

- Keep it small: about 460 points wide, two to four main controls, and anything set once in `settings`.
- Plain, short wording. Buttons say what they do.
- Any Apple framework that works without a window is fine. No windows, no `NSApplication`, no SwiftUI, no packages.
- Work on copies of the user's files. Ask with `confirm` before deleting or replacing anything.
- Never put passwords, keys or the user's personal folder path in the code.
