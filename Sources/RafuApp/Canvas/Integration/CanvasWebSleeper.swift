import Foundation

/// Puts the unused web pages of one window to sleep. The rules are in
/// `CanvasWebHibernationPolicy`; this owner has the clock and the timer. The
/// timer runs only while a page is live.
@MainActor
final class CanvasWebSleeper {
    nonisolated private struct PageID: Hashable, Sendable {
        let board: CanvasID
        let card: CanvasCardID
    }

    weak var session: WorkspaceSession?
    /// Tests put a false clock here and call `sweep()`.
    var now: @MainActor () -> Date = { Date() }
    private var timer: Task<Void, Never>?

    /// Call after a load. It keeps the soft limit and starts the timer. The
    /// new page has no window yet, but the user is about to see it.
    func pageLoaded(_ web: CanvasWebPreviewController) {
        sweep(loaded: web)
        guard timer == nil else { return }
        timer = Task(name: "Put unused web pages to sleep") { [weak self] in
            while true {
                do {
                    try await Task.sleep(
                        for: CanvasWebHibernationPolicy.sweepInterval, tolerance: .seconds(10))
                } catch { return }
                guard let self else { return }
                sweep()
                if pages.isEmpty {
                    timer = nil
                    return
                }
            }
        }
    }

    func sweep(loaded: CanvasWebPreviewController? = nil) {
        var pages = pages
        for (id, page) in pages where page.web === loaded { pages[id]?.isOnScreen = true }
        for page in pages.values {
            if page.isOnScreen { page.web.touch() }
            page.web.refreshMediaState()
        }
        for id in CanvasWebHibernationPolicy.toHibernate(entries: entries(pages), now: now()) {
            pages[id]?.web.fallAsleep()
        }
    }

    /// Lets go of each page that the user does not see or hear, at once and
    /// with no picture, and of the pictures of the pages that sleep.
    func respondToMemoryPressure() {
        for resources in (session?.canvasResources ?? [:]).values {
            for web in resources.webs.values { web.dropPicture() }
        }
        let pages = pages
        for id in CanvasWebHibernationPolicy.underMemoryPressure(entries: entries(pages)) {
            pages[id]?.web.sleepNow()
        }
    }

    private typealias Page = (web: CanvasWebPreviewController, isOnScreen: Bool)

    private var pages: [PageID: Page] {
        var pages: [PageID: Page] = [:]
        for (board, resources) in session?.canvasResources ?? [:] {
            for (card, web) in resources.webs {
                guard let view = web.webView else { continue }
                pages[PageID(board: board, card: card)] = (
                    web, resources.permitsLiveContent && view.window != nil
                )
            }
        }
        return pages
    }

    private func entries(_ pages: [PageID: Page]) -> [CanvasWebHibernationPolicy.Entry<PageID>] {
        pages.map { id, page in
            CanvasWebHibernationPolicy.Entry(
                id: id, lastUsed: page.web.lastUsed, isOnScreen: page.isOnScreen,
                isPlaying: page.web.isPlaying)
        }
    }

    isolated deinit { timer?.cancel() }
}
