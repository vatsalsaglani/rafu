import Foundation
import Testing

@testable import RafuCore

/// The narrow `config.toml` editor for Rafu's Grok Build tool entry. Pure
/// text in and out; the one write test uses a temporary folder.
@Suite("Grok Build tool entry")
struct GrokToolServerConfigurationTests {
    private let destination = URL(fileURLWithPath: "/private/tmp/never-written/config.toml")
    private let cli = "/Applications/Rafu.app/Contents/Resources/bin/rafu"

    private func plan(_ text: String?, removing: Bool = false, cliPath: String? = nil)
        throws -> GrokToolServerConfiguration.Change
    {
        try GrokToolServerConfiguration.plan(
            destination: destination, existing: text.map { Data($0.utf8) },
            cliPath: cliPath ?? cli, entryName: "rafu", removing: removing)
    }

    private func text(_ change: GrokToolServerConfiguration.Change) -> String {
        String(decoding: change.after, as: UTF8.self)
    }

    private var block: String {
        GrokToolServerConfiguration.blockLines(cliPath: cli, entryName: "rafu")
            .joined(separator: "\n") + "\n"
    }

    @Test("The block names the values and holds no token")
    func blockText() {
        let lines = GrokToolServerConfiguration.blockLines(cliPath: cli, entryName: "rafu")
        #expect(lines[0] == GrokToolServerConfiguration.comment)
        #expect(lines[1] == "[mcp_servers.rafu]")
        #expect(lines[2] == "command = \"\(cli)\"")
        #expect(lines[3] == "args = [\"_canvas-mcp\", \"grok\"]")
        #expect(
            lines[4]
                == "env = { RAFU_CANVAS_TOKEN = \"${RAFU_CANVAS_TOKEN:-}\", RAFU_CANVAS_SOCKET = \"${RAFU_CANVAS_SOCKET:-}\", RAFU_CANVAS_BRIDGE_CLI = \"${RAFU_CANVAS_BRIDGE_CLI:-}\", RAFU_CANVAS_GROK = \"${RAFU_CANVAS_GROK:-}\" }"
        )
    }

    @Test("No file and an empty file get the block alone")
    func absentAndEmpty() throws {
        for existing in [nil, ""] as [String?] {
            let change = try plan(existing)
            #expect(text(change) == block)
            #expect(!change.isNoOp)
            #expect(
                GrokToolServerConfiguration.status(
                    existing: change.after, cliPath: cli, entryName: "rafu") == .connected)
        }
    }

    @Test("Connect appends after one empty row and keeps every other byte")
    func appendKeepsBytes() throws {
        let original = "# my settings\n[ui]\ntheme = \"dark\" # keep\n"
        let change = try plan(original)
        #expect(text(change) == original + "\n" + block)
        // A file with no final line break gets one first.
        let bare = try plan("[ui]\ntheme = \"dark\"")
        #expect(text(bare) == "[ui]\ntheme = \"dark\"\n\n" + block)
        // A file that ends with an empty row gets no second one.
        let spaced = try plan("[ui]\n\n")
        #expect(text(spaced) == "[ui]\n\n" + block)
    }

    @Test("Disconnect after Connect gives the original bytes back")
    func roundTrip() throws {
        let original = "[ui]\ntheme = \"dark\"\n\n[mcp_servers.other]\ncommand = \"/bin/x\"\n"
        let connected = try plan(original)
        let removed = try plan(text(connected), removing: true)
        #expect(text(removed) == original)
        #expect(removed.preview.contains("[mcp_servers.rafu]"))
        // Nothing to remove: a no-op.
        #expect(try plan(original, removing: true).isNoOp)
    }

    @Test("Connect again is a no-op; a moved app is stale and Update replaces the block only")
    func updateAndNoOp() throws {
        let connected = text(try plan("[ui]\ntheme = \"dark\"\n"))
        #expect(try plan(connected).isNoOp)
        let moved = "/Applications/Old Rafu.app/Contents/Resources/bin/rafu"
        #expect(
            GrokToolServerConfiguration.status(
                existing: Data(connected.utf8), cliPath: moved, entryName: "rafu") == .stale)
        let update = try plan(connected + "\n[after]\nkey = 1\n", cliPath: moved)
        let expected =
            "[ui]\ntheme = \"dark\"\n\n"
            + GrokToolServerConfiguration.blockLines(cliPath: moved, entryName: "rafu")
            .joined(separator: "\n") + "\n\n[after]\nkey = 1\n"
        #expect(text(update) == expected)
    }

    @Test("A table after the block stays; Disconnect removes only the block")
    func tableAfterBlock() throws {
        let original = block + "\n[mcp_servers.other]\ncommand = \"/bin/x\"\nargs = []\n"
        let removed = try plan(original, removing: true)
        #expect(text(removed) == "\n[mcp_servers.other]\ncommand = \"/bin/x\"\nargs = []\n")
    }

    @Test("A file with CRLF line ends keeps them, and the block uses them")
    func crlf() throws {
        let original = "[ui]\r\ntheme = \"dark\"\r\n"
        let change = try plan(original)
        let expected =
            original + "\r\n"
            + GrokToolServerConfiguration.blockLines(cliPath: cli, entryName: "rafu")
            .joined(separator: "\r\n") + "\r\n"
        #expect(text(change) == expected)
        #expect(text(try plan(text(change), removing: true)) == original)
    }

    @Test("The form that `grok mcp add` writes reads as connected")
    func grokRewrittenForm() {
        let rewritten = """
            [ui]
            theme = "dark"

            [mcp_servers.rafu]
            command = "\(cli)"
            args = [
                "_canvas-mcp",
                "grok",
            ]
            enabled = true

            [mcp_servers.rafu.env]
            RAFU_CANVAS_TOKEN = "${RAFU_CANVAS_TOKEN:-}"
            RAFU_CANVAS_SOCKET = "${RAFU_CANVAS_SOCKET:-}"
            RAFU_CANVAS_BRIDGE_CLI = "${RAFU_CANVAS_BRIDGE_CLI:-}"
            RAFU_CANVAS_GROK = "${RAFU_CANVAS_GROK:-}"

            [mcp_servers.other]
            command = "/bin/echo"
            """
        #expect(
            GrokToolServerConfiguration.status(
                existing: Data(rewritten.utf8), cliPath: cli, entryName: "rafu") == .connected)
        // Update replaces the table and its env table, nothing else.
        let removed = try? plan(rewritten, removing: true)
        #expect(
            removed.map(text)
                == "[ui]\ntheme = \"dark\"\n\n\n[mcp_servers.other]\ncommand = \"/bin/echo\"")
        // Turned off, or a missing value: stale.
        let disabled = rewritten.replacingOccurrences(
            of: "enabled = true", with: "enabled = false")
        #expect(
            GrokToolServerConfiguration.status(
                existing: Data(disabled.utf8), cliPath: cli, entryName: "rafu") == .stale)
        let missing = rewritten.replacingOccurrences(
            of: "RAFU_CANVAS_GROK = \"${RAFU_CANVAS_GROK:-}\"\n", with: "")
        #expect(
            GrokToolServerConfiguration.status(
                existing: Data(missing.utf8), cliPath: cli, entryName: "rafu") == .stale)
    }

    @Test("Each form Rafu cannot reason about is refused, and nothing is planned")
    func refusals() {
        let cases: [(String, String)] = [
            ("second header", block + "\n[mcp_servers.rafu]\ncommand = \"x\"\n"),
            ("root key", "mcp_servers = { rafu = { command = \"x\" } }\n"),
            ("root dotted key", "mcp_servers.rafu.command = \"x\"\n"),
            ("dotted key in the table", "[mcp_servers]\nrafu.command = \"x\"\n"),
            ("inline entry in the table", "[mcp_servers]\nrafu = { command = \"x\" }\n"),
            ("quoted header", "[mcp_servers.\"rafu\"]\ncommand = \"x\"\n"),
            ("multi-line string", "rules = \"\"\"\n[mcp_servers.rafu]\n\"\"\"\n"),
            ("not Rafu's", "[mcp_servers.rafu]\ncommand = \"/bin/x\"\nargs = [\"serve\"]\n"),
            ("sub-table apart", block + "\n[ui]\n\n[mcp_servers.rafu.env]\nA = \"b\"\n"),
            ("open array", "args = [\n\"a\",\n"),
        ]
        for (name, original) in cases {
            #expect(throws: AgentHookConfigurationError.self, "\(name)") {
                try plan(original)
            }
        }
        // Another entry name and a similar name are fine.
        #expect((try? plan("[mcp_servers.rafu-lightning]\ncommand = \"x\"\n")) != nil)
        #expect((try? plan("[mcp_servers]\nother = { command = \"x\" }\n")) != nil)
    }

    @Test("A CLI path Grok would expand or that needs an escape is refused")
    func unsafePath() {
        for path in [
            "/Apps/$HOME/rafu", "/Apps/a\"b/rafu", "/Apps/a\\b/rafu", "/Apps/a\tb/rafu",
            "relative/rafu",
        ] {
            #expect(throws: AgentHookConfigurationError.unexpectedStructure) {
                try plan(nil, cliPath: path)
            }
            #expect(!GrokToolServerConfiguration.isWritablePath(path))
        }
        #expect(GrokToolServerConfiguration.isWritablePath("/Applications/Rafu Lightning.app/x"))
    }

    @Test("The repair reads only the exact block that Connect wrote")
    func entryCommand() {
        let exact = Data(block.utf8)
        #expect(
            GrokToolServerConfiguration.rafuEntryCommand(existing: exact, entryName: "rafu")
                == cli)
        let edited = Data(block.replacingOccurrences(of: "args =", with: "args  =").utf8)
        #expect(
            GrokToolServerConfiguration.rafuEntryCommand(existing: edited, entryName: "rafu")
                == nil)
        #expect(
            GrokToolServerConfiguration.rafuEntryCommand(
                existing: exact, entryName: "rafu-lightning") == nil)
    }

    @Test("The hand-run command quotes an app path with an apostrophe")
    func manualCommandQuotesApostrophe() {
        let command = GrokToolServerConfiguration.manualCommand(
            cliPath: "/Users/o'brien/Rafu.app/Contents/SharedSupport/bin/rafu", entryName: "rafu")
        #expect(
            command.contains(
                "-- '/Users/o'\\''brien/Rafu.app/Contents/SharedSupport/bin/rafu' _canvas-mcp grok")
        )
    }

    @Test("The manual command names every value by reference")
    func manualCommand() {
        let command = GrokToolServerConfiguration.manualCommand(cliPath: cli, entryName: "rafu")
        #expect(
            command.hasPrefix("grok mcp add rafu -e 'RAFU_CANVAS_TOKEN=${RAFU_CANVAS_TOKEN:-}'"))
        #expect(command.hasSuffix("-- '\(cli)' _canvas-mcp grok"))
    }

    @Test("Active only with the token, the socket, the marker and this executable")
    func isActive() {
        let full = [
            "RAFU_CANVAS_TOKEN": "t", "RAFU_CANVAS_SOCKET": "/private/s.sock",
            "RAFU_CANVAS_GROK": "1", "RAFU_CANVAS_BRIDGE_CLI": "/private/rafu",
        ]
        #expect(
            GrokToolServerConfiguration.isActive(
                environment: full, executablePath: "/private/rafu"))
        #expect(
            !GrokToolServerConfiguration.isActive(
                environment: full, executablePath: "/private/other-rafu"))
        // Grok expands an unset value to the empty string.
        for key in full.keys {
            var environment = full
            environment[key] = ""
            #expect(
                !GrokToolServerConfiguration.isActive(
                    environment: environment, executablePath: "/private/rafu"), "\(key)")
        }
    }

    @Test("Apply writes the reviewed bytes, keeps a backup and refuses a changed file")
    func applyWrites() throws {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "grok-config-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "config.toml")
        try Data("[ui]\n".utf8).write(to: file)
        let change = try GrokToolServerConfiguration.prepare(
            destination: file, cliPath: cli, entryName: "rafu", removing: false)
        let backup = try GrokToolServerConfiguration.apply(change)
        #expect(try Data(contentsOf: file) == change.after)
        #expect(backup.map { (try? Data(contentsOf: $0)) == Data("[ui]\n".utf8) } == true)
        #expect(
            GrokToolServerConfiguration.readStatus(
                destination: file, cliPath: cli, entryName: "rafu") == .connected)
        // The file changed after a new review: refused.
        let again = try GrokToolServerConfiguration.prepare(
            destination: file, cliPath: cli, entryName: "rafu", removing: true)
        try Data("[ui]\nchanged = true\n".utf8).write(to: file)
        #expect(throws: AgentHookConfigurationError.changedSinceReview) {
            try GrokToolServerConfiguration.apply(again)
        }
    }

    @Test("Status: unknown files read as unknown, a missing file as not connected")
    func statusIfKnown() throws {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "grok-status-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "config.toml")
        #expect(
            GrokToolServerConfiguration.readStatusIfKnown(
                destination: file, cliPath: cli, entryName: "rafu") == .notConnected)
        try Data("[ui]\n".utf8).write(to: file)
        #expect(
            GrokToolServerConfiguration.readStatusIfKnown(
                destination: file, cliPath: cli, entryName: "rafu") == .notConnected)
        try Data("x = \"\"\"\nmulti\n\"\"\"\n".utf8).write(to: file)
        #expect(
            GrokToolServerConfiguration.readStatusIfKnown(
                destination: file, cliPath: cli, entryName: "rafu") == nil)
    }
}
