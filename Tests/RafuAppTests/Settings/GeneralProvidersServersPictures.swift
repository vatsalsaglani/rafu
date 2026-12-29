import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// Off in a normal run, as `SettingsPictures`: the states of the General,
/// Providers & keys and Language Servers pages for the pictures beside the
/// design. Invented values only: no key, server or workspace of the user.
@Suite("Pictures of the General, Providers and Language Servers pages", .serialized)
@MainActor
struct GeneralProvidersServersPictures {
    private static let widths: [(String, CGFloat)] = [("", 900), ("-narrow", 640)]

    @Test("Draws the General page", .enabled(if: SettingsPictures.isOn))
    func general() async throws {
        _ = SettingsPictures()
        try await drawGeneral("gen-default")
        try await drawGeneral("gen-on") { _, stored in
            stored.set(true, forKey: FileIconProvider.colouredFileIconsKey)
            stored.set(true, forKey: "showsProcessMemory")
            stored.set("${name}.assets", forKey: MarkdownImageFolder.defaultsKey)
        }
        try await drawGeneral("gen-hover-icons") { preview, _ in
            preview.hover(.colouredFileIcons, value: .flag(true), isInside: true)
        }
        try await drawGeneral("gen-lightning", availability: .lightning) { _, stored in
            stored.set("../images", forKey: MarkdownImageFolder.defaultsKey)
        }
    }

    private func drawGeneral(
        _ name: String, availability: AppUpdateAvailability = .available,
        prepare: (SettingsPreviewModel, UserDefaults) -> Void = { _, _ in }
    ) async throws {
        for (suffix, width) in Self.widths {
            let suite = TestDefaultsSuite.name("general-picture")
            defer { TestDefaultsSuite.remove(suite) }
            let defaults = try #require(UserDefaults(suiteName: suite))
            let updater = PictureUpdater()
            let updates = AppUpdateStore(
                updater: updater, availability: { availability }, version: "0.1.0-dev",
                defaults: defaults)
            updates.start()
            updater.onUpdateEvent?(.found(version: "0.2.0"))
            let preview = SettingsPreviewModel()
            prepare(preview, defaults)
            try await draw(name + suffix, .general, width: width, height: 700, defaults) {
                GeneralSettingsPage(updates: updates, filesPreview: preview)
            }
        }
    }

    @Test("Draws the Providers page", .enabled(if: SettingsPictures.isOn))
    func providers() async throws {
        _ = SettingsPictures()
        let openAI = AIProviderConfiguration(name: "OpenAI", kind: .openAI)
        let claude = AIProviderConfiguration(
            name: "Work Claude", kind: .anthropic, modelAlias: "Fast drafts")
        try await drawProviders("prov-default", [openAI], keys: [openAI.id])
        try await drawProviders(
            "prov-advanced", [openAI, claude], keys: [openAI.id], opensAdvanced: true)
        try await drawProviders("prov-none", [], keys: [])
        try await drawProviders("prov-hover", [openAI, claude], keys: [openAI.id]) {
            $0.hover(.aiProviders, value: .choice(claude.id.uuidString), isInside: true)
        }
    }

    private func drawProviders(
        _ name: String, _ saved: [AIProviderConfiguration], keys: Set<UUID>,
        opensAdvanced: Bool = false, prepare: (SettingsPreviewModel) -> Void = { _ in }
    ) async throws {
        for (suffix, width) in Self.widths {
            let suite = TestDefaultsSuite.name("providers-picture")
            defer { TestDefaultsSuite.remove(suite) }
            let defaults = try #require(UserDefaults(suiteName: suite))
            let model = AIProviderSettingsModel(
                configurationStore: PictureProviders(all: saved),
                secretStore: PictureKeys(ids: keys))
            await model.load()
            let preview = SettingsPreviewModel()
            prepare(preview)
            try await draw(name + suffix, .providers, width: width, height: 560, defaults) {
                ProvidersSettingsPage(model: model, preview: preview, opensAdvanced: opensAdvanced)
            }
        }
    }

    @Test("Draws the Language Servers page", .enabled(if: SettingsPictures.isOn))
    func languageServers() async throws {
        _ = SettingsPictures()
        try await drawServers("lsp-default", installed: [])
        try await drawServers("lsp-hover", installed: ["marksman"], showsAdvanced: true) {
            $0.hover(
                .trustedWorkspaces, value: .choice("/Users/you/Code/atlas-api#sourcekit-lsp"),
                isInside: true)
        }
        try await drawServers("lsp-empty", installed: ["marksman"], trusts: false)
        try await drawServers(
            "lsp-installed", installed: ["marksman", "typescript-language-server"],
            showsAdvanced: true, custom: ["taplo", "zls"])
    }

