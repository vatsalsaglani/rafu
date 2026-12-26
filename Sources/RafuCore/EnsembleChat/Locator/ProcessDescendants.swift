import Darwin
import Foundation

/// The processes below a process, read in-process with `libproc`. The calls do
/// not block, but they walk the process table: run them off the main actor.
public enum ProcessDescendants {
    /// A terminal has a shell, an agent and some tools. More than this is not a
    /// tree that Rafu needs to know.
    public static let limit = 256

    /// The nearest first, without `processID`. Empty when it is gone.
    public static func of(_ processID: Int32, limit: Int = limit) -> [Int32] {
        guard processID > 1 else { return [] }
        var found: [Int32] = []
        var seen: Set<Int32> = [processID]
        var level = [processID]
        while !level.isEmpty, found.count < limit {
            var next: [Int32] = []
            for parent in level {
                for child in children(of: parent) where seen.insert(child).inserted {
                    next.append(child)
                }
            }
            found += next
            level = next
        }
        return Array(found.prefix(limit))
    }

    private static func children(of processID: Int32) -> [Int32] {
        let kind = UInt32(PROC_PPID_ONLY)
        let parent = UInt32(bitPattern: processID)
        let needed = proc_listpids(kind, parent, nil, 0)
        guard needed > 0 else { return [] }
        let stride = MemoryLayout<Int32>.stride
        // Room for processes that start between the two calls.
        var identifiers = [Int32](repeating: 0, count: Int(needed) / stride + 16)
        let filled = proc_listpids(kind, parent, &identifiers, Int32(identifiers.count * stride))
        guard filled > 0 else { return [] }
        return identifiers.prefix(Int(filled) / stride).filter { $0 > 1 }.sorted()
    }
}
