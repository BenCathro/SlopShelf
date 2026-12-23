import Foundation

// The rules of the game. Nothing here is special to Slop Shelf.

enum Taste: String, Codable, CaseIterable { case salty, smoky, sweet, spicy }

struct Ingredient: Codable {
    var id = ""
    let emoji: String, name: String, tastes: [Taste: Int]
    var hint: String { tastes.isEmpty ? "No taste at all" : tastes.sorted { $0.key.rawValue < $1.key.rawValue }.map { "\($0.value > 1 ? "very " : "")\($0.key.rawValue)" }.joined(separator: ", ").capitalized }

    static let pantry: [Ingredient] = [
        .init(emoji: "🥓", name: "Bacon", tastes: [.salty: 1, .smoky: 2]), .init(emoji: "🧀", name: "Old Cheese", tastes: [.salty: 2]),
        .init(emoji: "🌶️", name: "Chilli", tastes: [.spicy: 2]), .init(emoji: "🍯", name: "Honey", tastes: [.sweet: 2]),
        .init(emoji: "🍌", name: "Banana", tastes: [.sweet: 1]), .init(emoji: "🫚", name: "Ginger", tastes: [.spicy: 1, .sweet: 1]),
        .init(emoji: "🪵", name: "Log", tastes: [.smoky: 2]), .init(emoji: "🧦", name: "Sock", tastes: [.salty: 1]),
        .init(emoji: "🍄", name: "Mushroom", tastes: [.smoky: 1]), .init(emoji: "🥔", name: "Potato", tastes: [:])
    ]
    /// The same name always tastes the same.
    static func mystery(_ name: String) -> Ingredient {
        let sum = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return .init(emoji: "🎁", name: String(name.prefix(40)), tastes: [Taste.allCases[sum % 4]: 1 + sum / 4 % 2])
    }
}

struct Order: Codable {
    var customer: String, want: Taste, avoid: Taste
    var words: String { "“Something \(want.rawValue), please. Not \(avoid.rawValue)!”" }
    static func random() -> Order {
        let two = Taste.allCases.shuffled()
        return Order(customer: ["🧐", "👵", "🤠", "🧛", "👨‍🚀", "🐸"].randomElement()!, want: two[0], avoid: two[1])
    }
}

enum Smell { case raw, warm, perfect, smoky, burnt
    var words: String {
        switch self {
        case .raw: return "Smells of nothing yet"
        case .warm: return "Getting there…"
        case .perfect: return "Smells delicious!"
        case .smoky: return "Is that smoke?"
        case .burnt: return "It's on fire"
        }
    }
}

/// Dates rather than a running count, so it carries on correctly after the tool has been stopped.
struct Cook: Codable {
    static let boilTime = 6.0
    let start: Date, seconds: Double, boilsAt: Date
    var calmed = false, warned = false, spilt = false

    init(heat: Double, slow: Bool) {
        start = Date()
        seconds = (slow ? 90 : 24) / heat * Double.random(in: 0.85...1.15)
        boilsAt = start.addingTimeInterval(seconds * Double.random(in: 0.3...0.5))
    }
    /// 1 is just right.
    var done: Double { Date().timeIntervalSince(start) / seconds }
    var isBoilingOver: Bool { !calmed && Date() >= boilsAt && Date() < boilsAt.addingTimeInterval(Self.boilTime) }
    var smell: Smell {
        switch done {
        case ..<0.6: return .raw
        case ..<0.9: return .warm
        case ..<1.2: return .perfect
        case ..<1.5: return .smoky
        default: return .burnt
        }
    }
}

struct Dish: Codable {
    var name: String, emoji: String, stars: Int, verdict: String
    let ingredients: [String]

    init(order: Order, pot: [Ingredient], cook: Cook) {
        func total(_ t: Taste) -> Int { pot.reduce(0) { $0 + ($1.tastes[t] ?? 0) } }
        let smell = cook.smell, wanted = total(order.want), unwanted = total(order.avoid)
        var score = min(wanted, 4) / 2 + (unwanted == 0 ? 1 : 0) + (smell == .perfect ? 2 : smell == .raw || smell == .burnt ? 0 : 1)
        var says = wanted < 2 ? "“I said \(order.want.rawValue)!”" : unwanted > 0 ? "“I can taste something \(order.avoid.rawValue).”" : "“Just what I ordered.”"
        if smell == .raw { score = min(score, 1); says += " It's still raw." }
        if smell == .burnt { score = min(score, 1); says += " It's burnt to a crisp." }
        if cook.spilt { score = max(score - 1, 0); says += " Half of it boiled over." }
        stars = score
        verdict = says
        emoji = smell == .burnt ? "🪨" : smell == .raw ? "🥶" : score >= 4 ? "🍛" : "🥣"
        name = "\(order.want.rawValue.capitalized) \(["Slop", "Stew", "Surprise", "Gruel"].randomElement()!)"
        ingredients = pot.map { "\($0.emoji) \($0.name)" }
    }
    var recipe: String { "\(name)\n\(String(repeating: "★", count: stars))\(String(repeating: "☆", count: 5 - stars))\n\n\(ingredients.joined(separator: "\n"))\n\n\(verdict)\n" }
}
