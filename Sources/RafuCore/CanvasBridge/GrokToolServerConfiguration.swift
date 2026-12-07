import Foundation

/// Rafu's one global tool-server entry for Grok Build (`grok`), in
/// `<grok home>/config.toml`:
///
///     # Rafu tools. Rafu wrote this block. Disconnect in Rafu removes it.
///     [mcp_servers.rafu]
///     command = "<app>/Contents/Resources/bin/rafu"
///     args = ["_canvas-mcp", "grok"]
///     env = { RAFU_CANVAS_TOKEN = "${RAFU_CANVAS_TOKEN:-}", … }
///
/// (Rafu Lightning: `[mcp_servers.rafu-lightning]`.) A tool server child of
/// `grok` 2.0.13 gets a minimal environment and does not inherit the Ensemble
/// variables, but Grok expands `${NAME:-}` in an `env` value from its own
/// environment. So the file names the variables and never holds a token. The
/// server is active only when Rafu's own `grok` wrapper set the marker
/// (`isActive`); everywhere else it answers with an empty tool list.
///
/// Rafu has no TOML library. This is a narrow line editor: it appends,
/// replaces or removes Rafu's own block and changes no other byte. It refuses
/// (`unparseableConfiguration` or `unexpectedStructure`) every file it cannot
/// reason about: a multi-line string, a second header for the same entry, a
/// root `mcp_servers` key, a dotted or inline form of the entry, a quoted
/// header, a sub-table of the entry outside its block, or an entry with
/// Rafu's name and other arguments. Grok's own `grok mcp add` rewrites the
/// file: it drops comments, writes `args` on several rows and moves `env` to
/// a `[mcp_servers.<entry>.env]` table. The status read accepts that form.
public nonisolated enum GrokToolServerConfiguration {
    /// The server arguments. An entry with Rafu's name and other arguments is
    /// not Rafu's, and Rafu never changes it.
    public static let arguments = ["_canvas-mcp", "grok"]

    /// The marker that only Rafu's `grok` wrapper sets, and only for an
    /// interactive start with a connected entry.
    public static let attachKey = "RAFU_CANVAS_GROK"

    /// The variables the entry passes to the server by reference, in the
    /// order of the block. Grok expands each from its own environment; an
    /// unset one is the empty string.
    public static let environmentNames = [
        "RAFU_CANVAS_TOKEN", "RAFU_CANVAS_SOCKET", "RAFU_CANVAS_BRIDGE_CLI", attachKey,
    ]

    /// The comment row above Rafu's header.
    public static let comment =
        "# Rafu tools. Rafu wrote this block. Disconnect in Rafu removes it."

    public enum Status: Equatable, Sendable {
        case notConnected
        case connected
        /// Rafu's entry names another program (the app moved), misses a
        /// variable, or is turned off. Settings offers "Update…".
        case stale
    }

    /// One reviewed change of the file.
    public struct Change: Equatable, Identifiable, Sendable {
        public let id: UUID
        public let destination: URL
        public let removing: Bool
        public let entryName: String
        /// The block that Connect adds or Disconnect removes.
        public let preview: String
        /// Nothing to write.
        public let isNoOp: Bool
        public let before: Data?
        public let after: Data
    }

    /// `rafu-lightning` for Rafu Lightning, else `rafu`: the names of the
    /// Antigravity entry.
    public static func entryName(for identity: RafuAppIdentity) -> String {
        AntigravityToolServerConfiguration.entryName(for: identity)
    }

    /// `<grok home>/config.toml`.
    public static func destination(home: URL, environment: [String: String]) -> URL {
        AgentHookGrokConfiguration.grokHome(home: home, environment: environment)
            .appending(path: "config.toml")
    }

    /// `true` when `path` can stand in a TOML basic string with no escape and
    /// Grok does not expand it: no `"`, `\`, `$` and no control character.
    public static func isWritablePath(_ path: String) -> Bool {
        path.hasPrefix("/")
            && !path.unicodeScalars.contains {
                $0 == "\"" || $0 == "\\" || $0 == "$" || $0.properties.generalCategory == .control
            }
    }

    /// The block rows that Connect writes, with no line ends.
    public static func blockLines(cliPath: String, entryName: String) -> [String] {
        let env = environmentNames.map { "\($0) = \"${\($0):-}\"" }.joined(separator: ", ")
        return [
            comment,
            "[mcp_servers.\(entryName)]",
            "command = \"\(cliPath)\"",
            "args = [\"_canvas-mcp\", \"grok\"]",
            "env = { \(env) }",
        ]
    }

    /// The command for a person to run when Rafu cannot edit the file.
    /// `grok mcp add` writes the same entry (checked with `grok` 2.0.13: it
    /// keeps `${NAME:-}` as text).
    public static func manualCommand(cliPath: String, entryName: String) -> String {
        let env = environmentNames.map { "-e '\($0)=${\($0):-}'" }.joined(separator: " ")
        return "grok mcp add \(entryName) \(env) -- \(shellQuoted(cliPath)) _canvas-mcp grok"
    }

    /// One single-quoted shell word; a `'` in the text becomes `'\''`.
    static func shellQuoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    // MARK: Status

    public static func status(existing: Data?, cliPath: String, entryName: String) -> Status {
        guard let existing, let document = try? Document(existing),
            let block = try? document.block(entryName: entryName)
        else { return .notConnected }
        guard block.arguments == arguments else { return .notConnected }
        guard let command = block.command,
            AntigravityToolServerConfiguration.samePath(command, cliPath),
            block.enabled != false,
            block.environment == expectedEnvironment
        else { return .stale }
        return .connected
    }

    /// The status of the file at `destination`. A read error, or a file Rafu
    /// cannot reason about, counts as not connected.
    public static func readStatus(destination: URL, cliPath: String, entryName: String)
        -> Status
    {
        guard let data = try? AgentHookInstaller.readConfiguration(at: destination) else {
            return .notConnected
        }
        return status(existing: data, cliPath: cliPath, entryName: entryName)
    }

    /// The status of the file at `destination`, or `nil` when Rafu cannot
    /// tell: a symbolic link, a file over the size bound, a file Rafu cannot
    /// reason about, or a read error. A missing file is `.notConnected`.
    public static func readStatusIfKnown(destination: URL, cliPath: String, entryName: String)
        -> Status?
    {
        let existing: Data?
        do {
            existing = try AgentHookInstaller.readConfiguration(at: destination)
        } catch {
            return nil
        }
        if let existing {
            // A file the editor cannot reason about: Rafu cannot tell.
            do {
                _ = try Document(existing).block(entryName: entryName)
            } catch {
                return nil
            }
        }
        return status(existing: existing, cliPath: cliPath, entryName: entryName)
    }

    // MARK: Entry command (read only)

    /// The `command` of Rafu's entry, only when the block is exactly the one
    /// that Connect writes for that command. Otherwise nil. The repair of a
    /// stale bundle path uses it, so a block that the user (or Grok) changed
    /// is never repaired without a review.
    public static func rafuEntryCommand(existing: Data?, entryName: String) -> String? {
        guard let existing, let document = try? Document(existing),
            let block = try? document.block(entryName: entryName),
            let command = block.command, isWritablePath(command),
            document.text(of: block.range)
                == blockLines(cliPath: command, entryName: entryName)
        else { return nil }
        return command
    }

    /// The file's bytes and the command of Rafu's exact block. Nil when the
    /// file is missing, cannot be read, or has no exact block.
    public static func readRafuEntryCommand(destination: URL, entryName: String)
        -> (existing: Data, command: String)?
    {
        guard let data = try? AgentHookInstaller.readConfiguration(at: destination),
            let command = rafuEntryCommand(existing: data, entryName: entryName)
        else { return nil }
        return (data, command)
    }

    // MARK: Plan, prepare, apply

    /// Builds the change. Writes nothing.
    public static func plan(
        destination: URL, existing: Data?, cliPath: String, entryName: String, removing: Bool,
        id: UUID = UUID()
    ) throws(AgentHookConfigurationError) -> Change {
        if let existing, existing.count > AgentHookConfiguration.maximumConfigurationBytes {
            throw .configurationTooLarge
        }
        guard removing || isWritablePath(cliPath) else { throw .unexpectedStructure }
        let document = try Document(existing ?? Data())
        let found = try document.block(entryName: entryName)
        if let found, found.arguments != arguments { throw .unexpectedStructure }
        let wanted = blockLines(cliPath: cliPath, entryName: entryName)
        var lines = document.lines
        let preview: String
        let isNoOp: Bool
        if removing {
            guard let found else {
                return Change(
                    id: id, destination: destination, removing: true, entryName: entryName,
                    preview: wanted.joined(separator: "\n"), isNoOp: true, before: existing,
                    after: existing ?? Data())
            }
            preview = document.text(of: found.range).joined(separator: "\n")
            isNoOp = false
            var range = found.range
            // Undo the empty row that Connect put before an appended block.
            if range.upperBound == lines.count, range.lowerBound > 0,
                lines[range.lowerBound - 1].text.trimmingCharacters(in: .whitespaces).isEmpty
            {
                range = (range.lowerBound - 1)..<range.upperBound
            }
            lines.removeSubrange(range)
        } else {
            preview = wanted.joined(separator: "\n")
            let ending = document.lineEnding
            let newLines = wanted.map { Line(text: $0, terminator: ending) }
            if let found {
                isNoOp = document.text(of: found.range) == wanted
                lines.replaceSubrange(found.range, with: newLines)
            } else {
                isNoOp = false
                if var last = lines.last, last.terminator.isEmpty {
                    last.terminator = ending
                    lines[lines.count - 1] = last
                }
                if let last = lines.last,
                    !last.text.trimmingCharacters(in: .whitespaces).isEmpty
                {
                    lines.append(Line(text: "", terminator: ending))
                }
                lines.append(contentsOf: newLines)
            }
        }
        let after = Data(lines.map { $0.text + $0.terminator }.joined().utf8)
        return Change(
            id: id, destination: destination, removing: removing, entryName: entryName,
            preview: preview, isNoOp: isNoOp, before: existing, after: after)
    }

    /// Reads the file and builds the change. Writes nothing.
    public static func prepare(
        destination: URL, cliPath: String, entryName: String, removing: Bool
    ) throws(AgentHookConfigurationError) -> Change {
        let existing: Data?
        do {
            existing = try AgentHookInstaller.readConfiguration(at: destination)
        } catch let error as AgentHookConfigurationError {
            throw error
        } catch {
            throw .fileSystemFailure
        }
        return try plan(
            destination: destination, existing: existing, cliPath: cliPath,
            entryName: entryName, removing: removing)
    }

    /// Writes a reviewed change through the path of the Antigravity entry:
    /// refuses when the file changed after the review, saves a backup of an
    /// existing file first, keeps its mode, writes atomically. Returns the
    /// backup.
    @discardableResult
    public static func apply(_ change: Change, now: Date = Date())
        throws(AgentHookConfigurationError) -> URL?
    {
        let shared = AntigravityToolServerConfiguration.Change(
            id: change.id, destination: change.destination, removing: change.removing,
            entryName: change.entryName, preview: change.preview, isNoOp: change.isNoOp,
            before: change.before, after: change.after)
        return try AntigravityToolServerConfiguration.apply(shared, now: now)
    }

    // MARK: Permission rules

    /// `MCPTool(<entry>__<tool>)` for each tool of Rafu's server, sorted, each
    /// once. Grok names a tool server tool `<server>__<tool>`.
    public static func allowRules(entryName: String) -> [String] {
        let tools = Set(
            AntigravityToolServerConfiguration.messagingToolNames
                + CanvasAgentTool.allCases.map(\.rawValue))
        return tools.sorted().map { "MCPTool(\(entryName)__\($0))" }
    }

    // MARK: Active or inert

    /// True only when all gates hold: the token and socket reached the server
    /// through the entry's `env`, Rafu's `grok` wrapper set the marker, and
    /// the terminal's bridge program is this very executable (so the release
    /// entry does nothing in a Rafu Lightning terminal, and the reverse).
    public static func isActive(environment: [String: String], executablePath: String?) -> Bool {
        guard let token = environment["RAFU_CANVAS_TOKEN"], !token.isEmpty,
            let socket = environment["RAFU_CANVAS_SOCKET"], socket.hasPrefix("/"),
            environment[attachKey] == "1",
            let bridge = environment["RAFU_CANVAS_BRIDGE_CLI"], bridge.hasPrefix("/"),
            let executablePath, executablePath.hasPrefix("/")
        else { return false }
        return AntigravityToolServerConfiguration.samePath(bridge, executablePath)
    }

    // MARK: The line editor

    static var expectedEnvironment: [String: String] {
        Dictionary(uniqueKeysWithValues: environmentNames.map { ($0, "${\($0):-}") })
    }

    struct Line: Equatable {
        var text: String
        var terminator: String
    }

    /// Rafu's block as read from the file.
    struct Block {
        /// The rows from the comment (or the header) to the last row of the
        /// block that is not blank or a comment.
        let range: Range<Int>
        let command: String?
        let arguments: [String]?
        let environment: [String: String]
        let enabled: Bool?
    }

    /// The file split into rows, with the facts the editor needs.
    struct Document {
        let lines: [Line]
        /// `\r\n` when the file uses it, else `\n`.
        let lineEnding: String

        private struct Row {
            /// The row's text with no comment, trimmed; empty for a blank or
            /// comment row and for a row inside a value.
            let content: String
            /// The header's dotted key parts, unquoted.
            let header: [String]?
            let headerIsQuoted: Bool
            let isArrayHeader: Bool
            /// The table the row's key belongs to (`[]` for the root).
            let table: [String]
            /// The key parts of a `key = value` row, unquoted.
            let key: [String]?
            /// The value text of a `key = value` row, with the rows of a
            /// multi-row value joined.
            let value: String?
        }

        private let rows: [Row]

        init(_ data: Data) throws(AgentHookConfigurationError) {
            guard let text = String(data: data, encoding: .utf8) else {
                throw .unparseableConfiguration
            }
            if text.contains("\"\"\"") || text.contains("'''") {
                throw .unparseableConfiguration
            }
            var lines: [Line] = []
            var rest = Substring(text)
            while !rest.isEmpty {
                // `\r\n` is one `Character` in Swift: look for both.
                if let newline = rest.firstIndex(where: { $0 == "\n" || $0 == "\r\n" }) {
                    let row = rest[rest.startIndex..<newline]
                    let terminator = rest[newline] == "\r\n" ? "\r\n" : "\n"
                    lines.append(Line(text: String(row), terminator: terminator))
                    rest = rest[rest.index(after: newline)...]
                } else {
                    lines.append(Line(text: String(rest), terminator: ""))
                    rest = ""
                }
            }
            self.lines = lines
            lineEnding = lines.contains(where: { $0.terminator == "\r\n" }) ? "\r\n" : "\n"
            rows = try Self.scan(lines)
        }

        func text(of range: Range<Int>) -> [String] {
            lines[range].map(\.text)
        }

        /// Rafu's block, `nil` when there is none. Throws for every form the
        /// editor cannot reason about.
        func block(entryName: String) throws(AgentHookConfigurationError) -> Block? {
            let target = ["mcp_servers", entryName]
            var headerIndex: Int?
            for (index, row) in rows.enumerated() {
                if let key = row.key {
                    let full = row.table + key
                    // A root `mcp_servers` key, or the entry as a dotted or
                    // inline key of `[mcp_servers]`.
                    if full.first == "mcp_servers", row.table.count < 2 {
                        if full.count < 2 || full[1] == entryName { throw .unexpectedStructure }
                    }
                }
                guard let header = row.header, header.starts(with: target) else { continue }
                if row.headerIsQuoted || row.isArrayHeader { throw .unexpectedStructure }
                if header.count == 2 {
                    if headerIndex != nil { throw .unexpectedStructure }
                    headerIndex = index
                }
            }
            guard let headerIndex else {
                // A sub-table with no main table.
                if rows.contains(where: { $0.header?.starts(with: target) == true }) {
                    throw .unexpectedStructure
                }
                return nil
            }
            // The block runs to the next header that is not a sub-table of the
            // entry.
            var end = rows.count
            for index in (headerIndex + 1)..<rows.count {
                if let header = rows[index].header, !header.starts(with: target) {
                    end = index
                    break
                }
            }
            // A sub-table of the entry after the block.
            if rows[end...].contains(where: { $0.header?.starts(with: target) == true }) {
                throw .unexpectedStructure
            }
            var last = headerIndex
            for index in headerIndex..<end where !rows[index].content.isEmpty {
                last = index
            }
            var start = headerIndex
            if headerIndex > 0,
                lines[headerIndex - 1].text.trimmingCharacters(in: .whitespaces)
                    == GrokToolServerConfiguration.comment
            {
                start = headerIndex - 1
            }
            var command: String?
            var arguments: [String]?
            var environment: [String: String] = [:]
            var enabled: Bool?
            for index in headerIndex..<end {
                let row = rows[index]
                guard let key = row.key, let value = row.value else { continue }
                if row.table == target, key.count == 1 {
                    switch key[0] {
                    case "command": command = Self.string(value)
                    case "args": arguments = Self.strings(value)
                    case "env":
                        environment.merge(Self.inlineTable(value) ?? [:]) { first, _ in first }
                    case "enabled":
                        enabled = value == "true" ? true : value == "false" ? false : nil
                    default: break
                    }
                } else if row.table == target + ["env"], key.count == 1,
                    let string = Self.string(value)
                {
                    environment[key[0]] = string
                }
            }
            return Block(
                range: start..<(last + 1), command: command, arguments: arguments,
                environment: environment, enabled: enabled)
        }

        // MARK: Scanning

        private static func scan(_ lines: [Line]) throws(AgentHookConfigurationError) -> [Row] {
            var rows: [Row] = []
            var table: [String] = []
            var depth = 0
            var pendingKey: [String]?
            var pendingValue = ""
            var pendingIndex = 0
            for line in lines {
                let (content, newDepth) = try strip(line.text, depth: depth)
                if depth > 0 {
                    // A row inside a multi-row value.
                    pendingValue += " " + content
                    depth = newDepth
                    rows.append(
                        Row(
                            content: content, header: nil, headerIsQuoted: false,
                            isArrayHeader: false, table: table, key: nil, value: nil))
                    if depth == 0, let key = pendingKey {
                        let old = rows[pendingIndex]
                        rows[pendingIndex] = Row(
                            content: old.content, header: nil, headerIsQuoted: false,
                            isArrayHeader: false, table: old.table, key: key,
                            value: pendingValue.trimmingCharacters(in: .whitespaces))
                        pendingKey = nil
                    }
                    continue
                }
                if content.isEmpty {
                    rows.append(
                        Row(
                            content: "", header: nil, headerIsQuoted: false, isArrayHeader: false,
                            table: table, key: nil, value: nil))
                    continue
                }
                if content.hasPrefix("[") {
                    let isArray = content.hasPrefix("[[")
                    let close = isArray ? "]]" : "]"
                    guard content.hasSuffix(close), newDepth == 0 else {
                        throw .unparseableConfiguration
                    }
                    let inner = content.dropFirst(isArray ? 2 : 1).dropLast(isArray ? 2 : 1)
                    let parts = try keyParts(String(inner))
                    table = parts.parts
                    rows.append(
                        Row(
                            content: content, header: parts.parts,
                            headerIsQuoted: parts.quoted, isArrayHeader: isArray, table: table,
                            key: nil, value: nil))
                    continue
                }
                guard let equals = firstEquals(content) else { throw .unparseableConfiguration }
                let key = try keyParts(String(content[content.startIndex..<equals])).parts
                let value = String(content[content.index(after: equals)...])
                    .trimmingCharacters(in: .whitespaces)
                depth = newDepth
                if depth > 0 {
                    pendingKey = key
                    pendingValue = value
                    pendingIndex = rows.count
                    rows.append(
                        Row(
                            content: content, header: nil, headerIsQuoted: false,
                            isArrayHeader: false, table: table, key: nil, value: nil))
                } else {
                    rows.append(
                        Row(
                            content: content, header: nil, headerIsQuoted: false,
                            isArrayHeader: false, table: table, key: key, value: value))
                }
            }
            if depth != 0 { throw .unparseableConfiguration }
            return rows
        }

        /// The row without its comment, trimmed, and the bracket depth after
        /// it. Strings are skipped; an open string at the row end is refused.
        private static func strip(_ text: String, depth: Int)
            throws(AgentHookConfigurationError) -> (String, Int)
        {
            var depth = depth
            var result = ""
            var quote: Character?
            var escaped = false
            for character in text {
                if let open = quote {
                    result.append(character)
                    if open == "\"", escaped {
                        escaped = false
                    } else if open == "\"", character == "\\" {
                        escaped = true
                    } else if character == open {
                        quote = nil
                    }
                    continue
                }
                switch character {
                case "#": return (result.trimmingCharacters(in: .whitespaces), depth)
                case "\"", "'": quote = character
                case "[", "{": depth += 1
                case "]", "}": depth -= 1
                default: break
                }
                if depth < 0 { throw .unparseableConfiguration }
                result.append(character)
            }
            if quote != nil { throw .unparseableConfiguration }
            return (result.trimmingCharacters(in: .whitespaces), depth)
        }

        /// The first `=` outside a string.
        private static func firstEquals(_ text: String) -> String.Index? {
            var quote: Character?
            for index in text.indices {
                let character = text[index]
                if let open = quote {
                    if character == open { quote = nil }
                    continue
                }
                if character == "\"" || character == "'" { quote = character }
                if character == "=" { return index }
            }
            return nil
        }

        /// The parts of a dotted key, each trimmed and unquoted.
        private static func keyParts(_ text: String)
            throws(AgentHookConfigurationError) -> (parts: [String], quoted: Bool)
        {
            var parts: [String] = []
            var quoted = false
            for raw in text.split(separator: ".", omittingEmptySubsequences: false) {
                let part = raw.trimmingCharacters(in: .whitespaces)
                if part.count >= 2,
                    (part.hasPrefix("\"") && part.hasSuffix("\""))
                        || (part.hasPrefix("'") && part.hasSuffix("'"))
                {
                    quoted = true
                    parts.append(String(part.dropFirst().dropLast()))
                } else if part.isEmpty || part.contains(where: { $0 == "\"" || $0 == "'" }) {
                    throw .unparseableConfiguration
                } else {
                    parts.append(part)
                }
            }
            return (parts, quoted)
        }

        /// A basic string with no escape, or a literal string.
        static func string(_ value: String) -> String? {
            let value = value.trimmingCharacters(in: .whitespaces)
            guard value.count >= 2 else { return nil }
            if value.hasPrefix("\""), value.hasSuffix("\"") {
                let inner = value.dropFirst().dropLast()
                guard !inner.contains("\\"), !inner.contains("\"") else { return nil }
                return String(inner)
            }
            if value.hasPrefix("'"), value.hasSuffix("'") {
                let inner = value.dropFirst().dropLast()
                guard !inner.contains("'") else { return nil }
                return String(inner)
            }
            return nil
        }

        /// `[ "a", "b", ]` as strings; nil for any other form.
        static func strings(_ value: String) -> [String]? {
            let value = value.trimmingCharacters(in: .whitespaces)
            guard value.hasPrefix("["), value.hasSuffix("]") else { return nil }
            let inner = value.dropFirst().dropLast().trimmingCharacters(in: .whitespaces)
            guard !inner.isEmpty else { return [] }
            var items = inner.split(separator: ",", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            if items.last == "" { items.removeLast() }
            var result: [String] = []
            for item in items {
                guard let string = string(item) else { return nil }
                result.append(string)
            }
            return result
        }

        /// `{ A = "x", B = "y" }` as strings; nil for any other form.
        static func inlineTable(_ value: String) -> [String: String]? {
            let value = value.trimmingCharacters(in: .whitespaces)
            guard value.hasPrefix("{"), value.hasSuffix("}") else { return nil }
            let inner = value.dropFirst().dropLast().trimmingCharacters(in: .whitespaces)
            guard !inner.isEmpty else { return [:] }
            var result: [String: String] = [:]
            for item in inner.split(separator: ",") {
                let pair = item.split(separator: "=", maxSplits: 1)
                guard pair.count == 2,
                    let string = string(String(pair[1]))
                else { return nil }
                let key = pair[0].trimmingCharacters(in: .whitespaces)
                guard !key.isEmpty else { return nil }
                result[key] = string
            }
            return result
        }
    }
}
