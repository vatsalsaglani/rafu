import Foundation
import RafuCore

// The Rafu Ensemble agent skill installer. The historical `Conductor*` names
// stay (ADR 0018 naming split); every user-visible string says "Agent skill".

nonisolated struct ConductorBundledSkillFile: Equatable, Sendable {
    let pathComponents: [String]

    var relativePath: String {
        pathComponents.joined(separator: "/")
    }
}

nonisolated struct ConductorBundledSkillMetadata: Equatable, Sendable {
    let name: String
    let description: String
}

nonisolated enum ConductorBundledSkillError: Error, Equatable, LocalizedError, Sendable {
    case resourcesUnavailable
    case unsafeResourcePath(String)
    case missingResource(String)
    case resourceTooLarge(String)
    case invalidMetadata(String)

    var errorDescription: String? {
        switch self {
        case .resourcesUnavailable:
            "The bundled Rafu agent skill is unavailable."
        case .unsafeResourcePath(let path):
            "Skill resource \"\(path)\" has an unsafe path."
        case .missingResource(let path):
            "Skill resource \"\(path)\" is missing."
        case .resourceTooLarge(let path):
            "Skill resource \"\(path)\" exceeds Rafu's 1 MiB skill-file limit."
        case .invalidMetadata(let detail):
            "The bundled Rafu agent skill has invalid metadata: \(detail)"
        }
    }
}

/// One bundled skill: its folder name and its code-declared files.
nonisolated struct ConductorBundledSkill: Equatable, Sendable {
    let identifier: String
    let files: [ConductorBundledSkillFile]
}

