import Foundation

@main
final class Timr: SlopTool {
    @Saved("name") var name = ""
    @Saved("minutes") var minutes = 5.0
    @Saved("startedAt") var startedAt: Date? = nil
    @Live var showChecks = false
    private var ticker: Timer?

    private var endsAt: Date? { startedAt?.addingTimeInterval(minutes * 60) }

    var accepts: Set<SlopInput> { [.text] }

    var body: [UI] {
        Row(spacing: 18) {
            if let startedAt, let endsAt {
                CountdownDial(from: startedAt, until: endsAt).tint(.orange)
            } else {
                Dial(1, "\(Int(minutes)):00").tint(.orange)
            }
            Column(spacing: 10, align: .leading) {
                TextBox("What's it for?", name) { self.name = $0 }
                Row {
                    Slider(minutes, in: 1...60, step: 1) { self.minutes = $0 }.disabled(startedAt != nil)
                    Text("\(Int(minutes)) min").style(.number)
                }
                Row {
                    if startedAt == nil {
                        Button("Start", symbol: "play.fill") { self.startedAt = Date(); self.watch() }.tint(.orange)
                    } else {
                        Button("Stop", symbol: "stop.fill") { self.stop() }.tint(.red)
                    }
                    Spacer()
                    IconButton("ladybug", "Trial checks") { self.showChecks.toggle() }
                }
            }
        }
        if showChecks {
            Card {
                Row {
                    Text("Crash this tool's brain. The shelf should carry on.").style(.caption)
                    Spacer()
                    Button("Crash") { fatalError("Deliberate trial crash") }.tint(.red)
                }
                Row {
                    Text("Freeze it. The shelf should notice and offer a restart.").style(.caption)
                    Spacer()
                    Button("Freeze") { while true { sleep(1) } }.tint(.red)
                }
            }
        }
    }

    func started() { watch() }
    func dropped(text: String) { name = String(text.prefix(60)) }
    func opened() { if startedAt == nil { badge = nil } }

    private func stop() {
        startedAt = nil
        badge = nil
        watch()
    }

    /// Only the badge needs a tick. The shelf animates the dial.
    private func watch() {
        ticker?.invalidate()
        busy = startedAt != nil
        guard startedAt != nil else { return }
        tick()
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func tick() {
        guard let endsAt else { return }
        let left = Int(endsAt.timeIntervalSinceNow.rounded(.up))
        if left > 0 {
            badge = SlopBadge(kind: "live", text: String(format: "%d:%02d", left / 60, left % 60))
        } else {
            stop()
            badge = SlopBadge(kind: "done")
            notify(name.isEmpty ? "Time's up" : "\(name): time's up")
        }
    }
}
