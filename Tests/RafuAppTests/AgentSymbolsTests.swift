import AppKit
import Testing

@testable import RafuApp

/// A missing SF Symbol fails silently: SwiftUI draws nothing and leaves an
/// empty well. `terminal.badge` shipped that way in four places, so every
/// shared agent glyph must resolve on the running system.
@Suite("Agent symbols")
@MainActor
struct AgentSymbolsTests {
    @Test("The agent-terminal glyph is Rafu's own mark, bundled and drawn as a template")
    func agentTerminalGlyphLoads() throws {
        #expect(AgentSymbols.agentTerminal == .agent)
        guard case .custom(let name) = AgentSymbols.agentTerminal else {
            Issue.record("The agent-terminal glyph must be a custom Rafu mark")
            return
        }
        let image = try #require(
            RafuGlyphAssets.image(named: name, side: RafuGlyphAssets.menuSide))
        #expect(image.isTemplate)
        #expect(image.size == NSSize(width: 16, height: 16))
    }

    @Test("Every agent CLI menu fallback symbol is a real SF Symbol")
    func menuFallbackSymbolsResolve() {
        for cli in ConductorCLIID.allCases {
            #expect(
                NSImage(systemSymbolName: cli.menuFallbackSymbolName, accessibilityDescription: nil)
                    != nil)
        }
    }
}

@Suite("Rafu glyphs")
@MainActor
struct RafuGlyphTests {
    @Test("Every custom glyph resolves to a bundled SVG with a non-zero size")
    func everyCustomGlyphResolves() throws {
        #expect(RafuGlyph.allCustom.count == 2)
        for glyph in RafuGlyph.allCustom {
            guard case .custom(let name) = glyph else {
                Issue.record("allCustom lists a system glyph: \(glyph)")
                continue
            }
            let source = try #require(RafuGlyphAssets.source(named: name), "missing \(name).svg")
            #expect(source.size.width > 0 && source.size.height > 0)
        }
    }

    @Test("A menu image has an explicit size and is a template, so NSMenu draws it at 16 pt")
    func menuImagesHaveExplicitSize() throws {
        for glyph in RafuGlyph.allCustom {
            guard case .custom(let name) = glyph else { continue }
            let image = try #require(
                RafuGlyphAssets.image(named: name, side: RafuGlyphAssets.menuSide))
            #expect(image.isTemplate)
            #expect(image.size == NSSize(width: 16, height: 16))
            // It must actually draw ink: a 1 x 1 pt SVG in a menu draws nothing.
            let bitmap = try #require(
                image.cgImage(forProposedRect: nil, context: nil, hints: nil))
            #expect(Self.inkPixelCount(bitmap) > 0)
            // The same name and size is built once.
            #expect(RafuGlyphAssets.image(named: name, side: RafuGlyphAssets.menuSide) === image)
        }
    }

    @Test("The fallback symbol for a custom glyph is a real SF Symbol")
    func fallbackSymbolResolves() {
        for glyph in RafuGlyph.allCustom {
            #expect(
                NSImage(systemSymbolName: glyph.fallbackSymbolName, accessibilityDescription: nil)
                    != nil)
        }
        #expect(
            NSImage(
                systemSymbolName: RafuGlyphImage.placeholderSymbol, accessibilityDescription: nil)
                != nil)
    }

    @Test("A string literal is an SF Symbol name")
    func stringLiteralIsSystem() {
        let glyph: RafuGlyph = "terminal"
        #expect(glyph == .system("terminal"))
        #expect(glyph.fallbackSymbolName == "terminal")
    }

    @Test("The Ensemble and agent marks replace the old SF Symbols")
    func marksReplaceOldSymbols() {
        #expect(CanvasBoardState.ensembleSymbol == .ensemble)
        #expect(WorkspaceNavigatorMode.ensemble.glyph == .ensemble)
        #expect(SettingsPane.ensemble.systemImage == .ensemble)
        #expect(MemoryComposition.symbol(for: .agentTerminal) == .agent)
        #expect(SettingsPane.providers.systemImage == "key")
    }

    private static func inkPixelCount(_ image: CGImage) -> Int {
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard
                let context = CGContext(
                    data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return 0 }
        return stride(from: 3, to: pixels.count, by: 4).filter { pixels[$0] > 0 }.count
    }
}
