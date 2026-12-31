import AppKit
import RafuCore
import SwiftUI
import Testing
import Vision

@testable import RafuApp

// These tests read the drawn tab titles back with Vision text recognition.
// On the hosted `xcode-27` GitHub image (a macOS 27.0 virtual machine) every
// test failed with "Caught error: .nilError" from the recognition step, while
// they pass on a Mac and on the `macos-26` image (2026-12-16). The suite runs
// only when one small recognition works here, so a machine without text
// recognition skips it and every other machine still checks it.
@Suite(
    "Editor tab visibility presentation",
    .enabled(
        if: TextRecognitionProbe.works,
        "Vision text recognition does not work on this machine"))
@MainActor
struct EditorTabVisibilityPresentationTests {
    @Test("One file tab has a visible runtime title")
    func oneFileTabHasVisibleRuntimeTitle() async throws {
        let fixture = try EditorTabVisibilityFixture(fileNames: ["Package.swift"])
        defer { fixture.remove() }

        try await assertVisible(
            ["Package.swift"], in: fixture, width: 640, theme: RafuThemeCatalog.indigo)
    }

    @Test("Three file tabs keep visible runtime titles before overflow")
    func threeFileTabsKeepVisibleRuntimeTitles() async throws {
        let fileNames = ["Package.swift", "EditorCanvasView.swift", "README.md"]

        for theme in [RafuThemeCatalog.indigo, RafuThemeCatalog.khadi] {
            let fixture = try EditorTabVisibilityFixture(fileNames: fileNames)
            defer { fixture.remove() }

            try await assertVisible(fileNames, in: fixture, width: 960, theme: theme)
        }
    }

    @Test("Long titles stay bounded and keep neighboring tab titles visible")
    func longTitlesStayBounded() async throws {
        let fileNames = [
            "ThisIsAnExtremelyLongDocumentNameThatMustRemainBoundedInsideItsTab.swift",
            "Neighbor.swift",
            "Tail.swift",
        ]
        let fixture = try EditorTabVisibilityFixture(fileNames: fileNames)
        defer { fixture.remove() }

        try await assertVisible(
            ["Neighbor.swift", "Tail.swift"],
            in: fixture,
            width: 760,
            theme: RafuThemeCatalog.indigo)
    }

    @Test("Horizontal overflow keeps leading inactive tab titles visible")
    func overflowKeepsLeadingInactiveTitlesVisible() async throws {
        let fileNames = [
            "Alpha.swift", "Bravo.swift", "Charlie.swift", "Delta.swift", "Echo.swift",
            "Foxtrot.swift", "Golf.swift", "Hotel.swift",
        ]
        let fixture = try EditorTabVisibilityFixture(fileNames: fileNames)
        defer { fixture.remove() }

        let group = try fixture.focusedGroup()
        #expect(group.tabs.count == fileNames.count)
        #expect(CGFloat(group.tabs.count * 96) > 480)
        try await assertVisible(
            ["Alpha.swift", "Bravo.swift"],
            in: fixture,
            width: 480,
            theme: RafuThemeCatalog.indigo)
    }

    @Test("Mixed file and Terminal Group tabs keep both runtime titles visible")
    func mixedFileAndTerminalGroupTabsKeepVisibleRuntimeTitles() async throws {
        let fixture = try EditorTabVisibilityFixture(fileNames: ["Source.swift"])
        defer { fixture.remove() }
        fixture.session.openDocuments[0].isDirty = true
        let terminalTitle = fixture.addInactiveTerminal(exited: true)

        try await assertVisible(
            ["Source.swift", terminalTitle],
            in: fixture,
            width: 720,
            theme: RafuThemeCatalog.indigo)
    }

    private func assertVisible(
        _ expectedTitles: [String],
        in fixture: EditorTabVisibilityFixture,
        width: CGFloat,
        theme: RafuTheme
    ) async throws {
        let group = try fixture.focusedGroup()
        #expect(group.tabs.count == fixture.expectedTabCount)
        #expect(fixture.session.openDocuments.count == fixture.fileNames.count)
        #expect(
            group.tabs.compactMap { fixture.session.document(for: $0)?.displayName }
                == fixture.fileNames)

