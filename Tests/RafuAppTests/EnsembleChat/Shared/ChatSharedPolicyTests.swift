import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("Ensemble Chat: folders that always show their pictures") @MainActor
struct ChatSharedPolicyTests {
    private let home = "/Users/ann"

    private func defaults() throws -> (UserDefaults, String) {
        let name = "rafu-shared-folders-\(UUID().uuidString)"
        return (try #require(UserDefaults(suiteName: name)), name)
    }

    @Test("A folder stays after a restart, and Settings removes it")
    func stored() throws {
        let (defaults, name) = try defaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let list = ChatSharedFolderList(defaults: defaults, home: home)
        #expect(list.allowByClick("/Users/ann/shots/") == nil)
        #expect(list.allowByClick("/Users/ann/shots") == nil)
        #expect(list.folders == ["/Users/ann/shots"])
        #expect(ChatSharedFolderList(defaults: defaults, home: home).folders == list.folders)
        list.remove("/Users/ann/shots")
        #expect(ChatSharedFolderList(defaults: defaults, home: home).folders.isEmpty)
    }

    @Test("A folder that nobody can allow never comes in, also not from the stored list")
    func refused() throws {
        let (defaults, name) = try defaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(
            ["/Users/ann", "/", "/Users/ann/.ssh", "/Users/ann/Library/x", "/Users/ann/ok"],
            forKey: ChatSharedFolderList.defaultsKey)
        let list = ChatSharedFolderList(defaults: defaults, home: home)
        #expect(list.folders == ["/Users/ann/ok"])
        #expect(list.allowByClick("/Users/ann") != nil)
        #expect(list.allowByClick("/Users/ann/Documents") != nil)
        for index in 0..<25 { list.allowByClick("/Users/ann/x/\(index)") }
        #expect(list.folders.count == ChatSharedFolders.limit)
        #expect(list.allowByClick("/Users/ann/y")?.contains("Settings") == true)
    }

    @Test("Show is for one file in one conversation")
    func grants() {
        let grants = ChatSharedGrants()
        grants.add("/a.png", in: "one")
        #expect(grants.contains("/a.png", in: "one"))
        #expect(!grants.contains("/a.png", in: "two") && !grants.contains("/b.png", in: "one"))
    }

    /// No tool, no agent and no voice call can allow a folder.
    @Test("Only the buttons of the chat add a folder")
    func onlyTheUser() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../../../Sources").standardizedFileURL
        let files = try #require(
            FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var callers: Set<String> = []
        var keys: Set<String> = []
        for case let file as URL in files where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            if text.contains("allowByClick(") { callers.insert(file.lastPathComponent) }
            if text.contains(ChatSharedFolderList.defaultsKey) {
                keys.insert(file.lastPathComponent)
            }
        }
        #expect(
            callers == [
                "ChatSharedGrants.swift", "ChatSharedFilesRow.swift", "ChatSharedViewer.swift",
            ])
        #expect(keys == ["ChatSharedGrants.swift"])
    }

    @Test("AVFoundation reads only through the one file that examines the place first")
    func mediaSource() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../../../Sources").standardizedFileURL
        let files = try #require(
            FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var urlAsset: Set<String> = []
        var player: Set<String> = []
        for case let file as URL in files where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            if text.contains("AVURLAsset(") { urlAsset.insert(file.lastPathComponent) }
            if text.contains("AVPlayer(") { player.insert(file.lastPathComponent) }
        }
        #expect(urlAsset == ["ChatMediaSource.swift"])
        #expect(player == ["ChatMediaPlayback.swift", "VideoPreviewView.swift"])
    }

    @Test("Settings shows the folders and can only remove them")
    func settings() {
        let info = SettingsRowID.sharedPictureFolders.info
        #expect(info.page == .ensemble && info.section == "Pictures in Chat")
        let text = info.details ?? ""
        #expect(text.contains("an agent cannot add one") && text.contains("20 folders"))
        #expect(EnsembleSettingsPresentation.sharedPictureFolders(isEmpty: true).contains("None"))
        #expect(!EnsembleSettingsPresentation.sharedPictureFolders(isEmpty: false).isEmpty)
    }
}
