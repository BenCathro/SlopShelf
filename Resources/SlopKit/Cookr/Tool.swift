import AVFoundation
import Foundation

// Cookr is a small game, here to show how the parts of a Slop Shelf tool are used. Copy only what your tool needs.
//
//   A  Remembering things          E  Dropping files, text and links in
//   B  Drawing the screen          F  Making a file, dragging it out, sharing it
//   C  Settings and menu bar       G  Asking before something is lost
//   D  Working while closed        H  Permissions: see Extras.swift

@main
final class Cookr: SlopTool {
    enum Stage: String, Codable { case choosing, cooking, served }

    // A. `@Saved` survives sleeping, quitting and crashes, so a pot left on the stove is still there afterwards.
    //    `@Live` is for passing things: it redraws the screen but is forgotten.
    @Saved("stage") var stage = Stage.choosing
    @Saved("order") var order = Order.random()
    @Saved("pot") var pot: [Ingredient] = []
    @Saved("heat") var heat = 2.0
    @Saved("cook") var cook: Cook? = nil
    @Saved("dish") var dish: Dish? = nil
    @Saved("best") var best = 0
    @Saved("sound") var sound = true
    @Saved("slow") var slow = false
    @Live var smell = Smell.raw
    @Live var problem = ""

    // Used by Extras.swift
    @Live var note = ""
    @Live var macSaidNo: SlopPermission? = nil
    @Live var listening = false
    @Live var filming = false
    @Live var frame = -1
    var player: AVAudioPlayer?
    private var ticker: Timer?

    // MARK: B. Drawing the screen

    var body: [UI] {
        if !problem.isEmpty { Banner(problem, tone: .error, onDismiss: { self.problem = "" }) }
        extrasNotes
        switch stage {
        case .choosing: choosing
        case .cooking: cooking
        case .served: served
        }
    }

    @UIBuilder private var choosing: [UI] {
        Row {
            Text(order.customer).size(26)
            Text(order.words).bold().lines(2).fill()
            if best > 0 { Tag("Best \(best)/5", symbol: "star.fill").tint(.yellow) }
            IconButton("arrow.triangle.2.circlepath", "Next customer") { self.order = .random() }
        }
        Grid(minWidth: 78, spacing: 6) {
            ForEach(Ingredient.pantry, key: \.name) { item in
                Tile(spacing: 1) {
                    Text(item.emoji).size(20)
                    Text(item.name).style(.caption).lines(1)
                }
                .help(item.hint)
                .onTap { self.add(item) }
            }
        }
        Card {
            if pot.isEmpty {
                Text("Pick up to four ingredients, or drop in any file, link or text.").style(.caption)
            } else {
                Row {
                    ForEach(pot, key: \.id) { item in
                        Tile { Text(item.emoji).size(20) }.width(64)
                            .help(item.name)
                            .onRemove("Take out \(item.name)") { self.pot.removeAll { $0.id == item.id } }
                            .menu {
                                Button("Take Out") { self.pot.removeAll { $0.id == item.id } }
                                Button("Copy Name") { self.copy(item.name) }
                            }
                    }
                    Spacer()
                }
            }
        }.compact().highlightsDrops()
        Row {
            Symbol("flame.fill").tint(heat > 2 ? .red : .orange)
            Slider(heat, in: 1...3, step: 1) { self.heat = $0 }.width(90).help("Hotter is quicker, but easier to burn")
            Text(["Low", "Medium", "High"][Int(heat) - 1]).style(.caption).width(48)
            Spacer()
            extrasButtons
            Button("Cook", symbol: "flame.fill") { self.start() }.tint(.orange).disabled(pot.isEmpty)
        }
    }

    @UIBuilder private var cooking: [UI] {
        if let cook {
            Row(spacing: 14) {
                Text("🍲").size(44)
                Column(spacing: 4, align: .leading) {
                    Text(smell.words).style(.title)
                    // The shelf moves this by itself. Never redraw on a timer just to change a clock.
                    Row { Stopwatch(from: cook.start).size(13); Text("Serve it when it smells right.").style(.caption) }
                }
                Spacer()
                Button("Serve", symbol: "bell.fill") { self.serve() }.tint(.green)
            }
            if cook.isBoilingOver {
                Card {
                    Row {
                        CountdownDial(from: cook.boilsAt, until: cook.boilsAt.addingTimeInterval(Cook.boilTime)).tint(.red).size(44)
                        Text("It's boiling over!").bold()
                        Spacer()
                        Button("Stir", symbol: "tornado") { self.calm() }
                        blowButton
                    }
                }.tint(.red)
            }
            Row {
                Spacer()
                Button("Tip It Out") { self.tipOut() }.plain()
            }
        }
    }

    @UIBuilder private var served: [UI] {
        if let dish {
            if frame >= 0 {
                platingUp(dish)
            } else {
                Row(spacing: 12) {
                    Text(dish.emoji).size(40)
                    Column(spacing: 3, align: .leading) {
                        TextBox("Name your dish", dish.name) { self.dish?.name = $0; self.writeCard() }
                        Text(String(repeating: "★", count: dish.stars) + String(repeating: "☆", count: 5 - dish.stars)).tint(.yellow).size(15)
                    }
                }
                Banner(dish.verdict, tone: dish.stars >= 4 ? .success : dish.stars >= 2 ? .info : .warning)
                Row {
                    Button("Recipe Card", symbol: "hand.draw.fill") {}.help("Drag it to Finder or any app").dragsOut([cardPath])
                    IconButton("square.and.arrow.up", "Share the recipe card") { self.writeCard(); self.share([self.cardPath]) }
                    IconButton("doc.on.doc", "Copy the recipe") { self.copy(dish.recipe) }
                    filmButtons(dish)
                    Spacer()
                    Button("Next", symbol: "arrow.right") { self.next() }.tint(.orange).returnKey()
                }
            }
        }
    }

