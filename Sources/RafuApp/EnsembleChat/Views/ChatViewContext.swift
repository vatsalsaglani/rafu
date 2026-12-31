import RafuCore
import SwiftUI

/// What the answers of a choice can do now.
nonisolated enum ChatViewChoiceState: Equatable, Sendable {
    /// The question is open. `marked` is the id of the answer whose draft is in
    /// the message field now.
    case open(marked: String?)
    /// The user sent the answer with this id.
    case answered(String)
    /// A message came after the question.
    case earlier
}

/// What the components of a view read from the view around them. The spec gives
/// the words; this gives the colours, the size and the closures of the host.
struct ChatViewContext {
    var ink = ChatViewInk(
        .init(theme: RafuThemeCatalog.indigo, look: .tint, program: nil, isFlat: false))
    var agentName = ""
    var program: ConductorCLIID?
    /// 1 at the standard reading size.
    var scale: CGFloat = 1
    /// For a part of a text that needs its own font.
    var readingSize = AppearanceReadingTextSize.standard
    /// False only before the bars of a new view grow.
    var isGrown = true
    var choice = ChatViewChoiceState.earlier
    var openLink: ((URL) -> Void)?
    var openFile: ((String) -> Void)?
    var choose: ((String) -> Void)?
    /// The text of one row, for its quote icon. Nil: the kind has no rows to quote.
    var quoteRow: ((Int) -> String?)?
}

extension EnvironmentValues {
    /// Set by `ChatViewContainer` and `ChatViewBlockView`.
    @Entry var chatView = ChatViewContext()
}

nonisolated extension RafuFont {
    /// Text of a view in a reply. It follows the reading size, as the text of
    /// the reply does (13 points at Standard).
    static func chatView(
        _ size: CGFloat = 12.5, weight: Font.Weight? = nil, design: Font.Design? = nil
    ) -> RafuFont {
        .rafuReading(size, body: ChatViewMetrics.replyText, weight: weight, design: design)
    }
}

nonisolated enum ChatViewMetrics {
    static let replyText: CGFloat = 13

    static func scale(_ sizes: RafuTextSizes) -> CGFloat {
        sizes.reading.size(1, body: replyText)
    }

    /// The widest that a view of this kind gets.
    static func maxWidth(of kind: ChatViewKind) -> CGFloat {
        switch kind {
        case .facts, .steps: 460
        case .chart, .link: 440
        case .timeline, .choice, .view: 520
        case .tests, .compare: 620
        case .files, .show: 660
        }
    }
}

nonisolated enum ChatViewMotion {
    static let enter = Animation.easeOut(duration: 0.18)
    static let grow = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.34)
    static let pulse = Animation.easeOut(duration: 0.7)
    static let mark = Animation.easeOut(duration: 0.12)
}
