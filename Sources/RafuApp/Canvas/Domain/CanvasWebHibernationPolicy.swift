import Foundation

/// Which web pages go to sleep. A sleeping page keeps a small picture and its
/// address in memory; its web view is gone.
nonisolated enum CanvasWebHibernationPolicy {
    static let idle: TimeInterval = 20 * 60
    /// Live pages in one window. It is a soft limit: a page that the user can
    /// see never sleeps, so more pages than this can be live on one board.
    static let cap = 6
    static let sweepInterval: Duration = .seconds(60)

    struct Entry<ID: Hashable & Sendable>: Equatable, Sendable {
        let id: ID
        /// When the page was last on screen, used, or playing.
        let lastUsed: Date
        let isOnScreen: Bool
        let isPlaying: Bool
    }

    /// The pages with no use for `idle` seconds, then the oldest pages above
    /// `cap`. A page that plays media is the last to go for the cap.
    static func toHibernate<ID>(
        entries: [Entry<ID>], now: Date, idle: TimeInterval = idle, cap: Int = cap
    ) -> [ID] {
        let hidden = entries.filter { !$0.isOnScreen }
        let unused = hidden.filter {
            !$0.isPlaying && now.timeIntervalSince($0.lastUsed) >= idle
        }
        let excess = entries.count - unused.count - cap
        guard excess > 0 else { return unused.map(\.id) }
        let gone = Set(unused.map(\.id))
        let next = hidden.filter { !gone.contains($0.id) }.sorted {
            $0.isPlaying == $1.isPlaying ? $0.lastUsed < $1.lastUsed : !$0.isPlaying
        }
        return (unused + next.prefix(excess)).map(\.id)
    }

    /// The system needs memory: each page that the user does not see and hear.
    static func underMemoryPressure<ID>(entries: [Entry<ID>]) -> [ID] {
        entries.filter { !$0.isOnScreen && !$0.isPlaying }.map(\.id)
    }
}
