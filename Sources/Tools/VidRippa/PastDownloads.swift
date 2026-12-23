import Foundation

/// A finished download, remembered so its file can be found again. Forgetting one never touches the file.
struct PastDownload: Codable, Equatable {
    let id: UUID
    let title: String
    /// Such as "1:30–1:40" when only part was saved
    let part: String?
    let path: String

    static let most = 10

    @MainActor
    init(_ job: DownloadJob, file: URL) {
        id = job.id
        title = job.plan.title
        part = job.req.start.map { "\(VidRippaFormat.fmtClock($0))–\(job.req.end.map(VidRippaFormat.fmtClock) ?? "end")" }
        path = file.path
    }
    var exists: Bool { FileManager.default.fileExists(atPath: path) }
}
