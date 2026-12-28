import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("Web addresses")
struct CanvasWebDestinationTests {
    @Test(
        "The address bar takes a site, a port, or a full address",
        arguments: [
            ("example.com", "https://example.com/"),
            ("  Example.COM/Docs ", "https://example.com/Docs"),
            ("example.com:8443/x", "https://example.com:8443/x"),
            ("localhost:3000", "http://localhost:3000/"),
            ("127.0.0.1:8777/app", "http://127.0.0.1:8777/app"),
            ("[::1]:3000", "http://[::1]:3000/"),
            ("http://example.com", "http://example.com/"),
            ("http://nas:5000", "http://nas:5000/"),
            ("https://www.youtube.com/watch?v=a1#t=3", "https://www.youtube.com/watch?v=a1"),
            ("https://user:secret@example.com/", "https://example.com/"),
        ])
    func typed(_ text: String, _ address: String) throws {
        let destination = try CanvasWebDestination(typed: text)
        #expect(destination.address == address)
        #expect(destination.access == .open)
        try destination.validate()
    }

    @Test(
        "The address bar refuses other schemes and text that is no address",
        arguments: [
            "", "  ", "hello", "two words", "file:///etc/passwd", "file:/etc/passwd",
            "data:text/html,x", "javascript:alert(1)", "blob:https://example.com/1",
            "zoommtg://zoom.us/join", "mailto:a@example.com", "https://", "example..com",
            "https://example.com:0/", "https://example.com:70000/",
        ])
    func refused(_ text: String) {
        #expect(throws: CanvasError.invalidWebAddress) { try CanvasWebDestination(typed: text) }
    }

    @Test("An open card goes to any web site and to nothing else")
    func openNavigation() throws {
        let open = try CanvasWebDestination(typed: "example.com")
        func permits(_ text: String) throws -> Bool {
            open.permitsNavigation(to: try #require(URL(string: text)))
        }
        #expect(try permits("https://accounts.other.org/login?next=x"))
        #expect(try permits("http://other.org"))
        for address in [
            "file:///etc/passwd", "javascript:alert(1)", "data:text/html,x", "about:blank",
            "zoommtg://zoom.us/join", "https://user:pass@example.com/",
        ] {
            #expect(try !permits(address), "\(address)")
        }
    }

    @Test("A saved card from an older Rafu stays a local app with the same bytes")
    func savedForm() throws {
        let old = Data(#"{"address":"http:\/\/localhost:3000\/"}"#.utf8)
        let decoded = try JSONDecoder().decode(CanvasWebDestination.self, from: old)
        #expect(decoded.access == .localApp)
        #expect(try JSONEncoder().encode(decoded) == old)

        let open = try CanvasWebDestination(typed: "https://example.com/?q=1")
        let again = try JSONDecoder().decode(
            CanvasWebDestination.self, from: JSONEncoder().encode(open))
        #expect(again == open)
        try CanvasWebDestination.blank.validate()
        // A forged file cannot give an open card another scheme or credentials.
        for address in ["file:\\/\\/\\/etc\\/passwd", "https:\\/\\/a:b@example.com\\/"] {
            let data = Data(#"{"address":"\#(address)","access":"open"}"#.utf8)
            let forged = try JSONDecoder().decode(CanvasWebDestination.self, from: data)
            #expect(throws: CanvasError.invalidWebAddress) { try forged.validate() }
        }
    }

    @Test("Agents and exports get only the site of a typed address")
    func sharedAddress() throws {
        #expect(
            try CanvasWebDestination(typed: "https://example.com:8443/a/b?token=x").sharedAddress
                == "https://example.com:8443")
        #expect(
            try CanvasWebDestination("http://localhost:3000/app").sharedAddress
                == "http://localhost:3000/app")
        #expect(CanvasWebDestination.blank.sharedAddress.isEmpty)
    }

    @Test("A site has a mark, and an international name shows its network form")
    func siteNames() throws {
        func mark(_ text: String) -> CanvasWebSiteMark { CanvasWebSiteMark(URL(string: text)) }
        #expect(mark("https://www.youtube.com/") == .letter("Y"))
        #expect(mark("http://127.0.0.1:8777/") == .port("8777"))
        #expect(mark("http://localhost/") == .letter("L"))
        #expect(CanvasWebSiteMark(nil) == .none)
        #expect(try CanvasWebDestination(typed: "www.youtube.com").siteLabel == "youtube.com")
        #expect(try CanvasWebDestination(typed: "www.com").siteLabel == "www.com")
        // Cyrillic letters that look like "apple".
        let fake = try CanvasWebDestination(
            typed: "https://\u{0430}\u{0440}\u{0440}\u{04CF}\u{0435}.com")
        #expect(fake.siteLabel.hasPrefix("xn--"))
    }

    @Test("The connection has a word for this Mac, an encrypted site and each other page")
    func connection() throws {
        func word(_ text: String, secure: Bool = true) throws -> String {
            CanvasWebConnection(
                url: try #require(URL(string: text)), hasOnlySecureContent: secure
            ).word
        }
        #expect(try word("http://localhost:3000/") == "Local")
        #expect(try word("https://example.com/") == "Secure")
        #expect(try word("https://example.com/", secure: false) == "Not secure")
        #expect(try word("http://example.com/") == "Not secure")
    }

    @Test("A given name wins over the page title, and the page title over the site")
    func titles() throws {
        let site = try CanvasWebDestination(typed: "example.com/a")
        func title(_ card: String, _ page: String?) -> String {
            CanvasCardPresentation.webTitle(cardTitle: card, destination: site, pageTitle: page)
        }
        #expect(title("Mahjong", "Page") == "Mahjong")
        #expect(title("example.com", " A\n page ") == "A page")
        #expect(title("example.com", nil) == "example.com")
        #expect(title(site.address, "") == "example.com")
        #expect(CanvasWebDestination.blank.isAutomaticTitle("Web Page"))
    }
}

@Suite("Web page policy")
@MainActor
struct CanvasWebPolicyTests {
    private typealias Page = CanvasWebPreviewController

