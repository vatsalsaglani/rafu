import AppKit
import Observation
import WebKit

/// One web card's page: the web view while it is live, and what stays while
/// the page sleeps. The view exists only after the user loads or wakes it.
///
/// It has no script bridge: Rafu reads only what WebKit publishes (address,
/// title, progress), and puts nothing into a page.
@Observable
final class CanvasWebPreviewController: NSObject, WKNavigationDelegate, WKUIDelegate {
    enum Phase: Equatable {
        case unloaded
        case live
        /// The view is gone. The address and the sign-in stay in memory.
        case sleeping
    }

    /// Something the page tried and Rafu did not do.
    struct Notice: Equatable {
        let text: String
        /// An address the user can open in the browser.
        var url: URL?
    }

    private(set) var destination: CanvasWebDestination
    private(set) var phase = Phase.unloaded
    private(set) var notice: Notice?
    private(set) var failure: String?
    /// The address of the page that shows. It follows a commit, never a load
    /// that waits, so a page cannot show itself under another site's name.
    private(set) var location: URL?
    private(set) var pageTitle: String?
    private(set) var hasOnlySecureContent = true
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var isLoading = false
    private(set) var progress = 0.0
    /// The sleeping page's last look. In memory only.
    private(set) var picture: NSImage?
    /// Set while the address bar must take the keyboard.
    var wantsAddressFocus = false

    @ObservationIgnored private(set) var webView: WKWebView?
    @ObservationIgnored private(set) var lastUsed: Date
    @ObservationIgnored private(set) var isPlaying = false
    @ObservationIgnored private var isFallingAsleep = false
    @ObservationIgnored private var resumeURL: URL?
    /// A load that the user asked for, until its page is there.
    @ObservationIgnored private var requested: WKNavigation?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    /// One store for the card. It is never on disk. It outlives the web view,
    /// so a page that wakes is still signed in.
    @ObservationIgnored private var store: WKWebsiteDataStore?
    @ObservationIgnored private let now: @MainActor () -> Date

    init(destination: CanvasWebDestination, now: @escaping @MainActor () -> Date = { Date() }) {
        self.destination = destination
        self.now = now
        location = destination.url
        lastUsed = now()
    }

    /// The word in the card header, or nil while the page shows normally.
    var stateWord: String? {
        switch phase {
        case .unloaded: destination.isBlank ? nil : "Not loaded"
        case .sleeping: "Sleeping"
        case .live: failure != nil ? "Did not load" : isLoading ? "Loading" : nil
        }
    }

    var connection: CanvasWebConnection? {
        location.map { CanvasWebConnection(url: $0, hasOnlySecureContent: hasOnlySecureContent) }
    }

    var siteMark: CanvasWebSiteMark { CanvasWebSiteMark(location) }

    // MARK: Load and go

    /// Loads the card's address, or the last page when it slept.
    func connect() {
        guard webView == nil, let url = resumeURL ?? destination.url else { return }
        load(url)
    }

    /// Goes to an address that the user chose in the address bar.
    func open(_ destination: CanvasWebDestination) {
        adopt(destination, unloading: false)
        if let url = destination.url { load(url) }
    }

    /// The card has another address now, from Undo or a reload of the board.
    /// The page unloads: only the user starts a load.
    func adopt(_ destination: CanvasWebDestination) {
        guard destination != self.destination else { return }
        adopt(destination, unloading: true)
    }

    private func adopt(_ destination: CanvasWebDestination, unloading: Bool) {
        if unloading { stop() }
        self.destination = destination
        resumeURL = nil
        picture = nil
        if phase != .live { location = destination.url }
    }

    private func load(_ url: URL) {
        let view = webView ?? makeView()
        touch()
        notice = nil
        failure = nil
        picture = nil
        phase = .live
        location = url
        hasOnlySecureContent = true
        isLoading = true
        requested = view.load(URLRequest(url: url))
    }

    func reload() {
        guard let webView else { return connect() }
        touch()
        notice = nil
        if failure != nil || webView.backForwardList.currentItem == nil {
            if let url = location ?? destination.url { load(url) }
        } else {
            webView.reload()
        }
    }

    func stopLoading() { webView?.stopLoading() }
    func goBack() { move { $0.goBack() } }
    func goForward() { move { $0.goForward() } }

    private func move(_ action: (WKWebView) -> WKNavigation?) {
        guard let webView else { return }
        touch()
        notice = nil
        failure = nil
        _ = action(webView)
    }

    func dismissNotice() { notice = nil }

    /// Gives the keyboard to the page.
    func focusPage() {
        guard let webView else { return }
        webView.window?.makeFirstResponder(webView)
    }

