import AppKit
import PDFKit
import RafuCore
import Testing

@testable import RafuApp

@Suite("Tables, PDF and pages beside the chat")
@MainActor
struct ChatFileTableTests {
    private func table(_ text: String, isTabs: Bool = false) throws -> ChatFileTable {
        try #require(ChatFileTable(text, isTabs: isTabs))
    }

    @Test("Quotes, line breaks and empty lines follow the rules of CSV")
    func quotes() throws {
        let table = try table(
            "name,note\r\n\"Ann, B\",\"She said \"\"yes\"\"\"\r\n\r\nBob,\"two\nlines\"\nCy,5\" tall\n"
        )
        #expect(table.columns.map(\.name) == ["name", "note"])
        #expect(
            table.rows.map(\.cells) == [
                ["Ann, B", #"She said "yes""#], ["Bob", "two lines"], ["Cy", #"5" tall"#],
            ])
        #expect(table.rows.map(\.line) == [2, 4, 6])
        #expect(table.rowCount == 3 && table.cutText(fileSize: nil) == nil)
        #expect(table.detail == "3 rows, 2 columns")
    }

    @Test("Tabs, semicolons, a mark at the start, and rows of different lengths")
    func separators() throws {
        #expect(try table("a\tb,c\n1\t2", isTabs: true).columns.map(\.name) == ["a", "b,c"])
        let semicolons = try table("\u{FEFF}city;size\nPune;1,5\nGoa\n")
        #expect(semicolons.columns.map(\.name) == ["city", "size"])
        #expect(semicolons.cell(semicolons.rows[1], semicolons.columns[1]) == "")
        let wide = try table("a\n1,2,3\n")
        #expect(wide.columns.map(\.name) == ["a", "Column 2", "Column 3"])
        #expect(ChatFileTable("", isTabs: false) == nil)
        #expect(ChatFileTable("\n\n", isTabs: false) == nil)
    }

    @Test("Numbers go to the right, and a first row of numbers is no row of names")
    func numbers() throws {
        let table = try table("run,time\na,0.5\nb,\nc,-2e3\n")
        #expect(table.columns.map(\.isNumeric) == [false, true])
        let plain = try self.table("1,2\n3,4\n")
        #expect(plain.columns.map(\.name) == ["Column 1", "Column 2"] && plain.rowCount == 2)
    }

    @Test("A large table shows its first rows and columns, and says how many there are")
    func limits() throws {
        let names = (1...60).map { "c\($0)" }.joined(separator: ",")
        let row = (1...60).map(String.init).joined(separator: ",") + "\n"
        let table = try table(names + "\n" + String(repeating: row, count: 1_204))
        #expect(table.rows.count == ChatFileTable.rowLimit && table.rowCount == 1_204)
        #expect(table.columns.count == ChatFileTable.columnLimit)
        #expect(
            table.cutText(fileSize: nil)
                == "This preview shows the first \(500.formatted()) of \(1_204.formatted()) rows and the first 40 of 60 columns."
        )
        #expect(table.cutText(fileSize: "9 MB")?.contains("rows of a file of 9 MB") == true)
        let long = try self.table("a\n" + String(repeating: "x", count: 5_000))
        #expect(long.rows[0].cells[0].count == ChatFileTable.cellLimit + 1)
    }

    @Test("The reader gives a table, a PDF, and the text of a page")
    func formats() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        func read(_ name: String, _ data: Data) async throws -> ChatFileContent {
            try folder.write("Code/app/\(name)", data)
            switch await ChatFileReader.read(try folder.request("Code/app/\(name)")) {
            case .content(let content): return content
            case .refused(let refusal): throw refusal
            case .unchanged, .cancelled: throw CancellationError()
            }
        }
        let table = try await read("a.csv", Data("a,b\n1,2\n".utf8))
        #expect(table.detail == "1 row, 2 columns" && table.source?.text == "a,b\n1,2\n")
        guard case .source = try await read("empty.csv", Data()).drawing else {
            Issue.record("An empty table has no columns")
            return
        }
        let pdf = try await read("a.pdf", Self.pdf(pages: 3))
        #expect(pdf.detail == "3 pages" && pdf.source == nil)
        await #expect(throws: ChatSharedRefusal.notAPicture) {
            _ = try await read("bad.pdf", Data("not a PDF".utf8))
        }
        let page = try await read("a.html", Data("<script>alert(1)</script>".utf8))
        guard case .source = page.drawing else {
            Issue.record("A page of an agent runs")
            return
        }
        #expect(page.source?.text.contains("<script>") == true)
    }

    @Test("A PDF keeps its page when the file changes, and lets go when it closes")
    func pdfPage() throws {
        let view = ChatFilePDFKitView()
        view.frame = CGRect(x: 0, y: 0, width: 300, height: 300)
        view.show(try Self.pdf(pages: 5), revision: 1)
        view.go(toPage: 4)
        #expect(view.page == 4)
        view.show(try Self.pdf(pages: 6), revision: 2)
        #expect(view.page == 4 && view.document?.pageCount == 6)
        view.show(try Self.pdf(pages: 2), revision: 3)
        #expect(view.page == 2)

        var links: [URL] = []
        view.links.open = { links.append($0) }
        for link in ["https://example.com/", "file:///etc/hosts", "x-app:run"] {
            view.links.pdfViewWillClick(onLink: view, with: try #require(URL(string: link)))
        }
        #expect(links.map(\.absoluteString) == ["https://example.com/"])
        view.close()
        #expect(view.document == nil)
    }

    @Test("Only a page that Rafu may read goes to the browser")
    func browser() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("Code/app/a.html", Data("<p>".utf8))
        try folder.write("Code/app/a.command", Data("ls".utf8))
        try FileManager.default.createSymbolicLink(
            at: folder.project.appending(path: "link.html"),
            withDestinationURL: folder.project.appending(path: "a.command"))
        var opened: [String] = []
        var notices: [String] = []
        for name in ["a.html", "a.command", "link.html", "none.html"] {
            await ChatFileActions.openInBrowser(
                try folder.request("Code/app/\(name)"), notify: { notices.append($0) },
                open: {
                    opened.append($0.lastPathComponent)
                    return true
                }
            ).value
        }
        #expect(opened == ["a.html"] && notices.count == 2)
    }

    /// Invented pages.
    static func pdf(pages: Int) throws -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 420, height: 560)
        let consumer = try #require(CGDataConsumer(data: data))
        let context = try #require(CGContext(consumer: consumer, mediaBox: &box, nil))
        for page in 1...pages {
            context.beginPDFPage(nil)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            NSAttributedString(
                string: "Release report, page \(page)",
                attributes: [
                    .font: NSFont.boldSystemFont(ofSize: 20), .foregroundColor: NSColor.black,
                ]
            ).draw(at: CGPoint(x: 40, y: 490))
            NSAttributedString(
                string: String(
                    repeating: "The launch is faster than in the last release. ", count: 9),
                attributes: [
                    .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.darkGray,
                ]
            ).draw(in: CGRect(x: 40, y: 330, width: 340, height: 140))
            for (index, height) in [70, 110, 90, 150, 130].enumerated() {
                context.setFillColor(CGColor(red: 0.25, green: 0.45, blue: 0.8, alpha: 1))
                context.fill(CGRect(x: 60 + index * 62, y: 90, width: 40, height: height))
            }
            NSGraphicsContext.restoreGraphicsState()
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }
}
