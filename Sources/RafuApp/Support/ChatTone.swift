import AppKit
import SwiftUI

/// An opaque sRGB colour with the arithmetic of the contrast rules.
nonisolated struct ChatTone: Hashable, Sendable {
    var red: Double
    var green: Double
    var blue: Double

    init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// The alpha of an eight-digit value is not used.
    init(hex: String) {
        let color = NSColor(rafuHex: hex)
        self.init(red: color.redComponent, green: color.greenComponent, blue: color.blueComponent)
    }

    var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }

    /// This colour with `part` (0 to 1) of `other` in it.
    func mixed(with other: ChatTone, _ part: Double) -> ChatTone {
        ChatTone(
            red: red + (other.red - red) * part, green: green + (other.green - green) * part,
            blue: blue + (other.blue - blue) * part)
    }

    /// The WCAG contrast, from 1 to 21.
    func contrast(with other: ChatTone) -> Double {
        let (a, b) = (luminance, other.luminance)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// The minimum contrast of a mark (WCAG 1.4.11).
    static let markContrast = 3.0

    /// This colour, mixed with `text` in small steps until it is readable.
    func readable(on background: ChatTone, text: ChatTone, minimum: Double = markContrast)
        -> ChatTone
    {
        for step in 0..<50 {
            let mixed = mixed(with: text, Double(step) / 50)
            if mixed.contrast(with: background) >= minimum { return mixed }
        }
        return text
    }

    private var luminance: Double {
        func linear(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }
}

/// The part of a tint in a fill, shared by the chat, the web cards and the
/// popups.
nonisolated enum ChatFill {
    static let mark = 0.14
    static let bubble = 0.10
    static let card = 0.08
    static let wash = 0.06
}