    private func makeView() -> WKWebView {
        let store = store ?? .nonPersistent()
        self.store = store
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = self
        view.uiDelegate = self
        observations = [
            view.observe(\.url) { [weak self] _, _ in Self.refresh(self) },
            view.observe(\.title) { [weak self] _, _ in Self.refresh(self) },
            view.observe(\.canGoBack) { [weak self] _, _ in Self.refresh(self) },
            view.observe(\.canGoForward) { [weak self] _, _ in Self.refresh(self) },
            view.observe(\.isLoading) { [weak self] _, _ in Self.refresh(self) },
            view.observe(\.estimatedProgress) { [weak self] _, _ in Self.refresh(self) },
            view.observe(\.hasOnlySecureContent) { [weak self] _, _ in Self.refresh(self) },
        ]
        webView = view
        return view
    }

    /// Reads WebKit's values one step later, when all of them have changed.
    nonisolated private static func refresh(_ controller: CanvasWebPreviewController?) {
        Task { @MainActor [weak controller] in controller?.refresh() }
    }

    private func refresh() {
        guard let webView else { return }
        // `WKWebView.url` is already the new address while a load waits. The
        // current item is the page that shows.
        if let url = webView.backForwardList.currentItem?.url, failure == nil, requested == nil {
            set(\.location, url)
        }
        set(\.pageTitle, webView.title.flatMap { $0.isEmpty ? nil : $0 })
        set(\.canGoBack, webView.canGoBack)
        set(\.canGoForward, webView.canGoForward)
        set(\.isLoading, webView.isLoading)
        set(\.progress, webView.estimatedProgress)
        // It is false until the first bytes of an https page are there.
        set(\.hasOnlySecureContent, webView.isLoading || webView.hasOnlySecureContent)
    }

    private func set<Value: Equatable>(
        _ path: ReferenceWritableKeyPath<CanvasWebPreviewController, Value>, _ value: Value
    ) {
        if self[keyPath: path] != value { self[keyPath: path] = value }
    }

    // MARK: Sleep

    /// The page is on screen, or the user used it: it is not old, and a sleep
    /// that has begun does not finish.
    func touch() {
        lastUsed = now()
        isFallingAsleep = false
    }

    /// Asks WebKit whether the page plays media. The answer comes before the
    /// next sweep.
    func refreshMediaState() {
        webView?.requestMediaPlaybackState { [weak self] state in
            guard let self else { return }
            isPlaying = state == .playing
            if isPlaying { touch() }
        }
    }

    /// Takes a picture of the page and then lets the page go. A page that
    /// does not answer goes with no picture at the second call.
    func fallAsleep() {
        guard let webView else { return }
        guard !isFallingAsleep else { return finishSleep(picture: nil) }
        isFallingAsleep = true
        let configuration = WKSnapshotConfiguration()
        configuration.afterScreenUpdates = false
        let size = webView.bounds.size
        let scale = webView.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let shrink = min(1, Self.pictureSide / scale / max(size.width, size.height, 1))
        configuration.snapshotWidth = NSNumber(value: Double(size.width * shrink))
        webView.takeSnapshot(with: configuration) { [weak self, weak webView] image, _ in
            guard let self, isFallingAsleep, let webView, self.webView === webView else { return }
            finishSleep(picture: image)
        }
    }

    /// The longest side of a sleeping page's picture, in pixels.
    private static let pictureSide = 1_024.0

    /// The system needs memory: no picture, and none kept.
    func sleepNow() { finishSleep(picture: nil) }
    func dropPicture() { picture = nil }

    private func finishSleep(picture: NSImage?) {
        guard webView != nil else { return }
        keepPlace()
        destroyView()
        self.picture = picture
        phase = .sleeping
    }

    /// Remembers the page for the next load, in memory only.
    private func keepPlace() {
        guard let url = webView?.backForwardList.currentItem?.url,
            destination.permitsNavigation(to: url)
        else { return }
        resumeURL = url
        location = url
    }

    /// Unloads the page and forgets it, with its sign-in.
    func stop() {
        destroyView()
        store = nil
        resumeURL = nil
        picture = nil
        pageTitle = nil
        notice = nil
        failure = nil
        location = destination.url
        phase = .unloaded
    }

    private func destroyView() {
        for observation in observations { observation.invalidate() }
        observations = []
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView?.uiDelegate = nil
        webView?.removeFromSuperview()
        webView = nil
        requested = nil
        isFallingAsleep = false
        isPlaying = false
        isLoading = false
        canGoBack = false
        canGoForward = false
        progress = 0
    }

    // MARK: Policy

    /// What Rafu does with a navigation. Pure, so that tests can list it.
    enum Verdict: Equatable {
        case allow
        case refuse(Notice)
        /// A link that asks for a new window opens in the same card.
        case openHere(URL)
    }