/// Code-declared manifest for one agent skill. Rafu never trusts a
/// resource-directory listing when deciding what to install.
nonisolated struct ConductorBundledSkillCatalog: Sendable {
    /// The first skill: the Ensemble tools. Settings shows its metadata.
    static let skillIdentifier = "rafu-ensemble"
    static let resourceDirectory = "AgentSkills"
    static let maximumSkillFileBytes = 1_048_576
    static let files: [ConductorBundledSkillFile] = [
        .init(pathComponents: ["SKILL.md"]),
        .init(pathComponents: ["references", "tools.md"]),
        .init(pathComponents: ["references", "recipes.md"]),
        .init(pathComponents: ["references", "codex-agents-snippet.md"]),
    ]
    /// Every skill one install writes, first skill first. Each goes into its
    /// own folder beside the others.
    static let skills: [ConductorBundledSkill] = [
        ConductorBundledSkill(identifier: skillIdentifier, files: files),
        ConductorBundledSkill(
            identifier: "rafu-view",
            files: [
                .init(pathComponents: ["SKILL.md"]),
                .init(pathComponents: ["references", "components.md"]),
                .init(pathComponents: ["references", "examples.md"]),
            ]),
        // The upstream spec-language skill (Apache-2.0). `rafu-view` and the
        // `view_render` tool description point at it, so Rafu installs it.
        ConductorBundledSkill(
            identifier: "json-render-swift-use",
            files: [
                .init(pathComponents: ["SKILL.md"]),
                .init(pathComponents: ["LICENSE"]),
                .init(pathComponents: ["NOTICE"]),
                .init(pathComponents: ["references", "spec.md"]),
                .init(pathComponents: ["references", "actions.md"]),
                .init(pathComponents: ["references", "streaming.md"]),
                .init(pathComponents: ["references", "components.md"]),
                .init(pathComponents: ["references", "charts.md"]),
                .init(pathComponents: ["references", "choosing.md"]),
                .init(pathComponents: ["references", "security.md"]),
            ]),
        // The read-only meeting tools (meeting_access, meeting_search,
        // meeting_read). They answer only when the user allows it in Settings.
        ConductorBundledSkill(
            identifier: "rafu-meetings",
            files: [.init(pathComponents: ["SKILL.md"])]),
    ]

    /// The lines of a skill file between these two lines are about views in
    /// replies. An agent gets them only while `CanvasAgentTool.offersReplyView`
    /// is on, and it never gets the two lines.
    static let replyViewsStart = "<!-- rafu:reply-views -->"
    static let replyViewsEnd = "<!-- /rafu:reply-views -->"

    let resourceRootURL: URL
    let manifest: [ConductorBundledSkillFile]
    /// The skill folder name, for example "rafu-ensemble".
    let skill: String
    private let offersReplyViews: Bool

    init(
        resourceRootURL: URL,
        manifest: [ConductorBundledSkillFile] = Self.files,
        skill: String = Self.skillIdentifier,
        offersReplyViews: Bool = CanvasAgentTool.offersReplyView
    ) {
        self.resourceRootURL = resourceRootURL
        self.manifest = manifest
        self.skill = skill
        self.offersReplyViews = offersReplyViews
    }

    /// `Bundle.module` is main-actor isolated in the default-isolated app
    /// target. Resolve only the URL here; bounded file reads happen in the
    /// installer's `@concurrent` methods.
    @MainActor
    static func bundled() throws -> ConductorBundledSkillCatalog {
        guard
            let root = Bundle.rafuResources.url(
                forResource: resourceDirectory,
                withExtension: nil)
        else {
            throw ConductorBundledSkillError.resourcesUnavailable
        }
        return ConductorBundledSkillCatalog(resourceRootURL: root)
    }

    /// One catalog per bundled skill, in `skills` order.
    @MainActor
    static func bundledSkills(offersReplyViews: Bool = CanvasAgentTool.offersReplyView) throws
        -> [ConductorBundledSkillCatalog]
    {
        let root = try bundled().resourceRootURL
        return skills.map {
            ConductorBundledSkillCatalog(
                resourceRootURL: root, manifest: $0.files, skill: $0.identifier,
                offersReplyViews: offersReplyViews)
        }
    }

    /// The text of a skill file for this state of the switch. A part with no end
    /// goes to the end of the file, so a fault never shows it by mistake.
    static func text(_ text: String, offersReplyViews: Bool) -> String {
        guard text.contains(replyViewsStart) else { return text }
        var isInPart = false
        var lines: [Substring] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line == replyViewsStart {
                isInPart = true
            } else if line == replyViewsEnd {
                isInPart = false
            } else if !isInPart || offersReplyViews {
                lines.append(line)
            }
        }
        return lines.joined(separator: "\n")
    }

    /// The bytes that an install writes: the resource, for the state of the switch.
    func data(for file: ConductorBundledSkillFile) throws -> Data {
        let allComponents = [skill] + file.pathComponents
        guard allComponents.allSatisfy(Self.isSafePathComponent) else {
            throw ConductorBundledSkillError.unsafeResourcePath(
                allComponents.joined(separator: "/"))
        }

        let url = allComponents.reduce(resourceRootURL) { partial, component in
            partial.appending(path: component, directoryHint: .notDirectory)
        }
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw ConductorBundledSkillError.missingResource(file.relativePath)
        }
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true else {
            throw ConductorBundledSkillError.missingResource(file.relativePath)
        }
        guard (values.fileSize ?? 0) <= Self.maximumSkillFileBytes else {
            throw ConductorBundledSkillError.resourceTooLarge(file.relativePath)
        }

        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data =
            try handle.read(upToCount: Self.maximumSkillFileBytes + 1)
            ?? Data()
        guard data.count <= Self.maximumSkillFileBytes else {
            throw ConductorBundledSkillError.resourceTooLarge(file.relativePath)
        }
        guard url.pathExtension == "md", let text = String(data: data, encoding: .utf8) else {
            return data
        }
        return Data(Self.text(text, offersReplyViews: offersReplyViews).utf8)
    }

    func metadata() throws -> ConductorBundledSkillMetadata {
        guard let skillFile = manifest.first(where: { $0.relativePath == "SKILL.md" }) else {
            throw ConductorBundledSkillError.invalidMetadata("SKILL.md is not in the manifest.")
        }
        guard let text = String(data: try data(for: skillFile), encoding: .utf8) else {
            throw ConductorBundledSkillError.invalidMetadata("SKILL.md is not UTF-8.")
        }
        let values = try Self.frontmatter(text)
        guard let name = values["name"], !name.isEmpty else {
            throw ConductorBundledSkillError.invalidMetadata("name is missing.")
        }
        guard let description = values["description"], !description.isEmpty else {
            throw ConductorBundledSkillError.invalidMetadata("description is missing.")
        }
        return ConductorBundledSkillMetadata(name: name, description: description)
    }

    /// The `key: value` lines between the leading `---` fences. Keys are
    /// lowercased; values are trimmed. Nested YAML is not supported.
    static func frontmatter(_ text: String) throws -> [String: String] {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map {
            $0.hasSuffix("\r") ? String($0.dropLast()) : String($0)
        }
        guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else {
            throw ConductorBundledSkillError.invalidMetadata("frontmatter is missing.")
        }
        var values: [String: String] = [:]
        for line in lines[1..<end] {
            guard let colon = line.firstIndex(of: ":"), !line.hasPrefix(" ") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { continue }
            values[key] = value
        }
        return values
    }

    static func isSafePathComponent(_ value: String) -> Bool {
        !value.isEmpty && value != "." && value != ".."
            && !value.contains("/") && !value.contains("\\")
    }
}

