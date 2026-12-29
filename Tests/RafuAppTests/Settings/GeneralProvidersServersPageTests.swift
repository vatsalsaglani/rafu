import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

@MainActor
private func height(_ view: some View, _ width: CGFloat, isNarrow: Bool = false) -> CGFloat {
    NSHostingView(
        rootView: view.frame(width: width).environment(\.settingsIsNarrow, isNarrow)
            .rafuTheme(RafuThemeCatalog.indigo)
    ).fittingSize.height
}

/// `withTemporaryDirectory` cannot take a closure of the main actor.
nonisolated enum TestFolder {
    static func make() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(
            path: "rafu-settings-test-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func remove(_ url: URL) { try? FileManager.default.removeItem(at: url) }
}

@Suite("Settings: the General page")
struct GeneralSettingsPageTests {
    private typealias Words = GeneralSettingsPresentation

    @Test("Each row has one sentence for each state")
    func sentences() {
        #expect(Words.automaticUpdates(true) == "One time each day.")
        #expect(Words.automaticUpdates(false) == "Only when you ask.")
        #expect(Words.checkNow(version: "0.2.0", isBusy: false) == "You have version 0.2.0.")
        #expect(Words.checkNow(version: "0.2.0", isBusy: true).contains("in progress"))
        #expect(Words.colouredFileIcons(true) == "In the Files list and in tabs.")
        #expect(Words.colouredFileIcons(false) == nil)
        #expect(Words.commandLineTool("rafu") == "rafu, in the app")
        #expect(Words.imageFolderRefused.contains("${name}.assets"))
    }

    @Test("The update rows are off only while Rafu cannot update itself, and say why")
    func updateReason() {
        #expect(Words.updateReason(isRunning: true, explanation: nil) == nil)
        #expect(
            Words.updateReason(isRunning: false, explanation: "Rafu Lightning does not.")
                == "Rafu Lightning does not.")
        #expect(Words.updateReason(isRunning: false, explanation: nil) != nil)
        let details = SettingsRowID.automaticUpdates.info
        #expect(details.details?.contains("only after you click Install") == true)
        #expect(details.details?.contains("no information about your Mac") == true)
    }

    @Test("The files have the colours of the real rule", arguments: [true, false], [true, false])
    func files(colours: Bool, memory: Bool) {
        let description = FilesDescription(showsColours: colours, showsMemory: memory)
        #expect(description.files.count(where: \.isSelected) == 1)
        for file in description.files {
            #expect(file.icon == FileIconProvider.fileIcon(named: file.name))
            #expect(
                file.tint
                    == FileIconMonochrome.tint(
                        file.icon, coloured: colours, isSelected: file.isSelected))
        }
        #expect(description.result.contains("does not show memory") == !memory)
        #expect(description.result.contains("are quiet") == !colours)
    }

    @Test("The files picture has one height in each state")
    @MainActor
    func steadyHeight() {
        let heights = Set(
            [(true, true), (true, false), (false, true), (false, false)].map {
                height(
                    FilesDrawing(description: .init(showsColours: $0.0, showsMemory: $0.1)), 230)
            })
        #expect(heights.count == 1, "\(heights)")
        let folders = Set(
            ["assets", "", "../x", "a/very/long/folder/name/that/does/not/fit/${name}.assets"].map {
                height(MarkdownImagePicture(template: $0), 230)
            })
        #expect(folders.count == 1, "\(folders)")
    }

    /// The picture against the code that stores an image.
    @Test(
        "The image goes where the picture shows it",
        arguments: ["assets", "", "  ", "${name}.assets", "my images/x", "../up", "/tmp", "~/x"])
    func markdownParity(template: String) async throws {
        let picture = MarkdownImageDescription(template: template)
        try await withTemporaryDirectory { directory in
            let notes = directory.appending(path: "notes")
            try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
            let bitmap = try #require(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1, bitsPerSample: 8,
                    samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            let image = directory.appending(path: "image.png")
            try #require(bitmap.representation(using: .png, properties: [:])).write(to: image)
            let used = MarkdownImageFolder.used(template)
            do {
                let path = try await MarkdownImageAssetWriter().store(
                    .fileURL(image), for: notes.appending(path: "plan.md"), folderTemplate: used)
                let stored = try #require(picture.stored)
                #expect(
                    FileManager.default.fileExists(atPath: directory.appending(path: stored).path))
                #expect(picture.link == "![Image](\(path))")
            } catch is MarkdownImageAssetError {
                #expect(picture.stored == nil)
                #expect(picture.result.contains(MarkdownImageDescription.refused))
            }
        }
    }
}

