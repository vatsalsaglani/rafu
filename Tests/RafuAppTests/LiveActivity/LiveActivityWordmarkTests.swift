import Foundation
import RafuWidgetShared
import Testing

// The name beside the mascot in the island: the presets, the style ids, and
// the rule that cuts stored and sent text to at most two characters.

@Suite struct LiveActivityWordmarkTests {
    @Test func everyPresetIsAtMostTwoCharactersAndAlreadyClean() {
        for style in RafuActivityNameStyle.allCases {
            guard let text = style.presetText else {
                #expect(style == .off || style == .custom)
                continue
            }
            #expect(text.count <= RafuActivityWordmark.maxCharacters, "\(style) is \(text.count)")
            #expect(RafuActivityWordmark.sanitized(text) == text)
            #expect(RafuActivityWordmark.resolve(style: style, custom: "zz") == text)
        }
    }

    @Test func presetsHaveNoLatinName() {
        for style in RafuActivityNameStyle.allCases {
            let text = style.presetText ?? ""
            #expect(!text.unicodeScalars.contains { $0.isASCII }, "\(style)")
        }
    }

    @Test func titlesNameTheScriptAndTheText() {
        #expect(RafuActivityNameStyle.off.title == "Off")
        #expect(RafuActivityNameStyle.custom.title == "Custom")
        #expect(RafuActivityNameStyle.gujarati.title == "Gujarati (રફૂ)")
        #expect(RafuActivityNameStyle.korean.title == "Korean (라푸)")
        #expect(RafuActivityNameStyle.allCases.first == .off)
        #expect(RafuActivityNameStyle.allCases.last == .custom)
    }

    @Test func storedValueIsStableAndUnknownIsOff() {
        #expect(RafuActivityWordmark.styleKey == "liveActivity.name.style")
        #expect(RafuActivityWordmark.customKey == "liveActivity.name.custom")
        #expect(RafuActivityNameStyle(storedValue: nil) == .off)
        #expect(RafuActivityNameStyle(storedValue: "latin") == .off)
        #expect(RafuActivityNameStyle(storedValue: "gujarati") == .gujarati)
        #expect(RafuActivityNameStyle(storedValue: "custom") == .custom)
    }

    @Test func sanitizedCutsToTwoCharacters() {
        #expect(RafuActivityWordmark.sanitized("  abc") == "ab")
        #expect(RafuActivityWordmark.sanitized("a\nb") == "ab")
        #expect(RafuActivityWordmark.sanitized("a\tb") == "ab")
        #expect(RafuActivityWordmark.sanitized("Rf") == "Rf")
        #expect(RafuActivityWordmark.sanitized("a b") == "a")
        #expect(RafuActivityWordmark.sanitized("\u{202E}") == nil)
        #expect(RafuActivityWordmark.sanitized("\u{202E}ab") == "ab")
        #expect(RafuActivityWordmark.sanitized("") == nil)
        #expect(RafuActivityWordmark.sanitized("   ") == nil)
        #expect(RafuActivityWordmark.sanitized("🇮🇳🇯🇵🇰🇷") == "🇮🇳🇯🇵")
    }

    @Test func manyCombiningMarksStayWithinTheScalarLimit() throws {
        let heavy = "a" + String(repeating: "\u{0301}", count: 40) + "b"
        let result = try #require(RafuActivityWordmark.sanitized(heavy))
        #expect(result.unicodeScalars.count <= RafuActivityWordmark.maxScalars)
        #expect(result.count <= RafuActivityWordmark.maxCharacters)
    }

    @Test func resolveGivesNoNameForOffAndEmptyCustom() {
        #expect(RafuActivityWordmark.resolve(style: .off, custom: "ab") == nil)
        #expect(RafuActivityWordmark.resolve(style: .custom, custom: nil) == nil)
        #expect(RafuActivityWordmark.resolve(style: .custom, custom: "") == nil)
        #expect(RafuActivityWordmark.resolve(style: .custom, custom: "Rafu") == "Ra")
        #expect(RafuActivityWordmark.resolve(style: .custom, custom: "ラフ") == "ラフ")
    }
}
