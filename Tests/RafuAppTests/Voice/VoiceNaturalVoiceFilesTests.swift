import CryptoKit
import Foundation
import RafuCore
import Testing

@testable import RafuApp

/// The files of the natural voice, with small invented files and a transport
/// that never uses the network.
@Suite("Settings: the files of the natural voice")
@MainActor
struct VoiceNaturalVoiceFilesTests {
    private nonisolated static let data: [(path: String, data: Data)] = [
        ("tts.json", Data("{}".utf8)),
        ("Vocoder.mlmodelc/weight.bin", Data(repeating: 7, count: 4_000)),
    ]

    @MainActor private final class Rig {
        let root = FileManager.default.temporaryDirectory.appending(
            path: "rafu-natural-voice-\(UUID().uuidString)", directoryHint: .isDirectory)
        let suite = TestDefaultsSuite.name("dev.rafu.natural-voice")
        let transport: FakeModelTransport
        var loads = true
        private(set) var warmUps: [URL] = []
        private(set) var files: VoiceNaturalVoiceFiles!

        init(_ change: [String: FakeModelTransport.Behaviour] = [:]) {
            var behaviours = Dictionary(
                uniqueKeysWithValues: VoiceNaturalVoiceFilesTests.data.map {
                    ($0.path, FakeModelTransport.Behaviour.bytes($0.data))
                })
            behaviours.merge(change) { $1 }
            transport = FakeModelTransport(behaviours: behaviours)
            files = make()
        }

        deinit {
            try? FileManager.default.removeItem(at: root)
            TestDefaultsSuite.remove(suite)
        }

        var install: VoiceNaturalVoiceInstall {
            VoiceNaturalVoiceInstall(
                modelsRoot: root, revision: "r1",
                files: VoiceNaturalVoiceFilesTests.data.map { path, data in
                    MeetingModelFile(
                        repository: "example/fake", revision: "r1", remotePath: path,
                        localPath: "supertonic-3/\(path)", bytes: Int64(data.count),
                        sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }
                            .joined())
                })
        }

        func make() -> VoiceNaturalVoiceFiles {
            VoiceNaturalVoiceFiles(install: install, transport: transport, suiteName: suite) {
                [unowned self] folder in
                #expect(files.state == .preparing)
                warmUps.append(folder)
                return loads
            }
        }

        var saved: String? {
            get { VoicePreferences(suiteName: suite).localVoiceID }
            set {
                UserDefaults(suiteName: suite)?.set(
                    newValue, forKey: VoicePreferences.localVoiceIDKey)
            }
        }

