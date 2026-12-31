import Foundation
import Testing

@testable import RafuCore

@Suite("Ensemble Chat: local pictures in the text of a reply")
struct ChatReplyPicturesTests {
    private let home = "/Users/ann"
    private let root = "/Users/ann/Code/app"

    private func read(_ text: String, firstIndex: Int = 0) -> ChatReplyPictures.Text? {
        ChatReplyPictures.read(text, root: root, home: home, firstIndex: firstIndex)
    }

    private func paths(_ text: String) -> [String] { read(text)?.files.map(\.path) ?? [] }

    @Test("Antigravity's first form: each picture below its heading, with a link to the file")
    func headings() throws {
        let folder =
            "file:///Users/ann/.gemini/antigravity-cli/brain/0a1b2c3d-0000-4000-8000-00000000000a"
        let text = """
            I made two pictures.

            ### Test Results

            ![Test Results](\(folder)/results.png)

            - File: [results.png](\(folder)/results.png)

            ### Page (`http://127.0.0.1:8777`)

            ![The page in the browser](\(folder)/page-http.png)

            - File: [page-http.png](\(folder)/page-http.png)
            """
        let read = try #require(read(text))
        #expect(
            read.text == """
                I made two pictures.

                ### Test Results

                ![Picture](rafu-shared:0-0)

                - File: [results.png](\(folder)/results.png)

                ### Page (`http://127.0.0.1:8777`)

                ![Picture](rafu-shared:1-1)

                - File: [page-http.png](\(folder)/page-http.png)
                """)
        #expect(read.files.map(\.name) == ["results.png", "page-http.png"])
        // The first one repeats its heading.
        #expect(read.files.map(\.caption) == [nil, "The page in the browser"])
    }

    @Test("Antigravity's second form: pictures that follow each other are one group")
    func group() throws {
        let read = try #require(
            read(
                """
                Here they are.

                ![One](/tmp/a.png)

                ![Two](/tmp/b.png)
                ![Three](/tmp/c.png) ![Four](/tmp/d.png)

                Done.

                ![Five](/tmp/e.png)
                """))
        #expect(
            read.text.split(separator: "\n") == [
                "Here they are.", "![4 pictures](rafu-shared:0-3)", "Done.",
                "![Picture](rafu-shared:4-4)",
            ])
        #expect(read.files.compactMap(\.caption) == ["One", "Two", "Three", "Four", "Five"])
    }

    @Test(
        "The addresses that name a picture on this Mac",
        arguments: [
            ("file:///a/b%20c.png", "/a/b c.png"), ("file://localhost/a/b.png", "/a/b.png"),
            ("FILE:///a/b.PNG", "/a/b.PNG"), ("/a/b%20c.png", "/a/b c.png"),
            ("/a/100%.png", "/a/100%.png"), ("</a/b c.png>", "/a/b c.png"),
            ("/a/b c.png", "/a/b c.png"), ("/a/b (1).png", "/a/b (1).png"),
            ("/a/b.png \"title\"", "/a/b.png"), ("</a/b.png> 'title'", "/a/b.png"),
            ("/a/b\\_c.png", "/a/b_c.png"), ("~/x/b.png", "/Users/ann/x/b.png"),
            ("shots/b.png", "/Users/ann/Code/app/shots/b.png"),
            ("./shots/b.jpg", "/Users/ann/Code/app/shots/b.jpg"),
            ("shots/b.png?raw=true", "/Users/ann/Code/app/shots/b.png"),
            // The place rule refuses it.
            ("../b.png", "/Users/ann/Code/app/../b.png"),
        ])
    func local(_ address: String, _ path: String) {
        #expect(paths("![x](\(address))") == [path])
    }

    @Test(
        "Each other address stays in the text",
        arguments: [
            "https://example.com/a.png", "http://127.0.0.1/a.png", "//example.com/a.png",
            "file://server/a.png", "data:image/png;base64,AAAA", "/a/b.svg", "/a/b.pdf", "/a/b",
            "smb://server/a.png", "/a/%00.png", "", "rafu-shared:0",
        ])
    func other(_ address: String) {
        #expect(read("Look: ![x](\(address))") == nil)
    }

    @Test(
        "Code is never a picture",
        arguments: [
            "`![x](/a.png)`", "``a ` ![x](/a.png)``", "```\n![x](/a.png)\n```",
            "~~~md\n![x](/a.png)\n~~~", "Text\n\n    ![x](/a.png)",
            "- item\n\n  ```\n  ![x](/a.png)\n  ```", "\\![x](/a.png)", "<p>![x](/a.png)</p>",
            "[x](/a.png)", "```rafu\n![x](/a.png)",
        ])
    func code(_ text: String) {
        #expect(read(text) == nil)
    }

    @Test("Code beside a picture keeps its text")
    func codeBeside() throws {
        let read = try #require(read("Write `![x](/a.png)`:\n\n![x](/b.png)"))
        #expect(read.text == "Write `![x](/a.png)`:\n\n![Picture](rafu-shared:0-0)")
        #expect(read.files.map(\.path) == ["/b.png"])
    }

    @Test("A reference, a title, a link around a picture and a mark around it")
    func forms() {
        #expect(paths("![x][shot]\n\n[Shot]: /a/b.png \"title\"") == ["/a/b.png"])
        #expect(paths("![shot][]\n\n[shot]: </a/b c.png>") == ["/a/b c.png"])
        #expect(paths("![shot]\n\n[shot]: /a/b.png") == ["/a/b.png"])
        #expect(paths("![shot]\n\n[shot]: https://example.com/b.png") == [])
        #expect(read("[![x](/a/b.png)](/a/b.png)")?.text == "![Picture](rafu-shared:0-0)")
        #expect(read("**![x](/a/b.png)**")?.text == "![Picture](rafu-shared:0-0)")
        #expect(read("![x](/a/b.png)\n---")?.text == "![Picture](rafu-shared:0-0)\n\n---")
        // "&" in a text is one letter for the reader.
        #expect(read("![**Blue** & `red`](/a/b.png)")?.files[0].caption == "Blue & red")
        #expect(read("![b.png](/a/b.png)")?.files[0].caption == nil)
        #expect(read("![My shot](/a/my-shot.png)")?.files[0].caption == nil)
    }

    @Test("In a line with words, the name stays and the picture comes below the paragraph")
    func inLine() {
        #expect(
            read("Before ![x](/a/a_b.png) and\nafter ![y](/a/c.png).\nThe end.\n\nNext")?.text
                == """
                Before [a\\_b\\.png](rafu-shared:0) and
                after [c\\.png](rafu-shared:1).
                The end.

                ![2 pictures](rafu-shared:0-1)

                Next
                """)
        #expect(
            read("**Login page**\n![x](/a/a.png)\nIt is new.")?.text
                == "**Login page**\n\n![Picture](rafu-shared:0-0)\n\nIt is new.")
        #expect(
            read("## New ![x](/a/a.png)\nText")?.text
                == "## New [a\\.png](rafu-shared:0)\n\n![Picture](rafu-shared:0-0)\n\nText")
    }

    @Test("In a list, the picture stays in its item, and the numbers stay")
    func list() throws {
        let read = try #require(
            read(
                """
                1. **Login page**
                   ![x](/a/a.png)
                2. Settings: ![y](/a/b.png)
                3. ![z](/a/c.png)
                   Good.
                - [ ] ![t](/a/d.png)
                """))
        #expect(
            read.text == """
                1. **Login page**

                   ![Picture](rafu-shared:0-0)
                2. Settings: [b\\.png](rafu-shared:1)

                   ![Picture](rafu-shared:1-1)
                3. ![Picture](rafu-shared:2-2)

                   Good.
                - [ ] ![Picture](rafu-shared:3-3)
                """)
        // The parser of Markdown sees each picture in an item of the list.
        let parsed = try AttributedString(markdown: read.text)
        let pictures = parsed.runs.filter { $0.imageURL != nil }
        #expect(pictures.count == 4)
        for run in pictures {
            let kinds = run.presentationIntent?.components.map(\.kind) ?? []
            #expect(kinds.contains { if case .listItem = $0 { true } else { false } })
            #expect(!kinds.contains { if case .codeBlock = $0 { true } else { false } })
        }
    }

    @Test("In a table and in a quote, only the name stays, and it opens the picture")
    func tableAndQuote() {
        #expect(
            read("| Page | Picture |\n|---|---|\n| Login | ![x](/a/a|b.png) |")?.text
                .hasSuffix("| [a\\|b\\.png](rafu-shared:0) |") == true)
        #expect(
            read("| Page | Picture |\n|---|---|\n| Login | ![x](/a/a.png) |")?.text
                == "| Page | Picture |\n|---|---|\n| Login | [a\\.png](rafu-shared:0) |")
        #expect(read("> ![x](/a/a.png)")?.text == "> [a\\.png](rafu-shared:0)")
    }

    @Test("At most 24 pictures; the others stay as the agent wrote them")
    func limit() throws {
        let text = (0..<30).map { "![x](/a/\($0).png)" }.joined(separator: "\n\n")
        let all = try #require(read(text))
        #expect(all.files.count == 24)
        #expect(all.text.hasPrefix("![24 pictures](rafu-shared:0-23)\n"))
        #expect(all.text.contains("![x](/a/24.png)"))
        #expect(read(text, firstIndex: 23)?.files.count == 1)
        #expect(read(text, firstIndex: 24) == nil)
    }

    @Test("The addresses of Rafu, and text that looks like them")
    func range() throws {
        func range(_ text: String) throws -> Range<Int>? {
            ChatReplyPictures.range(of: try #require(URL(string: text)))
        }
        #expect(try range("rafu-shared:0-2") == 0..<3)
        #expect(try range("rafu-shared:4") == 4..<5)
        for wrong in [
            "rafu-shared:", "rafu-shared:2-1", "rafu-shared:-1", "rafu-shared:0-99",
            "rafu-shared:1-2-3", "rafu-shared:a", "rafu-shared:9223372036854775807", "https://a/0",
        ] {
            #expect(try range(wrong) == nil, Comment(rawValue: wrong))
        }
        #expect(read("\u{E000}0\u{E001} ![x](/a.png)") == nil)
    }

    @Test("A hard reply costs little time")
    func cost() {
        for text in [
            String(repeating: "![", count: 12_000), String(repeating: "![a](", count: 4_800),
            String(repeating: "![a](/b.png) ", count: 1_800),
            String(repeating: "[![", count: 8_000),
            String(repeating: "- ", count: 11_000) + "![a](/b.png)",
        ] {
            let time = ContinuousClock().measure { _ = read(text) }
            #expect(time < .seconds(5), "\(time)")
        }
    }

    // MARK: The show block

    private func parts(_ rows: String..., head: String = "show: Shots") -> [ChatReplyPart] {
        ChatReplySplitter.parts(
            of: "```rafu\n\(head)\n\(rows.joined(separator: "\n"))\n```")
    }

    private func reason(_ parts: [ChatReplyPart]) -> ChatViewBlockError? {
        if case .notAView(_, let reason, _)? = parts.first { reason } else { nil }
    }

    @Test("A show block and Markdown pictures are one list of files")
    func block() throws {
        let reply = """
            ![One](/tmp/one.png)

            ```rafu
            show: Toolbar
            ~ shots/before.png | Before
            ~ /tmp/after 2.png | After
            notes.pdf
            ```

            ![Two](/tmp/two.png)
            """
        let read = try #require(
            ChatReplyFiles.read(ChatReplySplitter.parts(of: reply), root: root, home: home))
        #expect(
            read.files.shared.files.map(\.path) == [
                "/tmp/one.png", "\(root)/shots/before.png", "/tmp/after 2.png",
                "\(root)/notes.pdf", "/tmp/two.png",
            ])
        #expect(read.files.shared.files.map(\.kind) == [.image, .image, .image, .file, .image])
        #expect(read.files.blocks == [1: .init(range: 1..<4, droppedCount: 0)])
        #expect(read.files.shared.pairs == [.init(first: 1, second: 2)])
        #expect(read.files.shared.pair(at: 1)?.second == 2)
        #expect(read.files.shared.pair(at: 0) == nil)
        #expect(read.parts.last == .text("\n![Picture](rafu-shared:4-4)"))
        let sized = read.files.sized { $0.name == "one.png" ? (40, 20) : nil }
        #expect(sized.shared.files.map(\.aspect) == [2, nil, nil, nil, nil])
        #expect(sized.shared.pairs == read.files.shared.pairs && sized.blocks == read.files.blocks)
        #expect(!"\(read.files)".contains("one"))
    }

    @Test("A sound and a video keep their place and the picture pair, with the kind .file")
    func media() throws {
        let read = try #require(
            ChatReplyFiles.read(
                parts(
                    "~ a.png | Before", "cedar.wav | A sample", "tour.mp4 | A walk",
                    "~ b.png | After"),
                root: root, home: home))
        #expect(
            read.files.shared.files.map(\.path) == [
                "\(root)/a.png", "\(root)/cedar.wav", "\(root)/tour.mp4", "\(root)/b.png",
            ])
        #expect(read.files.shared.files.map(\.kind) == [.image, .file, .file, .image])
        #expect(read.files.shared.pairs == [.init(first: 0, second: 3)])
        #expect(ChatMediaKind(path: read.files.shared.files[1].path) == .sound)
        #expect(ChatMediaKind(path: read.files.shared.files[2].path) == .video)
        #expect(read.files.shared.countText == "2 pictures, 1 sound, 1 video")
    }

    @Test("The rules of a show block")
    func rules() {
        #expect(reason(parts("/a.png | A", "b.png")) == nil)
        #expect(reason(parts("file:///a.png")) == nil)
        #expect(reason(parts("/a.png", head: "show")) == nil)
        #expect(reason(parts("https://example.com/a.png")) == .badShownPath)
        #expect(reason(parts("//example.com/a.png")) == .badShownPath)
        // Marks that make no pair of pictures: each file shows alone.
        for rows in [
            parts("~ /a.png"), parts("~ /a.png", "~ /b.png", "~ /c.png"),
            parts("~ /a.png", "~ /b.pdf"), parts("+ /a.png"),
        ] {
            guard case .view(let block, _)? = rows.first, case .show(let files) = block.content
            else {
                Issue.record("Not a view")
                continue
            }
            #expect(!files.contains(where: \.isInPair) && !block.repairs.isEmpty)
        }
        #expect(reason(parts("/a.png | A | B")) == nil)
        #expect(
            reason(
                ChatReplySplitter.parts(
                    of: "```rafu\nshow\n" + String(repeating: "/a.png\n", count: 25) + "```"))
                == .tooManyRows(maximum: 24))
        let long = "/" + String(repeating: "a", count: 900) + ".png"
        #expect(reason(parts(long)) == nil)
        #expect(reason(parts(long + long)) == .cellTooLarge)
        #expect(reason(parts("/a.png | " + long)) == .cellTooLarge)
    }

    @Test("A path that Rafu cannot name counts, and so do files over the limit")
    func dropped() throws {
        let bad = try #require(
            ChatReplyFiles.read(parts("/a\\b.png", "/c.png"), root: root, home: home))
        #expect(bad.files.blocks[0] == .init(range: 0..<1, droppedCount: 1))
        // A relative path needs a project.
        let none = try #require(ChatReplyFiles.read(parts("c.png"), root: nil, home: home))
        #expect(none.files.blocks[0] == .init(range: 0..<0, droppedCount: 1))
        let rows = String(repeating: "/a.png\n", count: 12)
        let many = Array(
            repeating: "```rafu\nshow\n\(rows)```", count: 3
        ).joined(separator: "\n")
        let read = try #require(
            ChatReplyFiles.read(ChatReplySplitter.parts(of: many), root: root, home: home))
        #expect(read.files.blocks.values.map(\.range.count).sorted() == [0, 12, 12])
        #expect(read.files.blocks[2]?.droppedCount == 12)
        #expect(ChatReplyFiles.read([.text("No picture")], root: root, home: home) == nil)
    }

    // MARK: Times of a test result

    private func time(_ cell: String) -> String? {
        let parts = ChatReplySplitter.parts(
            of: "```rafu\ntests: Unit tests\n9 passed | 0 failed | 0 skipped | \(cell)\n```")
        guard case .view(let block, _)? = parts.first, case .tests(let result) = block.content
        else { return nil }
        return result.time
    }

    @Test(
        "A time that an agent writes shows as written",
        arguments: [
            "66.4 ms", "66.4ms", "41 s", "1.2s", "41 sec", "41 seconds", "2.5 min", "2m 13s",
            "2m13s", "1 min 5 s", "1h 2m 3.5s", "1 hour 5 minutes", "0:41", "12:05.3", "1:02:33",
            "1,204 ms", "850 µs", "850 us", "~41 s", "<1 s", "3 Sec",
        ])
    func times(_ cell: String) {
        #expect(time(cell) == cell)
    }

    @Test(
        "Text that is no time stays refused",
        arguments: [
            "41", "fast", "s", "1,5 s", "1.2.3 s", "5 M", "5 km", "3 s 2 m", "2 s 3 s",
            "1.5m 3s", "0:75", "1:2", "4 passed", "41 s ago", "-3 s", "2m 13", "41  s",
        ])
    func noTimes(_ cell: String) {
        #expect(time(cell) == nil)
    }
}