nonisolated enum ConductorSkillDestination: Equatable, Sendable {
    /// `~/.claude/skills/<skill>`, Claude Code's user skills folder.
    case claudeCode
    /// `~/.codex/skills/<skill>`, Codex's user skills folder
    /// (verified in this repository's planning notes, 2026-10-17).
    case codex
    /// `~/.gemini/config/skills/<skill>`, the Antigravity (`agy`) user skills
    /// folder (named in the `agy` 1.5.20 binary text). `~/.gemini` is also
    /// the Gemini CLI home; Rafu writes only below `config/skills/<skill>`.
    case antigravity
    /// A user-selected skills directory. Rafu creates one folder per skill
    /// (`rafu-ensemble/`, `rafu-view/`, `json-render-swift-use/`) inside it.
    case custom(URL)
}

nonisolated enum ConductorSkillExistingFilePolicy: Equatable, Sendable {
    case requireConfirmation
    case replaceConfirmed
}

nonisolated struct ConductorSkillInstallationResult: Equatable, Sendable {
    let created: [String]
    let replaced: [String]
    let unchanged: [String]
    let conflicts: [String]
    let destinationDescription: String

    var requiresConfirmation: Bool { !conflicts.isEmpty }
    var didChangeAnything: Bool { !created.isEmpty || !replaced.isEmpty }
}

/// One skill at one destination, file by file, before any write.
nonisolated struct ConductorSkillInstallPlan: Equatable, Sendable {
    let skill: String
    /// The skill folder, for example `~/.claude/skills/rafu-ensemble`.
    let folder: String
    /// Files Rafu would create.
    let missing: [String]
    /// Files that differ from this Rafu version; Rafu would replace them.
    let different: [String]
    /// Files that are already the same.
    let identical: [String]

    /// True when the install would write nothing.
    var isInPlace: Bool { missing.isEmpty && different.isEmpty }
    /// True when no file of this skill is there.
    var isAbsent: Bool { different.isEmpty && identical.isEmpty }
}

nonisolated enum ConductorSkillInstallationError: Error, Equatable, LocalizedError, Sendable {
    case pathIsNotDirectory(String)
    case unsafePath(String)
    case destinationFileTooLarge(String)
    case destinationChanged(String)

    var errorDescription: String? {
        switch self {
        case .pathIsNotDirectory(let path):
            "\"\(path)\" already exists with an incompatible file type."
        case .unsafePath(let path):
            "\"\(path)\" must not be a symbolic link."
        case .destinationFileTooLarge(let path):
            "\"\(path)\" exceeds Rafu's 1 MiB skill-file limit."
        case .destinationChanged(let path):
            "\"\(path)\" changed during installation. Nothing was overwritten."
        }
    }
}