    @Test("Downloads, other apps and script windows are refused; a clicked link opens here")
    func verdicts() throws {
        let open = try CanvasWebDestination(typed: "example.com")
        let local = try CanvasWebDestination("http://localhost:3000")
        func verdict(
            _ text: String, main: Bool? = true, link: Bool = false, download: Bool = false,
            _ destination: CanvasWebDestination
        ) -> Page.Verdict {
            Page.verdict(
                for: URL(string: text), isMainFrame: main, isLink: link, isDownload: download,
                destination: destination)
        }
        let other = "https://other.org/x"
        #expect(verdict(other, open) == .allow)
        #expect(verdict(other, main: nil, link: true, open) == .openHere(URL(string: other)!))
        #expect(verdict("http://localhost:3000/b", local) == .allow)
        for refused in [
            verdict(other, main: nil, open),
            verdict(other, download: true, open),
            verdict("zoommtg://zoom.us/join", open),
            verdict("zoommtg://zoom.us/join", main: nil, link: true, open),
            verdict("zoommtg://zoom.us/join", main: false, open),
            verdict("file:///etc/passwd", open),
            verdict(other, local),
            verdict(other, main: nil, link: true, local),
        ] {
            guard case .refuse(let notice) = refused else {
                Issue.record("Not refused: \(refused)")
                continue
            }
            // The browser button never gets another scheme.
            #expect(notice.url.map(CanvasWebDestination.isWebAddress) ?? true)
        }
        // Frames inside a page use these for their own content.
        #expect(verdict("about:blank", main: false, open) == .allow)
        #expect(Page.isAttachment("Attachment; filename=a.txt"))
        #expect(!Page.isAttachment("inline"))
        #expect(!Page.isAttachment(nil))
    }

    @Test("A page that an agent opened stays on the site that the user approved")
    func approvedSite() throws {
        let outside = try #require(
            try CanvasAgentWebAddress.outside("https://example.com/a?token=1"))
        let page = try CanvasWebDestination(approved: outside)
        #expect(page.address == "https://example.com/a" && page.sharedAddress == page.address)
        for (address, isAllowed) in [
            ("https://example.com/b?c=d", true), ("https://www.example.com/", true),
            ("http://example.com/a", false), ("https://other.org/", false),
            ("https://example.com.other.org/", false), ("https://sub.example.com/", false),
            ("https://example.com:8443/", false), ("http://localhost:3000/", false),
        ] {
            let url = try #require(URL(string: address))
            // A redirect of the server and a link both come here.
            #expect(page.permitsNavigation(to: url) == isAllowed, "\(address)")
            let link = CanvasWebPreviewController.verdict(
                for: url, isMainFrame: nil, isLink: true, isDownload: false, destination: page)
            #expect((link == .openHere(url)) == isAllowed, "\(address)")
        }
        // The rule stays after a save, and a change of the file cannot widen it.
        let data = try JSONEncoder().encode(page)
        let loaded = try JSONDecoder().decode(CanvasWebDestination.self, from: data)
        #expect(loaded == page)
        #expect(throws: Never.self) { try loaded.validate() }
        let wrong = Data(
            #"{"address":"http://example.com/","access":"open","staysOnSite":true}"#.utf8)
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(CanvasWebDestination.self, from: wrong).validate()
        }
        // An address that the user types is free again.
        #expect(try !CanvasWebDestination(typed: "example.com").staysOnSite)
    }

    @Test("The web card has no script bridge, no disk store and no automatic browser open")
    func noScriptBridge() throws {
        let folder = "Sources/RafuApp/Canvas/Adapters"
        let files = try CanvasBoardKeyMapTests.swiftFiles(under: folder)
            .filter { $0.lastPathComponent.hasPrefix("CanvasWeb") }
        #expect(files.count == 3)
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            for token in [
                "WKUserContentController", "userContentController", "addUserScript",
                "evaluateJavaScript", "callAsyncJavaScript", "WKScriptMessageHandler",
                "WKUserScript", "WKWebsiteDataStore.default", ".default()",
            ] {
                #expect(!source.contains(token), "\(file.lastPathComponent): \(token)")
            }
        }
        let controller = try CanvasBoardKeyMapTests.source(
            folder + "/CanvasWebPreviewController.swift")
        #expect(controller.contains(".nonPersistent()"))
        #expect(!controller.contains("NSWorkspace"))
    }

    @Test("The app bundle lets web content, and only web content, use http")
    func transportSecurity() throws {
        let script = try CanvasBoardKeyMapTests.source("script/build_and_run.sh")
        #expect(script.contains("<key>NSAllowsArbitraryLoadsInWebContent</key>"))
        #expect(!script.contains("<key>NSAllowsArbitraryLoads</key>"))
    }
}