@Suite("Settings: the Providers & keys page")
struct ProvidersSettingsPageTests {
    /// AI completion sends text while the user types. The picture says that a
    /// key is used only for an action of the user, thus its text must change
    /// before that feature is available.
    @Test("The sentence about the key is true: no feature uses it while you type")
    @MainActor
    func keyOnlyForActions() {
        #expect(!WorkspaceSession.isAICompletionFeatureAvailable)
    }

    private typealias Words = ProvidersSettingsPresentation

    private static let openAI = AIProviderConfiguration(name: "Work OpenAI", kind: .openAI)
    private static let anthropic = AIProviderConfiguration(name: "Claude", kind: .anthropic)
    private static let lists: [[AIProviderConfiguration]] = [
        [], [openAI], [anthropic], [anthropic, openAI], [openAI, anthropic],
    ]

    /// The picture against the code that the features call.
    @Test("Each box says what the feature would use", arguments: lists)
    func parity(saved: [AIProviderConfiguration]) async throws {
        let selections: [UUID?] = [nil, UUID()] + saved.map(\.id)
        let keySets: [Set<UUID>] = [[], [Self.openAI.id], Set(saved.map(\.id))]
        for selected in selections {
            for keys in keySets {
                let store = MemoryProviderStore(all: saved, selected: selected)
                let secrets = KeysThatExist(ids: keys)
                let steps = ProviderUseDescription(
                    saved: saved, selectedID: selected, keyIDs: keys
                ).steps
                #expect(steps.count == 4)
                let inUse = try await store.configurationInUse()
                let hasKey = inUse.map { keys.contains($0.id) } ?? false
                for step in steps where step.title != "Voice" {
                    #expect(step.isReady == hasKey)
                    if let inUse { #expect(step.state.contains(inUse.name)) }
                }
                let voice = try #require(steps.first { $0.title == "Voice" })
                #expect(
                    await voice.isReady
                        == VoiceKeyResolver.hasOpenAIKey(configurations: store, secrets: secrets))
                #expect(!voice.state.contains(Self.anthropic.name))
            }
        }
    }

    @Test("The rule: the selected provider, else the first; Voice only an OpenAI one")
    func selection() {
        let all = [Self.anthropic, Self.openAI]
        #expect(AIProviderSelection.inUse(all, selectedID: Self.openAI.id) == Self.openAI)
        #expect(AIProviderSelection.inUse(all, selectedID: nil) == Self.anthropic)
        #expect(AIProviderSelection.inUse(all, selectedID: UUID()) == Self.anthropic)
        #expect(AIProviderSelection.inUse([], selectedID: UUID()) == nil)
        #expect(AIProviderSelection.forVoice(all, selectedID: Self.anthropic.id) == Self.openAI)
        #expect(AIProviderSelection.forVoice([Self.anthropic], selectedID: nil) == nil)
    }

