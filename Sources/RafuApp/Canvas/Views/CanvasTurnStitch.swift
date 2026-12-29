import RafuCore
import SwiftUI

/// One thread stitch along the top border of a card when a long turn of its
/// agent ends (Fun mode). The clock only reads the changes of the card status:
/// no timer runs while the agent works, and nothing is drawn at rest.
nonisolated struct CanvasTurnClock: Equatable {
    /// A turn of this length or more is long. The prototype and the plan give
    /// no value.
    static let longTurnSeconds: TimeInterval = 60

    private(set) var start: Date?
    private var last: AgentCardStatus?

    /// The first status that a card shows. A turn that is under way started
    /// at `remembered`, when a card saw it before.
    mutating func seed(_ status: AgentCardStatus?, remembered: Date?, now: Date) {
        last = status
        start = Self.isInTurn(status) ? remembered ?? now : nil
    }

    /// `true` one time, when a turn that worked ends as done and was long.
    mutating func observe(_ status: AgentCardStatus?, now: Date) -> Bool {
        let previous = last
        last = status
        if Self.isInTurn(status) {
            if start == nil { start = now }
            return false
        }
        defer { start = nil }
        guard previous.map(Self.works) == true, status == .done || status == .doneUnread, let start
        else { return false }
        return now.timeIntervalSince(start) >= Self.longTurnSeconds
    }

    /// A question to the person does not end the turn. Work in the background
    /// does not either: the card is not done yet.
    static func isInTurn(_ status: AgentCardStatus?) -> Bool {
        switch status {
        case .working, .background, .needsYou: true
        default: false
        }
    }

    private static func works(_ status: AgentCardStatus) -> Bool {
        switch status {
        case .working, .background: true
        default: false
        }
    }
}

/// The turn starts that cards saw. A card that the board takes away (a pan, a
/// tab) and shows again keeps the start of its turn.
@MainActor
enum CanvasTurnMemory {
    static var starts: [CanvasCardID: Date] = [:]
}

extension EnvironmentValues {
    /// The card that is placed. Set by `CanvasCardPlacement`.
    @Entry var canvasStitchCard: CanvasCardID?
}

nonisolated enum CanvasStitchMotion {
    static let drawSeconds = 0.7
    static let holdSeconds = 1.2
    static let fadeSeconds = 0.4
}

extension View {
    /// `unit` is one screen point in the units of the card. `bow` is above 0
    /// for a bent card: the stitch then follows the curve of its top edge.
    func canvasTurnStitch(
        status: AgentCardStatus?, radius: CGFloat, unit: CGFloat, bow: CGFloat = 0
    ) -> some View {
        modifier(CanvasTurnStitch(status: status, radius: radius, unit: unit, bow: bow))
    }
}

private struct CanvasTurnStitch: ViewModifier {
    let status: AgentCardStatus?
    let radius: CGFloat
    let unit: CGFloat
    let bow: CGFloat

    @Environment(\.rafuFunMode) private var funMode
    @Environment(\.canvasStitchCard) private var card
    @State private var clock = CanvasTurnClock()
    @State private var turns = 0
    @State private var sewing: Int?

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if funMode, let turn = sewing {
                    FunThread(
                        draw: CanvasStitchMotion.drawSeconds, hold: CanvasStitchMotion.holdSeconds,
                        fade: CanvasStitchMotion.fadeSeconds,
                        ended: { if sewing == turn { sewing = nil } }
                    ) { progress in
                        CanvasStitchThread(
                            progress: progress, radius: radius, unit: unit, bow: bow)
                    }
                    .id(turn)
                }
            }
            .onAppear {
                clock.seed(
                    status, remembered: card.flatMap { CanvasTurnMemory.starts[$0] }, now: .now)
                remember()
            }
            .onChange(of: status) { _, status in
                if clock.observe(status, now: .now), funMode {
                    turns += 1
                    sewing = turns
                }
                remember()
            }
    }

    private func remember() {
        if let card { CanvasTurnMemory.starts[card] = clock.start }
    }
}

/// A running stitch from one corner of the top border to the other, up to
/// `progress`, with the needle at its end.
struct CanvasStitchThread: View {
    let progress: Double
    let radius: CGFloat
    var unit: CGFloat = 1
    var bow: CGFloat = 0

    @Environment(\.rafuTheme) private var theme

    /// The height of the drawing; the border is in its middle.
    nonisolated static let height: CGFloat = 20

    var body: some View {
        GeometryReader { box in
            let thread = Self.thread(
                width: box.size.width, middle: Self.height * unit / 2, radius: radius, bow: bow
            ).trimmedPath(from: 0, to: progress)
            let end = thread.currentPoint ?? CGPoint(x: radius, y: Self.height * unit / 2 + bow)
            ZStack(alignment: .topLeading) {
                thread.stroke(
                    theme.palette.accent,
                    style: StrokeStyle(
                        lineWidth: 2.4 * unit, lineCap: .round, dash: [8 * unit, 6 * unit]))
                needle
                    .offset(x: end.x, y: end.y)
            }
        }
        .frame(height: Self.height * unit)
        .offset(y: -Self.height * unit / 2)
    }

    nonisolated static func thread(width: CGFloat, middle: CGFloat, radius: CGFloat, bow: CGFloat)
        -> Path
    {
        var path = Path()
        if bow > 0 {
            path.move(to: CGPoint(x: 0, y: middle + bow))
            path.addBow(from: 0, to: width, y: middle + bow, height: -bow)
        } else {
            path.move(to: CGPoint(x: radius, y: middle))
            path.addLine(to: CGPoint(x: max(radius, width - radius), y: middle))
        }
        return path
    }

    /// The needle of the stitches effort control, pointing out of the card.
    private var needle: some View {
        ZStack(alignment: .topLeading) {
            Path {
                $0.move(to: CGPoint(x: -2 * unit, y: 0))
                $0.addLine(to: CGPoint(x: 9 * unit, y: -9 * unit))
            }
            .stroke(
                theme.palette.textPrimary,
                style: StrokeStyle(lineWidth: 1.7 * unit, lineCap: .round))
            Circle()
                .fill(theme.palette.cardBackground)
                .frame(width: 1.8 * unit, height: 1.8 * unit)
                .position(x: 0.2 * unit, y: -1.8 * unit)
        }
        .frame(width: 1, height: 1, alignment: .topLeading)
    }
}