/// Explicit, bounded skill installation. All destinations are classified
/// before any directory or file is created. Existing content is never
/// replaced until the caller repeats the action with confirmed replacement.
nonisolated struct ConductorSkillInstaller: Sendable {
    private let catalog: ConductorBundledSkillCatalog
    private let homeDirectory: URL

    init(
        catalog: ConductorBundledSkillCatalog,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) {
        self.catalog = catalog
        self.homeDirectory = homeDirectory
    }

    @concurrent
    func metadata() async throws -> ConductorBundledSkillMetadata {
        try Task.checkCancellation()
        return try catalog.metadata()
    }

    /// The skill folder name this installer writes.
    var skillIdentifier: String { catalog.skill }

    /// The skill folder a destination resolves to.
    func destinationRootURL(for destination: ConductorSkillDestination) -> URL {
        skillsDirectory(for: destination).appending(
            path: catalog.skill,
            directoryHint: .isDirectory)
    }

    /// The files that differ from the bundled ones at `destination`. Writes
    /// nothing, so a multi-skill install can ask before it writes any skill.
    @concurrent
    func conflicts(at destination: ConductorSkillDestination) async throws -> [String] {
        try Task.checkCancellation()
        let root = destinationRootURL(for: destination)
        for directory in destinationDirectories(for: destination, root: root) {
            try validateDirectoryIfPresent(directory)
        }
        var conflicts: [String] = []
        for file in catalog.manifest {
            try Task.checkCancellation()
            let url = file.pathComponents.reduce(root) { partial, component in
                partial.appending(path: component, directoryHint: .notDirectory)
            }
            if try classifyExistingFile(at: url, expected: try catalog.data(for: file))
                == .different
            {
                conflicts.append(file.relativePath)
            }
        }
        return conflicts.sorted()
    }

    /// What an install at `destination` would do, file by file. Writes
    /// nothing. The Agents pane shows it in the Connect review and uses it
    /// for the skill part of an agent's setup state.
    @concurrent
    func plan(at destination: ConductorSkillDestination) async throws -> ConductorSkillInstallPlan {
        try Task.checkCancellation()
        let root = destinationRootURL(for: destination)
        for directory in destinationDirectories(for: destination, root: root) {
            try validateDirectoryIfPresent(directory)
        }
        var missing: [String] = []
        var different: [String] = []
        var identical: [String] = []
        for file in catalog.manifest {
            try Task.checkCancellation()
            let url = file.pathComponents.reduce(root) { partial, component in
                partial.appending(path: component, directoryHint: .notDirectory)
            }
            switch try classifyExistingFile(at: url, expected: try catalog.data(for: file)) {
            case .missing: missing.append(file.relativePath)
            case .different: different.append(file.relativePath)
            case .identical: identical.append(file.relativePath)
            }
        }
        return ConductorSkillInstallPlan(
            skill: catalog.skill, folder: root.path, missing: missing.sorted(),
            different: different.sorted(), identical: identical.sorted())
    }

    @concurrent
    func install(
        at destination: ConductorSkillDestination,
        existingFilePolicy: ConductorSkillExistingFilePolicy = .requireConfirmation
    ) async throws -> ConductorSkillInstallationResult {
        try Task.checkCancellation()
        let root = destinationRootURL(for: destination)
        let destinationDescription = root.path

        let sources = try catalog.manifest.map { file in
            try Task.checkCancellation()
            return (file: file, data: try catalog.data(for: file))
        }
        let targets = sources.map { source in
            let url = source.file.pathComponents.reduce(root) { partial, component in
                partial.appending(path: component, directoryHint: .notDirectory)
            }
            return (
                relativePath: source.file.relativePath,
                data: source.data,
                url: url
            )
        }

        let directories = destinationDirectories(for: destination, root: root)
        for directory in directories {
            try validateDirectoryIfPresent(directory)
        }

        var unchanged: [String] = []
        var conflicts: [String] = []
        for target in targets {
            try Task.checkCancellation()
            switch try classifyExistingFile(at: target.url, expected: target.data) {
            case .missing:
                break
            case .identical:
                unchanged.append(target.relativePath)
            case .different:
                conflicts.append(target.relativePath)
            }
        }

        if !conflicts.isEmpty, existingFilePolicy == .requireConfirmation {
            return ConductorSkillInstallationResult(
                created: [],
                replaced: [],
                unchanged: unchanged.sorted(),
                conflicts: conflicts.sorted(),
                destinationDescription: destinationDescription)
        }

        for directory in directories {
            try Task.checkCancellation()
            try createDirectoryIfMissing(directory)
        }

        var created: [String] = []
        var replaced: [String] = []
        for target in targets where !unchanged.contains(target.relativePath) {
            try Task.checkCancellation()
            switch try classifyExistingFile(at: target.url, expected: target.data) {
            case .identical:
                unchanged.append(target.relativePath)
            case .different:
                guard existingFilePolicy == .replaceConfirmed else {
                    throw ConductorSkillInstallationError.destinationChanged(
                        target.relativePath)
                }
                try target.data.write(to: target.url, options: .atomic)
                replaced.append(target.relativePath)
            case .missing:
                try writeNewFileAtomically(target.data, to: target.url)
                created.append(target.relativePath)
            }
        }

        return ConductorSkillInstallationResult(
            created: created.sorted(),
            replaced: replaced.sorted(),
            unchanged: Array(Set(unchanged)).sorted(),
            conflicts: [],
            destinationDescription: destinationDescription)
    }

    private enum ExistingFile {
        case missing
        case identical
        case different
    }

    /// The folders from the home folder down to the vendor folder, in
    /// order, without the home folder. Each one is checked (no symbolic
    /// link, a real folder) before any write. Empty for a custom folder.
    private func vendorDirectoryChain(for destination: ConductorSkillDestination) -> [URL] {
        let components: [String] =
            switch destination {
            case .claudeCode: [".claude"]
            case .codex: [".codex"]
            case .antigravity: [".gemini", "config"]
            case .custom: []
            }
        var chain: [URL] = []
        var current = homeDirectory
        for component in components {
            current = current.appending(path: component, directoryHint: .isDirectory)
            chain.append(current)
        }
        return chain
    }

    private func skillsDirectory(for destination: ConductorSkillDestination) -> URL {
        guard let vendor = vendorDirectoryChain(for: destination).last else {
            if case .custom(let url) = destination { return url }
            return homeDirectory
        }
        return vendor.appending(path: "skills", directoryHint: .isDirectory)
    }

    private func destinationDirectories(
        for destination: ConductorSkillDestination,
        root: URL
    ) -> [URL] {
        let chain = vendorDirectoryChain(for: destination)
        let ancestors: [URL] =
            chain.isEmpty
            ? [skillsDirectory(for: destination)]
            : [homeDirectory] + chain + [skillsDirectory(for: destination)]
        return ancestors + [
            root,
            root.appending(path: "references", directoryHint: .isDirectory),
        ]
    }

    private func classifyExistingFile(at url: URL, expected: Data) throws -> ExistingFile {
        let manager = FileManager.default
        guard manager.fileExists(atPath: url.path) else { return .missing }
        let values = try url.resourceValues(forKeys: [
            .fileSizeKey,
            .isRegularFileKey,
            .isSymbolicLinkKey,
        ])
        guard values.isSymbolicLink != true else {
            throw ConductorSkillInstallationError.unsafePath(url.path)
        }
        guard values.isRegularFile == true else {
            throw ConductorSkillInstallationError.pathIsNotDirectory(url.path)
        }
        guard (values.fileSize ?? 0) <= ConductorBundledSkillCatalog.maximumSkillFileBytes
        else {
            throw ConductorSkillInstallationError.destinationFileTooLarge(url.path)
        }
        let existing = try Data(contentsOf: url, options: .mappedIfSafe)
        return existing == expected ? .identical : .different
    }

    private func validateDirectoryIfPresent(_ url: URL) throws {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            return
        }
        guard isDirectory.boolValue else {
            throw ConductorSkillInstallationError.pathIsNotDirectory(url.path)
        }
        let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey])
        guard values.isSymbolicLink != true else {
            throw ConductorSkillInstallationError.unsafePath(url.path)
        }
    }

    private func createDirectoryIfMissing(_ url: URL) throws {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) {
            try validateDirectoryIfPresent(url)
            return
        }
        try FileManager.default.createDirectory(
            at: url,
            withIntermediateDirectories: false)
        try validateDirectoryIfPresent(url)
    }

    /// Foundation traps when `.atomic` and `.withoutOverwriting` are combined.
    /// Publish a same-directory temporary file through an atomic hard link so
    /// a destination that appears after classification is never overwritten.
    private func writeNewFileAtomically(_ data: Data, to destination: URL) throws {
        let manager = FileManager.default
        let temporary = destination.deletingLastPathComponent()
            .appending(
                path: ".rafu-skill-\(UUID().uuidString).tmp",
                directoryHint: .notDirectory)
        defer { try? manager.removeItem(at: temporary) }
        try data.write(to: temporary, options: .atomic)
        do {
            try manager.linkItem(at: temporary, to: destination)
        } catch {
            if manager.fileExists(atPath: destination.path) {
                throw ConductorSkillInstallationError.destinationChanged(destination.path)
            }
            throw error
        }
    }
}
