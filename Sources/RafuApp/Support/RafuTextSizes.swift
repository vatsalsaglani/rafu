import SwiftUI

/// The sizes of the text that the user reads and writes: code, terminals, chat
/// and notes. The interface text size does not change them.
///
/// Each window root sets them (`rafuTypeScope()`). `rafuTheme(_:)` puts the
/// code and terminal sizes in the theme, thus a reader of the theme needs no
/// other code. Chat and notes read them with `.font(.rafuReading(14))`.
nonisolated struct RafuTextSizes: Equatable, Sendable {
    /// `nil`: the size of the theme.
    var code: CGFloat?
    /// `nil`: the same size as code.
    var terminal: CGFloat?
    var reading = AppearanceReadingTextSize.standard
}

nonisolated extension RafuTextSizes {
    init(_ values: AppearanceValues) {
        self.init(
            code: values.codeFontSize.map { CGFloat($0) },
            terminal: values.terminalFontSize.map { CGFloat($0) }, reading: values.readingTextSize)
    }
}

nonisolated extension AppearanceReadingTextSize {
    /// The size of a text that is `base` today, beside body text of `body`.
    /// Standard changes nothing. At the other sizes all body text has the
    /// points of the option, and a heading keeps its proportion.
    func size(_ base: CGFloat, body: CGFloat = 14) -> CGFloat {
        self == .standard ? base : base * points / body
    }
}

extension EnvironmentValues {
    @Entry var rafuTextSizes = RafuTextSizes()
}