    private func drawServers(
        _ name: String, installed: [String], trusts: Bool = true, showsAdvanced: Bool = false,
        custom: [String] = [],
        prepare: (SettingsPreviewModel) -> Void = { _ in }
    ) async throws {
        for (suffix, width) in Self.widths {
            let suite = TestDefaultsSuite.name("servers-picture")
            defer { TestDefaultsSuite.remove(suite) }
            let defaults = try #require(UserDefaults(suiteName: suite))
            let directory = try TestFolder.make()
            defer { TestFolder.remove(directory) }
            let layout = InstallLayout(baseDirectory: directory)
            for server in CuratedCatalog.servers where installed.contains(server.id) {
                let binary = try #require(layout.installedBinaryURL(descriptor: server))
                try FileManager.default.createDirectory(
                    at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data().write(to: binary)
                try FileManager.default.setAttributes(
                    [.posixPermissions: 0o755], ofItemAtPath: binary.path)
            }
            let store = WorkspaceTrustStore(baseDirectory: directory)
            if trusts {
                try await store.approve(
                    serverID: "sourcekit-lsp", forWorkspaceKey: "/Users/you/Code/atlas-api")
            }
            let model = LanguageServersCatalogModel(
                userEntryStore: UserEntryStore(baseDirectory: directory), layout: layout,
                downloader: FixtureAssetDownloader(fixtureURL: directory))
            await model.load()
            for (index, name) in custom.enumerated() {
                var draft = LanguageServersCatalogModel.UserEntryDraft()
                draft.id = name
                draft.languageIDsText = index == 0 ? "toml" : "zig"
                draft.sourceKind = .localBinary
                // One file that is there, and one that is not.
                draft.localBinaryPathText = index == 0 ? "/usr/bin/true" : "/nowhere/zls"
                try await model.addUserEntry(draft)
            }
            let trust = WorkspaceTrustSettingsModel(store: store)
            await trust.reload()
            let preview = SettingsPreviewModel()
            prepare(preview)
            try await draw(
                name + suffix, .languageServers, width: width, height: custom.isEmpty ? 760 : 880,
                defaults,
                advanced: showsAdvanced ? .customServer : nil
            ) {
                LanguageServersSettingsPage(model: model, trust: trust, preview: preview)
            }
        }
    }

    /// The Settings window as `RafuSettingsView` draws it, with one page.
    private func draw(
        _ name: String, _ pane: SettingsPane, width: CGFloat, height: CGFloat,
        _ defaults: UserDefaults, advanced: SettingsRowID? = nil,
        @ViewBuilder page: @escaping () -> some View
    ) async throws {
        let window = SettingsWindowModel(pane: pane)
        if let advanced { window.toggleAdvanced(advanced.info.sectionID) }
        try await SettingsPictures.drawView(name, width: width, height: height) {
            VStack(spacing: 0) {
                SettingsTitleRow(title: pane.title)
                SettingsWindowFrame(window: window) { _ in page() }
            }
            .modifier(PictureWindowChrome())
            .navigationTitle(pane.title)
            .defaultAppStorage(defaults)
        }
    }
}

private struct PictureWindowChrome: ViewModifier {
    @Environment(\.rafuTheme) private var theme

    func body(content: Content) -> some View {
        content
            .background(theme.palette.appBackground)
            .background(FlatWindowChrome(titleBarColor: NSColor(theme.palette.appBackground)))
    }
}

@MainActor
private final class PictureUpdater: AppUpdater {
    var automaticallyChecksForUpdates = true
    var onCanCheckForUpdatesChange: ((Bool) -> Void)?
    var onUpdateEvent: ((AppUpdateEvent) -> Void)?
    func start(allowedChannels: Set<String>) throws {}
    func checkForUpdates() {}
}

private nonisolated struct PictureProviders: AIProviderConfigurationStoring {
    let all: [AIProviderConfiguration]
    func load() async throws -> [AIProviderConfiguration] { all }
    func save(_ configurations: [AIProviderConfiguration]) async throws {}
    func selectedConfigurationID() async -> UUID? { nil }
    func setSelectedConfigurationID(_ id: UUID?) async {}
}

private nonisolated struct PictureKeys: AISecretStoring {
    let ids: Set<UUID>
    func secret(for configurationID: UUID) async throws -> String? { nil }
    func setSecret(_ secret: String, for configurationID: UUID) async throws {}
    func removeSecret(for configurationID: UUID) async throws {}
    func hasSecret(for configurationID: UUID) async -> Bool { ids.contains(configurationID) }
}