    static func verdict(
        for url: URL?, isMainFrame: Bool?, isLink: Bool, isDownload: Bool,
        destination: CanvasWebDestination
    ) -> Verdict {
        let browser = url.flatMap { CanvasWebDestination.isWebAddress($0) ? $0 : nil }
        if isDownload {
            return .refuse(Notice(text: "Rafu does not download files.", url: browser))
        }
        guard let isMainFrame else {
            // A page can also click its own link. It gets nothing from that: it
            // can send its own frame to the same address.
            if destination.access == .open, isLink, let browser,
                destination.permitsNavigation(to: browser)
            {
                return .openHere(browser)
            }
            return .refuse(Notice(text: "Rafu does not open new windows.", url: browser))
        }
        guard let url else { return .refuse(Notice(text: "The page used a wrong address.")) }
        if isMainFrame {
            guard !destination.permitsNavigation(to: url) else { return .allow }
            return .refuse(
                Notice(
                    text: browser == nil
                        ? "Rafu does not open links to other apps."
                        : "The page tried to open another site.", url: browser))
        }
        let frameSchemes = ["http", "https", "about", "data", "blob"]
        guard destination.access == .localApp || frameSchemes.contains(url.scheme ?? "") else {
            return .refuse(Notice(text: "Rafu does not open links to other apps."))
        }
        return .allow
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
    ) {
        let verdict = Self.verdict(
            for: action.request.url, isMainFrame: action.targetFrame?.isMainFrame,
            isLink: action.navigationType == .linkActivated,
            isDownload: action.shouldPerformDownload, destination: destination)
        switch verdict {
        case .allow:
            decisionHandler(.allow)
        case .refuse(let notice):
            self.notice = notice
            decisionHandler(.cancel)
        case .openHere(let url):
            decisionHandler(.cancel)
            webView.load(URLRequest(url: url))
        }
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationResponsePolicy) -> Void
    ) {
        // WebKit says that it can show a text file that the server sends as
        // an attachment, so the header is checked too.
        let disposition = (response.response as? HTTPURLResponse)?
            .value(forHTTPHeaderField: "Content-Disposition")
        guard response.canShowMIMEType, !Self.isAttachment(disposition) else {
            notice = Notice(
                text: "Rafu does not download files.",
                url: response.response.url.flatMap {
                    CanvasWebDestination.isWebAddress($0) ? $0 : nil
                })
            decisionHandler(.cancel)
            return
        }
        if response.isForMainFrame {
            guard let url = response.response.url, destination.permitsNavigation(to: url) else {
                notice = Notice(
                    text: "The page tried to open another site.",
                    url: response.response.url.flatMap {
                        CanvasWebDestination.isWebAddress($0) ? $0 : nil
                    })
                decisionHandler(.cancel)
                return
            }
        }
        decisionHandler(.allow)
    }

    static func isAttachment(_ disposition: String?) -> Bool {
        disposition?.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("attachment")
            == true
    }

    // MARK: Progress

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        requested = nil
        failure = nil
        refresh()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { refresh() }

    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: any Error
    ) { failed(error) }

    func webView(
        _ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error
    ) { failed(error) }

    private func failed(_ error: any Error) {
        let isFromUser = requested != nil
        requested = nil
        let error = error as NSError
        // A stop, a newer load, or a navigation that Rafu refused.
        let isExpected =
            (error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled)
            || (error.domain == "WebKitErrorDomain" && [102, 204].contains(error.code))
        if !isExpected {
            if isFromUser || webView?.backForwardList.currentItem == nil {
                let isLocal = location.map(CanvasWebDestination.isLoopback) == true
                failure =
                    isLocal
                    ? "The page did not load. Check that its server runs."
                    : error.localizedDescription
            } else {
                // The page that shows stays.
                notice = Notice(text: "The next page did not load.")
            }
        }
        refresh()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        keepPlace()
        destroyView()
        phase = .unloaded
        failure = "The page stopped."
    }

    func webView(
        _ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge,
        completionHandler:
            @escaping @MainActor @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) ->
            Void
    ) {
        // Use system trust evaluation. Never bypass a certificate error or
        // inject credentials. Interactive HTTP authentication is not supported.
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
            completionHandler(.performDefaultHandling, nil)
        } else {
            notice = Notice(text: "This page needs a browser sign-in window.", url: location)
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }

    // MARK: Refused

    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? { nil }

    func webView(
        _ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable ([URL]?) -> Void
    ) {
        notice = Notice(text: "Rafu does not send files to a page.", url: location)
        completionHandler(nil)
    }

    func webView(
        _ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
        decisionHandler: @escaping @MainActor @Sendable (WKPermissionDecision) -> Void
    ) {
        notice = Notice(text: "A page in Rafu cannot use the camera or the microphone.")
        decisionHandler(.deny)
    }
}