    @Test("The page knows that a key exists and never reads it")
    @MainActor
    func keysAreNotRead() async {
        let store = MemoryProviderStore(all: [Self.openAI, Self.anthropic], selected: nil)
        let model = AIProviderSettingsModel(
            configurationStore: store, secretStore: KeysThatExist(ids: [Self.openAI.id]))
        await model.load()
        #expect(model.selectedID == Self.openAI.id && model.storedSelectedID == Self.openAI.id)
        #expect(model.storedKeyIDs == [Self.openAI.id])
        #expect(model.hasStoredAPIKey && model.apiKey.isEmpty)
        #expect(model.savedConfigurations.count == 2)

        await model.select(Self.anthropic.id)
        #expect(!model.hasStoredAPIKey)
        #expect(model.draftModel == Self.anthropic.model)
        #expect(await store.selectedConfigurationID() == Self.anthropic.id)

        // An added provider is not in use before Save.
        model.add(.google)
        #expect(!model.hasStoredAPIKey)
        #expect(model.savedConfigurations.count == 2)
        #expect(model.storedSelectedID == Self.anthropic.id)
    }

    @Test("The pointer on a provider shows its result and stores nothing")
    @MainActor
    func hoverStoresNothing() async {
        let store = MemoryProviderStore(all: [Self.openAI, Self.anthropic], selected: nil)
        let model = AIProviderSettingsModel(
            configurationStore: store, secretStore: KeysThatExist(ids: []))
        await model.load()
        let preview = SettingsPreviewModel()
        let selected = model.storedSelectedID
        #expect(ProviderUsePicture.shown(selected, preview: preview) == Self.openAI.id)
        preview.hover(
            .aiProviders, value: .choice(Self.anthropic.id.uuidString), isInside: true)
        #expect(ProviderUsePicture.shown(selected, preview: preview) == Self.anthropic.id)
        #expect(await store.selectedConfigurationID() == Self.openAI.id)
        #expect(model.changeCount == 0)
        preview.leave(.aiProviders)
        #expect(ProviderUsePicture.shown(selected, preview: preview) == Self.openAI.id)
    }

    @Test("Advanced counts its fields, and an address that the user must give is not in it")
    func advanced() {
        #expect(Words.advancedCount(.openAI) == 3)
        #expect(Words.advancedCount(.anthropic) == 2 && Words.advancedCount(.google) == 2)
        #expect(Words.advancedCount(.openAICompatible) == 2)
        #expect(Words.showsBaseURLFirst(.openAICompatible) && !Words.showsBaseURLFirst(.openAI))
        #expect(Words.detail(Self.openAI, isSaved: false) == "Not saved yet")
        #expect(Words.detail(Self.openAI, isSaved: true) == Self.openAI.displayModelName)
        #expect(Words.removeProvider("A").contains("deletes its key from the Keychain"))
        #expect(Words.removeKey("A").contains("deletes the key"))
        let details = SettingsRowID.aiProviders.info
        #expect(details.leavesThisMac?.contains("the diff that you select") == true)
        #expect(details.details?.contains("The alias is never sent") == true)
    }

    @Test("A removal of a provider or a key asks first")
    func confirmations() throws {
        let source = try String(
            contentsOf: SettingsSourceRoot.url.appending(
                path: "AI/AIProviderSettingsSection.swift"),
            encoding: .utf8)
        for call in ["model.beginDelete()", "model.beginRemoveAPIKey()"] {
            let parts = source.components(separatedBy: call)
            #expect(parts.count == 2 && parts[0].contains("RafuConfirmPopup("))
        }
    }

    @Test("The picture has one height for each provider and key", arguments: [660, 540])
    @MainActor
    func steadyHeight(width: CGFloat) {
        let long = AIProviderConfiguration(
            name: "A provider with a very long name that does not fit", kind: .openAI)
        var heights: Set<CGFloat> = []
        for (saved, keys) in [
            ([], []), ([Self.openAI], []), ([Self.openAI], [Self.openAI.id]), ([long], [long.id]),
        ] as [([AIProviderConfiguration], Set<UUID>)] {
            let steps = ProviderUseDescription(saved: saved, selectedID: nil, keyIDs: keys).steps
            heights.insert(height(SettingsChainDrawing(steps: steps), width, isNarrow: width < 600))
        }
        #expect(heights.count == 1, "\(heights)")
    }