        var isEmpty: Bool {
            let path = root.appending(path: "supertonic-3").path
            let staging = root.appending(path: MeetingModelInstallFiles.stagingFolderName).path
            return !FileManager.default.fileExists(atPath: path)
                && !FileManager.default.fileExists(atPath: staging)
        }
    }

    @Test("Only the click downloads; then the files are checked, loaded once, and Mira speaks")
    func install() async throws {
        let rig = Rig()
        #expect(rig.files.state == .looking)
        await rig.files.refresh()
        #expect(rig.files.state == .notInstalled && rig.transport.callCount == 0)
        #expect(rig.install.folder == nil && rig.saved == nil)

        let task = rig.files.startDownload()
        rig.files.startDownload()
        #expect(rig.files.state == .downloading(0))
        await task.value
        #expect(rig.files.state == .installed && rig.transport.callCount == 2)
        #expect(rig.saved == "supertonic3:F1" && rig.files.health == nil)
        let folder = try #require(rig.install.folder)
        #expect(rig.warmUps == [folder])
        // The layout that the helper needs, and the whole licence beside it.
        #expect(
            FileManager.default.fileExists(
                atPath: folder.appending(path: "supertonic-3/tts.json").path))
        let licence = try String(contentsOf: folder.appending(path: "LICENSE.txt"), encoding: .utf8)
        #expect(licence.contains("BigScience Open RAIL-M") && licence.contains("Attachment A"))

        // The next start of Rafu finds them, with no download.
        let next = rig.make()
        await next.refresh()
        #expect(next.state == .installed && rig.transport.callCount == 2)
    }

    @Test("A voice that the user selected before stays, and a load that fails says so")
    func keepsSelection() async {
        let rig = Rig()
        rig.saved = "com.apple.voice.premium.en-US.Ava"
        rig.loads = false
        await rig.files.startDownload().value
        #expect(rig.files.state == .installed && rig.files.health == .stopped)
        #expect(rig.saved == "com.apple.voice.premium.en-US.Ava")
        await rig.files.remove()
        #expect(rig.saved == "com.apple.voice.premium.en-US.Ava")
    }

    @Test("Remove deletes the files, and a natural voice becomes the standard voice")
    func remove() async {
        let rig = Rig()
        await rig.files.startDownload().value
        rig.saved = "supertonic3:M5"
        await rig.files.remove()
        #expect(rig.files.state == .notInstalled && rig.isEmpty)
        #expect(rig.saved == nil && rig.install.folder == nil)
        #expect(rig.transport.callCount == 2)
    }

    @Test("A cancel leaves nothing, and a second click starts again")
    func cancel() async throws {
        let rig = Rig(["Vocoder.mlmodelc/weight.bin": .hang])
        let task = rig.files.startDownload()
        for await path in rig.transport.started where path.hasSuffix("weight.bin") { break }
        // The page can look at any time.
        await rig.files.refresh()
        guard case .downloading = rig.files.state else {
            Issue.record("\(rig.files.state)")
            return
        }
        rig.files.cancelDownload()
        await task.value
        #expect(rig.files.state == .notInstalled && rig.isEmpty)
        #expect(rig.saved == nil && rig.warmUps.isEmpty)
        let again = rig.files.startDownload()
        #expect(rig.files.state == .downloading(0))
        rig.files.cancelDownload()
        await again.value
    }

    @Test("A wrong file is removed, a lost connection says so, and neither changes the voice")
    func fails() async {
        var bad = Self.data[1].data
        bad[9] ^= 0xFF
        for (behaviour, failure) in [
            (FakeModelTransport.Behaviour.bytes(bad), MeetingModelInstallFailure.checksumMismatch),
            (.fail(.transferFailed), .downloadFailed),
        ] {
            let rig = Rig(["Vocoder.mlmodelc/weight.bin": behaviour])
            await rig.files.startDownload().value
            #expect(rig.files.state == .failed(failure) && rig.isEmpty)
            // The reason stays when the page looks again.
            await rig.files.refresh()
            #expect(rig.files.state == .failed(failure) && rig.saved == nil)
        }
    }

    // MARK: Words and the menu

    @Test("The licence that the app shows is the text of the pinned files")
    func licence() async throws {
        let text = await VoiceNaturalVoiceLicence.text()
        let hash = SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        let file = try #require(
            VoiceNaturalVoiceCatalog.files.first { $0.remotePath == "LICENSE" })
        #expect(hash == file.sha256)
        #expect(VoiceSettingsPresentation.naturalVoiceRules.count == 9)
        #expect(VoiceSettingsPresentation.naturalVoiceDownload.contains("172 MB"))
    }

    @Test("The menu has the ten names only with the files, and a lost voice is the standard one")
    func menu() {
        func choice(_ saved: String, _ hasNatural: Bool?) -> VoiceMacVoiceChoice {
            VoiceMacVoiceChoice(
                all: [VoiceMacVoice(id: "ava", name: "Ava", language: "en-US")],
                standardName: "Samantha", saved: saved, hasNatural: hasNatural)
        }
        let mira = choice("supertonic3:F1", true)
        #expect(mira.natural.count == 10 && mira.isNatural && mira.selection == "supertonic3:F1")
        #expect(mira.natural.first?.title == "Mira · Calm, slightly low")
        #expect(mira.natural.last?.title == "Kabir · Warm, soft-spoken")
        #expect(mira.items.map(\.raw) == ["", "ava"])
        #expect(choice("ava", true).selection == "ava" && !choice("ava", true).isNatural)
        #expect(choice("supertonic3:F1", false).selection == "")
        #expect(choice("supertonic3:F1", false).natural.isEmpty)
        #expect(choice("supertonic3:F9", true).selection == "")
        // Not known yet: it does not say "standard".
        #expect(choice("supertonic3:F1", nil).selection == "supertonic3:F1")
    }

    @Test("A sample speaks through a helper that ends, also when it is stopped in the load")
    func sample() async throws {
        func speaker(_ launcher: FakeWorkerLauncher) -> VoiceNaturalSpeaker {
            VoiceNaturalSpeaker(
                modelFolder: "/tmp/voice-model", voiceID: "F1",
                helperURL: URL(filePath: "/tmp/fake-helper"), launcher: launcher, environment: [:])
        }
        let launcher = FakeWorkerLauncher()
        let task = Task { await VoiceMacSampleSound.speech(speaker(launcher)) }
        await launcher.waitForLaunches(1)
        let helper = await launcher.connection(0)
        await helper.waitForRequest()
        helper.emitRaw(
            try VoiceWorkerFrameReader.encode(
                .ready(part: .voice, loadMilliseconds: 1, warmUpMilliseconds: 1)))
        try await until("the sentence") { helper.writes.count == 2 }
        helper.emitRaw(
            try VoiceWorkerFrameReader.encode(.sound(id: 1, samples: Data(count: 17_640))))
        helper.emitRaw(try VoiceWorkerFrameReader.encode(.pieceEnd(id: 1, result: .made)))
        #expect(await task.value.count > 4_000)
        #expect(helper.isInputClosed)

        let stopped = FakeWorkerLauncher()
        let second = Task { await VoiceMacSampleSound.speech(speaker(stopped)) }
        await stopped.waitForLaunches(1)
        let slow = await stopped.connection(0)
        await slow.waitForRequest()
        second.cancel()
        #expect(await second.value.isEmpty)
        #expect(slow.isInputClosed)
        // No helper in this app: no sound, and the button goes back.
        #expect(
            await VoiceMacSampleSound.speech(
                VoiceNaturalSpeaker(modelFolder: "/tmp", voiceID: "F1", helperURL: nil)
            ).isEmpty)
    }

    @Test("No file of the app links the speech library, and the helper downloads nothing")
    func source() throws {
        let root = URL(filePath: FileManager.default.currentDirectoryPath)
        let voice = root.appending(path: "Sources/RafuApp/Voice")
        for name in try FileManager.default.contentsOfDirectory(atPath: voice.path)
        where name.hasSuffix(".swift") {
            let source = try String(contentsOf: voice.appending(path: name), encoding: .utf8)
            #expect(!source.contains("import FluidAudio"), "\(name)")
        }
        let helper = try String(
            contentsOf: root.appending(path: "Sources/RafuMeetingsWorker/VoiceJob.swift"),
            encoding: .utf8)
        for word in ["downloadAndCreate", "downloadVoiceStyle", "loadVoiceStyle", "URLSession"] {
            #expect(!helper.contains(word), "\(word)")
        }
    }
}