    // MARK: C. Settings and menu bar

    var settings: [UI] {
        SettingRow("Kitchen Sounds") { Toggle("", sound) { self.sound = $0 } }
        SettingRow("Cooking Speed") { Choice("Cooking speed", ["Quick", "Slow"], selected: slow ? "Slow" : "Quick") { self.slow = $0 == "Slow" } }
        SettingRow("Best Score", detail: best == 0 ? "None yet" : "\(best) out of 5") {
            IconButton("trash", "Reset best score") {
                Task { if await self.confirm("Reset your best score?", "It goes back to nothing.", button: "Reset") { self.best = 0 } }
            }.disabled(best == 0)
        }
        SettingRow("Recipe Cards and Clips") { IconButton("folder", "Show in Finder") { self.open(self.dishes.path) } }
    }
    var menuBar: [UI] { if stage == .cooking { Button("Serve the Slop") { self.serve(); self.showTool() } } }
    var askBeforeQuitting: Bool { stage == .cooking || filming }
    var staysOpen: Bool { listening || filming }

    // MARK: D. Working while the shelf is closed

    func started() {
        if stage == .cooking { watch() }      // It was cooking when the tool last stopped
        writeCard()
    }
    func opened() { if stage != .cooking { badge = nil } }
    func stopping() { player?.stop() }

    private func start() {
        cook = Cook(heat: heat, slow: slow)
        stage = .cooking
        play("Pop")
        watch()
    }

    /// Only checks how it smells. The screen redraws when that changes, not on every tick.
    private func watch() {
        ticker?.invalidate()
        busy = stage == .cooking              // Without this, the tool is put to sleep soon after the shelf closes
        guard stage == .cooking else { return }
        smell = .raw
        badge = SlopBadge(kind: "live", text: "🍲")
        ticker = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func tick() {
        guard var now = cook else { return }
        if !now.calmed, !now.warned, now.isBoilingOver {
            now.warned = true
            cook = now
            notify("It's boiling over!", badge: SlopBadge(kind: "live", text: "🔥"))
        } else if now.warned, !now.calmed, !now.spilt, !now.isBoilingOver {
            now.spilt = true
            cook = now
        }
        guard now.smell != smell else { return }
        smell = now.smell
        if smell == .perfect { badge = SlopBadge(kind: "ready"); notify("Smells delicious. Serve it!"); play("Glass") }
        if smell == .burnt { badge = SlopBadge(kind: "failed"); notify("Something's burning", failed: true); play("Basso") }
    }

    func calm() {
        cook?.calmed = true
        play("Bottle")
    }

    private func serve() {
        guard let cook else { return }
        let made = Dish(order: order, pot: pot, cook: cook)
        dish = made
        best = max(best, made.stars)
        self.cook = nil
        stage = .served
        watch()
        badge = nil
        writeCard()
        if made.stars >= 4 { Task { await self.plateUp() } }
    }

    private func next() {
        (dish, clip, pot, order, stage) = (nil, nil, [], .random(), .choosing)
    }

    // MARK: E. Dropping things in

    var accepts: Set<SlopInput> { [.files, .text, .urls] }
    func dropped(files: [String]) { files.forEach { add(.mystery(($0 as NSString).lastPathComponent)) } }
    func dropped(text: String) { add(.mystery(URL(string: text)?.host ?? text)) }

    func add(_ item: Ingredient) {
        guard stage == .choosing else { return }
        guard pot.count < 4 else { problem = "The pot's full. Take something out first."; return }
        var item = item
        item.id = UUID().uuidString
        pot.append(item)
        play("Pop")
    }

    // MARK: F. Making a file

    /// `folder` belongs to this tool, so it needs no permission. To save elsewhere, use `chooseFolder()`.
    var dishes: URL { folder.appendingPathComponent("Dishes", isDirectory: true) }
    private var cardPath: String { dishes.appendingPathComponent("Recipe Card.txt").path }
    private func writeCard() {
        do {
            try FileManager.default.createDirectory(at: dishes, withIntermediateDirectories: true)
            if let dish { try dish.recipe.write(toFile: cardPath, atomically: true, encoding: .utf8) }
        } catch { problem = "Couldn't save the recipe card. \(error.localizedDescription)" }
    }

    // MARK: G. Asking before something is lost

    private func tipOut() {
        Task {
            guard await confirm("Tip it all out?", "The customer will have to wait while you start again.", button: "Tip It Out"), stage == .cooking else { return }
            (cook, pot, stage) = (nil, [], .choosing)
            watch()
            badge = nil
        }
    }

    func play(_ name: String) {
        guard sound else { return }
        player = try? AVAudioPlayer(contentsOf: URL(fileURLWithPath: "/System/Library/Sounds/\(name).aiff"))
        player?.play()
    }
}
