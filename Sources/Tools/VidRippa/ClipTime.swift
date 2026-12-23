import Foundation
import ShelfUI

/// A time as the digits typed into a clock, so 0105 is 1 minute 5 seconds.
public struct ClipTime: Equatable, Sendable {
    public var digits = ""

    public init(_ digits: String = "") { self.digits = digits }
    public init(seconds: Double?) {
        guard let seconds else { return }
        let t = Int(seconds.rounded())
        digits = t < 3600 ? String(format: "%02d%02d", t / 60, t % 60) : String(format: "%02d%02d%02d", t / 3600, t % 3600 / 60, t % 60)
    }

    /// Nil when nothing is typed.
    public var total: Double? {
        guard let n = Int(digits) else { return nil }
        return Double(n / 10000 * 3600 + n / 100 % 100 * 60 + n % 100)
    }
    var problem: String? {
        guard let n = Int(digits) else { return nil }
        if n % 100 > 59 { return "Seconds only go up to 59." }
        return n >= 10000 && n / 100 % 100 > 59 ? "Minutes only go up to 59." : nil
    }
    public func clock(_ places: Int) -> String { ClockEntry.clock(digits, places: places) }
}

/// The part of a video to save, checked and put into words so a slip is easy to spot before downloading.
public enum ClipChoice: Equatable, Sendable {
    case nothing
    /// Doesn't make sense yet, but there are digits still to come
    case unfinished(String)
    case wrong(String)
    case part(start: Double, end: Double?, words: String)

    public init(from: ClipTime, to: ClipTime, length: Double, places: Int = 4) {
        if from.total == nil, to.total == nil { self = .nothing; return }
        let start = from.total ?? 0, end = to.total, clock = VidRippaFormat.fmtClock
        let typing = [from, to].contains { !$0.digits.isEmpty && $0.digits.count < places }
        func not(_ why: String) -> ClipChoice { typing ? .unfinished(why) : .wrong(why) }
        if let problem = from.problem ?? to.problem { self = not(problem); return }
        if length > 0, max(start, end ?? 0) > length.rounded(.up) || start >= length {
            self = not("This video is only \(clock(length)) long.")
        } else if let end, end <= start {
            self = not("The end has to be after the start.")
        } else {
            let lasts = (end ?? length) - start
            self = .part(start: start, end: end, words: "Saves \(clock(start)) to \(end.map(clock) ?? "the end")" + (lasts > 0 ? ", which is \(Self.spoken(lasts))" : ""))
        }
    }

    static func spoken(_ length: Double) -> String {
        let t = Int(length.rounded()), units = [(t / 3600, "hour"), (t % 3600 / 60, "minute"), (t % 60, "second")]
        let words = units.filter { $0.0 > 0 }.map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }
        return words.isEmpty ? "under a second" : words.joined(separator: " ")
    }
}