    @Test("Four boxes have two lines when there is little room")
    func columns() {
        let largest = RafuInterfaceTextSize.larger.scale
        #expect(SettingsChainDrawing.columns(4, isNarrow: false, scale: 1) == 4)
        #expect(SettingsChainDrawing.columns(4, isNarrow: true, scale: 1) == 2)
        #expect(SettingsChainDrawing.columns(4, isNarrow: false, scale: largest) == 2)
        #expect(SettingsChainDrawing.columns(3, isNarrow: true, scale: 1) == 3)
        #expect(SettingsChainDrawing.columns(3, isNarrow: true, scale: largest) == 1)
    }
}

@Suite("Settings: the Language Servers page")
struct LanguageServersSettingsPageTests {
    private typealias Words = LanguageServersSettingsPresentation
    private typealias Row = LanguageServersCatalogModel.CatalogRowState
    private typealias Approval = WorkspaceTrustSettingsModel.TrustApprovalRow

    private static func rows(_ ready: Set<String>) -> [Row] {
        CuratedCatalog.servers.map {
            Row(
                id: $0.id, descriptor: $0,
                installState: ready.contains($0.id) ? .availableViaToolchain : .notInstalled,
                progressActive: false)
        }
    }

    private static func approval(_ server: String, in workspace: String = "/Code/atlas") -> Approval
    {
        Approval(workspaceKey: workspace, workspaceDisplayName: "atlas", serverID: server)
    }