        let renderedText = try await fixture.renderedText(width: width, theme: theme)
        for title in expectedTitles {
            #expect(
                renderedText.contains(title),
                "Missing visible tab title \(title); rendered text was \(renderedText)")
        }
    }
}

@MainActor
private final class EditorTabVisibilityFixture {
    let directory: URL
    let fileNames: [String]
    let session = WorkspaceSession()
    private(set) var expectedTabCount: Int

    init(fileNames: [String]) throws {
        self.fileNames = fileNames
        expectedTabCount = fileNames.count
        directory = FileManager.default.temporaryDirectory.appending(
            path: "rafu-wp71-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)

        session.descriptor = WorkspaceDescriptor(
            displayName: "WP-71",
            location: .local(LocalWorkspaceReference(path: directory.path))
        )
        for fileName in fileNames {
            let url = directory.appending(path: fileName)
            try "let rafu = true\n".write(to: url, atomically: true, encoding: .utf8)
            session.open(
                WorkspaceFileNode(url: url, relativePath: fileName, isDirectory: false))
        }
    }

    func focusedGroup() throws -> EditorGroupState {
        try #require(session.editorLayout.group(id: session.editorLayout.focusedGroupID))
    }

    func addInactiveTerminal(exited: Bool = false) -> String {
        let controller = session.terminal.newSession(
            startingDirectory: directory.path,
            shell: TerminalShell(path: "/bin/zsh", name: "Console", isDefault: false))
        session.revealTerminalSession(controller.id)
        if exited {
            controller.processDidTerminate(exitCode: 7)
        }
        expectedTabCount += 1

        if let fileTab = session.editorLayout.group(id: session.editorLayout.focusedGroupID)?
            .tabs.first(where: {
                if case .file = $0.resource { return true }
                return false
            })
        {
            session.selectEditorTab(fileTab.id, in: session.editorLayout.focusedGroupID)
        }
        guard
            let (groupID, _) = session.terminal.terminalGroupAndPane(
                containing: controller.id),
            let terminalGroup = session.terminal.terminalGroup(groupID)
        else {
            return ""
        }
        return terminalGroup.name.rawValue
    }

    func renderedText(width: CGFloat, theme: RafuTheme) async throws -> String {
        _ = NSApplication.shared
        let content = EditorCanvasView(session: session, openFolder: {})
            .rafuTheme(theme)
            .frame(width: width, height: 420)
        let host = NSHostingView(rootView: content)
        host.frame = NSRect(x: 0, y: 0, width: width, height: 420)
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()

        let representation = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: representation)
        let cgImage = try #require(representation.cgImage)

        return try await Self.recognizedText(in: cgImage)
    }

    /// Not on the main thread: Vision waits for a thread of the cooperative pool,
    /// and with all tests at once each of those can wait for the main thread. The
    /// run then stood still for an hour (2026-12-31).
    private nonisolated static func recognizedText(in image: CGImage) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = false
                do {
                    try VNImageRequestHandler(cgImage: image).perform([request])
                    continuation.resume(
                        returning: (request.results ?? [])
                            .compactMap { $0.topCandidates(1).first?.string }
                            .joined(separator: "\n"))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func remove() {
        session.terminal.shutdownAll()
        try? FileManager.default.removeItem(at: directory)
    }
}

/// One text recognition of a small drawn word. `works` is `false` when
/// Vision throws or reads nothing, as on the hosted macOS 27 image.
enum TextRecognitionProbe {
    static let works: Bool = {
        let size = NSSize(width: 240, height: 80)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            ("Rafu" as NSString).draw(
                at: NSPoint(x: 20, y: 16),
                withAttributes: [
                    .font: NSFont.systemFont(ofSize: 40, weight: .bold),
                    .foregroundColor: NSColor.black,
                ])
            return true
        }
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        else { return false }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        do {
            try VNImageRequestHandler(cgImage: cgImage).perform([request])
        } catch {
            return false
        }
        return (request.results ?? []).contains {
            $0.topCandidates(1).first?.string.contains("Rafu") == true
        }
    }()
}
