import Foundation

#if canImport(Darwin)
    import Darwin
#endif

/// The helper's parent PIDs, nearest first. The app uses the chain to find
/// the Rafu terminal whose shell started the agent.
///
/// Only PIDs and, for `nearestAncestor(named:limit:)`, the short process
/// name are read (`proc_bsdinfo.pbi_name`, else `pbi_comm`), for one compare
/// with a fixed name. No command line, no environment, no executable path.
enum ProcessAncestry {
    static func parentChain(limit: Int) -> [Int32] {
        var chain: [Int32] = []
        var pid = getppid()
        var visited = Set<pid_t>()
        while chain.count < limit, pid > 1, visited.insert(pid).inserted {
            chain.append(Int32(pid))
            guard let parent = info(of: pid)?.parent else { break }
            pid = parent
        }
        return chain
    }

    /// The nearest ancestor whose process name is `name`, within `limit`
    /// steps; `nil` when none is.
    static func nearestAncestor(named name: String, limit: Int) -> Int32? {
        nearestAncestor(limit: limit) { $0 == name }
    }

    /// The nearest ancestor whose process name `matches` accepts, within
    /// `limit` steps; `nil` when none is. `grok`'s kernel name carries its
    /// version (`agent-host-2.0.13-macos-aarch64`), so its rule is a prefix.
    static func nearestAncestor(limit: Int, matching matches: (String) -> Bool) -> Int32? {
        var pid = getppid()
        var steps = 0
        var visited = Set<pid_t>()
        while steps < limit, pid > 1, visited.insert(pid).inserted {
            guard let info = info(of: pid) else { return nil }
            if matches(info.name) { return Int32(pid) }
            pid = info.parent
            steps += 1
        }
        return nil
    }

    #if canImport(Darwin)
        private static func info(of pid: pid_t) -> (parent: pid_t, name: String)? {
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
            let long = withUnsafeBytes(of: info.pbi_name) { cString($0) }
            let short = withUnsafeBytes(of: info.pbi_comm) { cString($0) }
            return (pid_t(info.pbi_ppid), long.isEmpty ? short : long)
        }

        /// The bytes up to the first NUL, as UTF-8.
        private static func cString(_ bytes: UnsafeRawBufferPointer) -> String {
            let end = bytes.firstIndex(of: 0) ?? bytes.count
            return String(decoding: bytes[..<end], as: UTF8.self)
        }
    #else
        private static func info(of pid: pid_t) -> (parent: pid_t, name: String)? { nil }
    #endif
}