    @Test("Each state has its words")
    func sentences() throws {
        #expect(Words.state(.availableViaToolchain) == "Available with the toolchain")
        #expect(Words.state(.unavailableToolchain) == "Toolchain not found")
        #expect(
            Words.pack(
                ["pyright", "typescript-language-server"],
                states: ["pyright": .installed(version: "1")])
                == "pyright and typescript-language-server · 1 of 2 installed")
        #expect(
            Words.languages(["typescript", "typescriptreact", "javascript", "javascriptreact"])
                == "typescript, javascript")
        #expect(Words.languages(["c", "cpp"]) == "c, cpp")
        #expect(Words.trusted(isEmpty: true).hasPrefix("No workspace"))
        #expect(Words.trusted(isEmpty: false) == "A server runs only in these workspaces.")
        let gopls = try #require(CuratedCatalog.servers.first { $0.id == "gopls" })
        let swift = try #require(CuratedCatalog.servers.first { $0.id == "sourcekit-lsp" })
        #expect(Words.need(gopls).mark == "Needs Go" && Words.need(swift).mark == "Needs Xcode")
        #expect(!Words.isLocalFile(gopls))
        #expect(
            SettingsRowID.languageServers.info.details?.contains("only when you install it") == true
        )
        #expect(
            SettingsRowID.trustedWorkspaces.info.details?.contains("continues until it is idle")
                == true)
    }

    /// The picture against the code that starts a server.
    @Test("A server can run only when it is ready and trusted", arguments: [true, false])
    func parity(isReady: Bool) {
        let gopls = URL(filePath: "/nowhere/gopls")
        for approvals in [[], [Self.approval("gopls")], [Self.approval("clangd")]] {
            let description = LanguageServerDescription(
                rows: Self.rows(isReady ? ["gopls"] : []), approvals: approvals)
            let trusted = Set(approvals.map(\.serverID))
            let resolver = InstalledServerResolver(
                goplsExecutableURL: isReady ? gopls : nil, isTrusted: { trusted.contains($0) })
            #expect(!description.canRun.isEmpty == (resolver.resolve(languageID: "go") != nil))
            #expect(
                description.steps.map(\.isReady) == [
                    isReady, !approvals.isEmpty, !description.canRun.isEmpty,
                ])
        }
    }

    @Test("The pointer on a button shows the state after it")
    @MainActor
    func preview() {
        let rows = Self.rows(["gopls"])
        let approvals = [Self.approval("gopls"), Self.approval("clangd", in: "/Code/b")]
        func after(_ row: SettingsRowID, _ id: String) -> LanguageServerDescription {
            let shown = LanguageServerPicture.shown(
                rows: rows, approvals: approvals, hovered: .init(row: row, value: .choice(id)))
            return LanguageServerDescription(rows: shown.rows, approvals: shown.approvals)
        }
        #expect(LanguageServerDescription(rows: rows, approvals: approvals).canRun == ["gopls"])
        #expect(after(.languageServers, "clangd").canRun == ["gopls", "clangd"])
        #expect(after(.languageServers, "gopls").ready.isEmpty)
        #expect(after(.serverPack, "node-web-tools").ready.count == 3)
        #expect(after(.trustedWorkspaces, approvals[0].id).canRun.isEmpty)
        #expect(after(.trustedWorkspaces, approvals[0].id).trustedWorkspaces.count == 1)
    }

    @Test("A visit to the page downloads nothing, and Install only asks")
    @MainActor
    func nothingStarts() async throws {
        let directory = try TestFolder.make()
        defer { TestFolder.remove(directory) }
        let downloader = FixtureAssetDownloader(fixtureURL: directory.appending(path: "none"))
        let model = LanguageServersCatalogModel(
            userEntryStore: UserEntryStore(baseDirectory: directory),
            layout: InstallLayout(baseDirectory: directory), downloader: downloader)
        await model.load()
        model.beginInstall(id: "clangd")
        #expect(model.presentedConsent != nil)
        #expect(model.rows.allSatisfy { !$0.progressActive })
        #expect(await downloader.downloadCount == 0)
    }

    @Test("The list of approvals is read again when the page shows")
    @MainActor
    func approvalsAreReadAgain() async throws {
        let directory = try TestFolder.make()
        defer { TestFolder.remove(directory) }
        let store = WorkspaceTrustStore(baseDirectory: directory)
        let model = WorkspaceTrustSettingsModel(store: store)
        await model.reload()
        #expect(model.rows.isEmpty)
        try await store.approve(serverID: "clangd", forWorkspaceKey: "/Code/atlas")
        await model.reload()
        #expect(model.rows.map(\.serverID) == ["clangd"])
    }

    @Test("An uninstall and a removal ask first")
    func confirmations() throws {
        let source = try String(
            contentsOf: SettingsSourceRoot.url.appending(
                path: "Settings/LanguageServersSettingsSection.swift"), encoding: .utf8)
        for call in ["model.beginUninstall(id: id)", "model.beginRemoveUserEntry(id: id)"] {
            let parts = source.components(separatedBy: call)
            #expect(parts.count == 2 && parts[0].contains("RafuConfirmPopup("))
        }
        #expect(Words.uninstall("X").contains("install it again"))
        #expect(Words.remove("X").contains("stay on this Mac"))
    }
}

private actor MemoryProviderStore: AIProviderConfigurationStoring {
    private var all: [AIProviderConfiguration]
    private var selected: UUID?

    init(all: [AIProviderConfiguration], selected: UUID?) {
        self.all = all
        self.selected = selected
    }

    func load() async throws -> [AIProviderConfiguration] { all }
    func save(_ configurations: [AIProviderConfiguration]) async throws { all = configurations }
    func selectedConfigurationID() async -> UUID? { selected }
    func setSelectedConfigurationID(_ id: UUID?) async { selected = id }
}

/// Knows which keys exist. A read of a key fails the test.
private nonisolated struct KeysThatExist: AISecretStoring {
    let ids: Set<UUID>
    func secret(for configurationID: UUID) async throws -> String? {
        Issue.record("The page must not read the key")
        return nil
    }
    func setSecret(_ secret: String, for configurationID: UUID) async throws {}
    func removeSecret(for configurationID: UUID) async throws {}
    func hasSecret(for configurationID: UUID) async -> Bool { ids.contains(configurationID) }
}
