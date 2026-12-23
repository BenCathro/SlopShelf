import Foundation

/// Finds and stops every program a brain has started.
///
/// Each brain leads its own Unix session, a label macOS copies to everything the brain launches. The label stays after
/// the brain has crashed, when nothing else connects its helpers to it. macOS doesn't reuse the number while any are left.
public enum SlopSession {
    public static func members(of leader: Int32) -> Set<Int32> {
        guard leader > 1 else { return [] }
        var pids = [Int32](repeating: 0, count: 8192)
        let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        var found = Set<Int32>()
        func add(_ pid: Int32) {
            guard pid > 1, pid != leader, !found.contains(pid), isRunning(pid) else { return }
            found.insert(pid)
            // A helper may have put its own helpers in a new session
            children(of: pid).forEach(add)
        }
        for pid in pids.prefix(max(0, Int(n))) where getsid(pid) == leader { add(pid) }
        children(of: leader).forEach(add)
        return found
    }

    /// Asks each helper to stop, then insists. Returns once they have gone.
    public static func stopMembers(of leader: Int32, grace: Double) {
        var left = members(of: leader)
        guard !left.isEmpty else { return }
        if grace > 0 {
            left.forEach { kill($0, SIGTERM) }
            let end = Date().addingTimeInterval(grace)
            while Date() < end, !left.isEmpty {
                usleep(20_000)
                left = members(of: leader)
            }
        }
        // Again, in case one was starting another as it was stopped
        for _ in 0..<50 where !left.isEmpty {
            left.forEach { kill($0, SIGKILL) }
            usleep(10_000)
            left = members(of: leader)
        }
    }

    private static func isRunning(_ pid: Int32) -> Bool {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size && info.pbi_status != UInt32(SZOMB)
    }

    private static func children(of pid: Int32) -> [Int32] {
        var list = [Int32](repeating: 0, count: 1024)
        let n = proc_listchildpids(pid, &list, Int32(list.count * MemoryLayout<Int32>.size))
        return list.prefix(max(0, min(Int(n), list.count))).filter { $0 > 1 }
    }
}
