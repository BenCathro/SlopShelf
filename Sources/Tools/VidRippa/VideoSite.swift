import Foundation

/// The sites VidRippr recognises by their links. Anything else can still be pasted or dropped, and yt-dlp decides whether it can read it.
public enum VideoSite {
    public struct Link: Equatable, Sendable {
        public let site: String
        /// False for posts that are often only text or photos, so copying one doesn't bring VidRippr forward.
        public let surelyVideo: Bool
    }

    public static func link(_ text: String) -> Link? {
        guard let url = URLComponents(string: text), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host?.lowercased() else { return nil }
        let parts = url.path.lowercased().split(separator: "/").map(String.init)
        func on(_ domains: String...) -> Bool { domains.contains { host == $0 || host.hasSuffix("." + $0) } }
        /// True for `/name/something`
        func has(_ names: String...) -> Bool { parts.dropLast().contains(where: names.contains) }
        func found(_ site: String, sure: Bool, maybe: Bool = false) -> Link? {
            sure || maybe ? Link(site: site, surelyVideo: sure) : nil
        }

        if VidRippaFormat.isYouTube(text) { return Link(site: "YouTube", surelyVideo: true) }
        if on("instagram.com") { return found("Instagram", sure: has("reel", "reels", "tv"), maybe: has("p")) }
        if on("vm.tiktok.com", "vt.tiktok.com") { return found("TikTok", sure: !parts.isEmpty) }
        if on("tiktok.com") { return found("TikTok", sure: has("video", "t")) }
        if on("fb.watch") { return found("Facebook", sure: !parts.isEmpty) }
        if on("facebook.com") {
            let hasID = url.queryItems?.contains { $0.name == "v" && $0.value?.isEmpty == false } == true
            let shared = parts.count >= 3 && parts[0] == "share" && ["v", "r"].contains(parts[1])
            return found("Facebook", sure: has("videos", "reel") || shared || (hasID && ["watch", "video.php"].contains(parts.first ?? "")))
        }
        if on("v.redd.it") { return found("Reddit", sure: !parts.isEmpty) }
        if on("reddit.com") { return found("Reddit", sure: false, maybe: has("comments", "s")) }
        if on("x.com", "twitter.com") { return found("X", sure: false, maybe: has("status")) }
        if on("vimeo.com") { return found("Vimeo", sure: parts.contains { $0.count >= 5 && $0.allSatisfy(\.isNumber) }) }
        if on("dai.ly") { return found("Dailymotion", sure: !parts.isEmpty) }
        if on("dailymotion.com") { return found("Dailymotion", sure: has("video")) }
        return nil
    }

    /// The name to show for a video that has been looked up.
    public static func name(_ info: MediaJSON) -> String {
        let key = mediaStr(info, "extractor_key").lowercased()
        let known = ["youtube": "YouTube", "instagram": "Instagram", "tiktok": "TikTok", "facebook": "Facebook", "reddit": "Reddit",
                     "twitter": "X", "vimeo": "Vimeo", "dailymotion": "Dailymotion"]
        if let match = known.first(where: { key.hasPrefix($0.key) }) { return match.value }
        let domain = mediaStr(info, "webpage_url_domain")
        return domain.isEmpty ? "the site" : domain
    }
}
