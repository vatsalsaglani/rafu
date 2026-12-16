import Darwin
import Foundation

/// Which session a `grok` window shows. Each `grok` 2.0.21 process holds
/// one open file `~/.grok/agent-host/session-leases/<session id>.lock` for
/// the session on its screen; a `grok --resume <id>` window holds the lease
/// of the resumed session only. All daemons share one session store and
/// list each other's sessions, so the open lease of the process is the
/// binding, never a row count, a folder or recency.
///
/// Rafu reads the open files of the process, never the folder: another
/// process of the user can make a file with a lease name, but it cannot put
/// that file into the open files of the `grok` process.
public nonisolated enum GrokSessionLease {
    public enum Result: Equatable, Sendable {
        case one(String)
        case none
        case many
    }

    /// The lease among `openPaths`. A lease path is exactly
    /// `<home>/.grok/agent-host/session-leases/<id>.lock` with a lower-case
    /// UUID as `<id>` and no further folder. Two descriptors of one file
    /// count once.
    public static func resolve(openPaths: [String], home: String) -> Result {
        let prefix = GrokDaemonSchema.leaseDirectory(home: home)
        var ids: Set<String> = []
        for path in openPaths where path.hasPrefix(prefix) && path.hasSuffix(".lock") {
            let name = path.dropFirst(prefix.count).dropLast(".lock".count)
            guard isLowercaseUUID(name) else { continue }
            ids.insert(String(name))
        }
        guard let first = ids.first else { return .none }
        return ids.count == 1 ? .one(first) : .many
    }

    /// 36 characters, `8-4-4-4-12`, digits and `a` to `f`.
    static func isLowercaseUUID(_ text: Substring) -> Bool {
        let bytes = Array(text.utf8)
        guard bytes.count == 36 else { return false }
        for (index, byte) in bytes.enumerated() {
            if [8, 13, 18, 23].contains(index) {
                guard byte == UInt8(ascii: "-") else { return false }
            } else {
                guard
                    (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
                        || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains(byte)
                else { return false }
            }
        }
        return true
    }
}

/// The open file paths of a process of this user, read in-process with
/// `libproc` (no `lsof`, no helper process). The calls do not block, but
/// they walk the descriptor table: run them off the main actor.
public nonisolated enum ProcessOpenFiles {
    /// Above this many descriptors the read fails.
    public static let maximumDescriptors = 4_096
    /// Room for descriptors opened between the size call and the list call.
    static let growthAllowance = 16

    /// The paths of the open vnode descriptors of `processID`, or `nil` when
    /// the process is gone, not readable, or has too many descriptors. A
    /// descriptor closed between the two calls is skipped.
    public static func paths(processID: Int32) -> [String]? {
        guard processID > 0 else { return nil }
        let needed = proc_pidinfo(processID, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else { return nil }
        let stride = MemoryLayout<proc_fdinfo>.stride
        let capacity = Int(needed) / stride + growthAllowance
        guard capacity <= maximumDescriptors + growthAllowance else { return nil }
        var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: capacity)
        let filled = descriptors.withUnsafeMutableBytes { raw in
            proc_pidinfo(processID, PROC_PIDLISTFDS, 0, raw.baseAddress, Int32(raw.count))
        }
        guard filled > 0 else { return nil }
        let count = Int(filled) / stride
        guard count <= maximumDescriptors else { return nil }
        var paths: [String] = []
        let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
        for descriptor in descriptors.prefix(count)
        where descriptor.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
            var info = vnode_fdinfowithpath()
            let result = proc_pidfdinfo(
                processID, descriptor.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, size)
            guard result == size else { continue }
            let path = withUnsafeBytes(of: &info.pvip.vip_path) { raw -> String in
                let bytes = raw.bindMemory(to: UInt8.self)
                let length = bytes.firstIndex(of: 0) ?? bytes.count
                return String(decoding: bytes.prefix(length), as: UTF8.self)
            }
            if path.hasPrefix("/") { paths.append(path) }
        }
        return paths
    }
}

/// This user's home folder as the kernel resolves paths: `realpath` of the
/// password-database entry, not `HOME`. `vip_path` is a resolved path.
public nonisolated enum GrokHome {
    public static func resolved() -> String? {
        // `getpwuid_r`: `getpwuid` shares one static buffer between threads.
        var buffer = [CChar](repeating: 0, count: 4_096)
        return buffer.withUnsafeMutableBufferPointer { storage -> String? in
            var entry = passwd()
            var result: UnsafeMutablePointer<passwd>?
            guard
                getpwuid_r(getuid(), &entry, storage.baseAddress, storage.count, &result) == 0,
                result != nil, let directory = entry.pw_dir,
                let resolved = realpath(directory, nil)
            else { return nil }
            defer { free(resolved) }
            let path = String(cString: resolved)
            return path.hasPrefix("/") ? path : nil
        }
    }
}
