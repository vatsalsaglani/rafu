import AppKit
import Darwin
import SwiftUI
import Testing

@testable import RafuApp

/// The kernel sandbox as the detector: it kills this process at the first process
/// start, network use, file write, or read of a file in the user's folder. Only for
/// an exit test, which has a process of its own: nothing can remove the sandbox.
nonisolated enum PreviewSandbox {
    struct Failure: Error { let text: String }

    static let unavailable: Comment = "sandbox_init is not there, or this process is in a sandbox"

    /// False when macOS has no `sandbox_init`, or when a sandbox is around the
    /// tests already: a process can enter only one.
    static let isAvailable: Bool = {
        guard find("sandbox_init") != nil, let check = find("sandbox_check") else { return false }
        typealias Check = @convention(c) (pid_t, UnsafePointer<CChar>?, Int32) -> Int32
        return unsafeBitCast(check, to: Check.self)(getpid(), nil, 0) == 0
    }()

    private static func find(_ name: String) -> UnsafeMutableRawPointer? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name)
    }

    /// Open for reading: the test bundle, the app's own resources, and the folder
    /// lists that `getcwd` needs (the glyph loader asks for the current folder).
    /// Open for writing: the shader cache that Metal keeps for each process, and
    /// `Resources`, because the image loader asks for write access to the icons.
    static func enter() throws {
        let home = NSHomeDirectory()
        let cwd = FileManager.default.currentDirectoryPath
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        confstr(_CS_DARWIN_USER_CACHE_DIR, &buffer, buffer.count)
        var real = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard realpath(buffer, &real) != nil else { throw Failure(text: "no cache folder") }
        let cache = real.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        var parents = [URL(filePath: cwd)]
        while let last = parents.last, last.path != "/" {
            parents.append(last.deletingLastPathComponent())
        }
        let lists = parents.map { "(literal \"\($0.path)\")" }.joined(separator: " ")
        let kill = "(with send-signal SIGKILL)"
        let profile = """
            (version 1)
            (allow default)
            (deny process-fork \(kill))
            (deny process-exec* \(kill))
            (deny network* \(kill))
            (deny file-write* \(kill))
            (allow file-write* (subpath "/dev") (subpath "\(cache)/com.apple.metal"))
            (allow file-write* (literal "\(cache)/com.apple.IntlDataCache.le"))
            (allow file-write-data (subpath "\(cwd)/Resources"))
            (deny file-read-data \(kill) (subpath "\(home)"))
            (allow file-read-data (subpath "\(cwd)/.build") (subpath "\(cwd)/Resources"))
            (allow file-read-data (literal "\(home)/Library/Input Methods") \(lists))
            """
        typealias Initialize =
            @convention(c) (
                UnsafePointer<CChar>, UInt64, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
            ) -> Int32
        guard let symbol = find("sandbox_init") else {
            throw Failure(text: "no sandbox_init")
        }
        var message: UnsafeMutablePointer<CChar>?
        let status = unsafeBitCast(symbol, to: Initialize.self)(profile, 0, &message)
        guard status == 0 else {
            throw Failure(text: message.map { String(cString: $0) } ?? "status \(status)")
        }
    }
}

/// A page with a text field and the preview, in a window that never shows.
@MainActor
final class PreviewRig {
    let window: NSWindow
    let hosting: NSHostingView<Page>
    /// The pixels for each point. The budget test draws like a real screen.
    var pixels = 1

    struct Page: View {
        var input: PreviewInput?
        var other: AnyView?
        @State private var text = "Page field"

        var body: some View {
            VStack {
                Text("Appearance page")
                TextField("Name", text: $text)
                if let input { PreviewBox(input: input).frame(width: 470, height: 531) }
                if let other { other }
            }
            .frame(width: 780, height: 640)
        }
    }

    /// The real SwiftUI view, with the state that a test wants.
    private struct PreviewBox: View {
        let input: PreviewInput

        var body: some View {
            var state = CustomizePreviewState()
            let _ = {
                if let target = input.target { state.show(target) } else { state.pick(input.scene) }
                state.zoom = input.zoom
            }()
            CustomizeLivePreview(look: input.look, state: .constant(state))
                .rafuTheme(input.theme)
        }
    }

    init(_ input: PreviewInput? = nil, other: AnyView? = nil) {
        HostedMac.simulateIfAsked()
        hosting = NSHostingView(rootView: Page(input: input, other: other))
        hosting.frame = CGRect(x: 0, y: 0, width: 780, height: 640)
        window = NSWindow(
            contentRect: hosting.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.contentView = hosting
        draw()
    }

    var preview: PreviewHostView? { Self.find(hosting) }

    static func find(_ view: NSView) -> PreviewHostView? {
        if let view = view as? PreviewHostView { return view }
        return view.subviews.lazy.compactMap(find).first
    }

    func show(_ input: PreviewInput?) {
        autoreleasepool {
            hosting.rootView = Page(input: input)
            _ = draw()
        }
    }

    @discardableResult
    func draw(_ view: NSView? = nil) -> NSBitmapImageRep? {
        hosting.layoutSubtreeIfNeeded()
        return Self.draw(view ?? hosting, pixels: pixels)
    }

    static func draw(_ view: NSView, pixels: Int = 2) -> NSBitmapImageRep? {
        guard
            let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width) * pixels,
                pixelsHigh: Int(view.bounds.height) * pixels, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                bitsPerPixel: 32)
        else { return nil }
        bitmap.size = view.bounds.size
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return bitmap
    }

    /// Gives the tasks of the views time to run.
    func settle(_ turns: Int = 20) async {
        await Self.settle(hosting, turns)
        autoreleasepool { _ = draw() }
    }

    static func settle(_ view: NSView, _ turns: Int) async {
        for _ in 0..<turns {
            try? await Task.sleep(for: .milliseconds(20))
            autoreleasepool { view.layoutSubtreeIfNeeded() }
        }
    }

    /// Each scene in a dark and a light theme, and each row that has a part.
    static let inputs: [PreviewInput] =
        [RafuThemeCatalog.indigo, RafuThemeCatalog.khadi].flatMap { theme in
            CustomizePreviewScene.allCases.map { PreviewInput(theme: theme, scene: $0) }
        }
        + targets.map { row in
            var state = CustomizePreviewState()
            state.show(row)
            return PreviewInput(
                theme: RafuThemeCatalog.indigo, scene: state.scene, zoom: state.zoom, target: row)
        }

    /// One row for each part.
    static let targets: [CustomizeRow] = [
        .option(.density), .option(.sidebarStyle), .option(.sidebarMark),
        .option(.sidebarChatAgents), .option(.codeFontSize),
        .option(.readingTextSize), .option(.boardCards), .option(.boardUnfocusedTerminals),
        .option(.funMode), .option(.boardEmptyState), .option(.notesCovers),
    ]
}
