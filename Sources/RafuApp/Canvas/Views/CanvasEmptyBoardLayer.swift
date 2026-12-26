import AppKit
import SwiftUI

/// What an empty Ensemble shows: its plain places for cards, or a drawing.
/// The live preview uses it too.
struct CanvasEmptyBoard<Plain: View>: View {
    @Environment(\.canvasCardAppearance) private var appearance
    let board: CanvasBoardState
    let session: WorkspaceSession
    let interaction: CanvasInteractionState
    @ViewBuilder let plain: Plain

    var body: some View {
        switch appearance.emptyState {
        case .plain:
            plain
        case .pocket, .thread:
            CanvasEmptyBoardLayer(
                drawing: appearance.emptyState, showsField: appearance.showsMessageField,
                board: board, session: session, interaction: interaction,
                field: CanvasMessageFieldStates.shared.state(for: board))
        }
    }
}

/// An empty Ensemble with a drawing: the pocket with its papers, or one line
/// of thread. Below it are the first moves. It is on the screen and not on the
/// board, so a zoom does not change it.
struct CanvasEmptyBoardLayer: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuMotionLevel) private var motionLevel
    let drawing: AppearanceBoardEmptyState
    let showsField: Bool
    let board: CanvasBoardState
    let session: WorkspaceSession
    let interaction: CanvasInteractionState
    let field: CanvasMessageFieldState
    /// 0 to 1, one time.
    @State private var drawn = 0.0
    @State private var rise = [0.0, 0.0, 0.0]
    @RafuScaled(CanvasMessageField.reserve) private var fieldReserve

    var body: some View {
        VStack(spacing: 8) {
            // It gives way on a low board.
            art.aspectRatio(240 / 180, contentMode: .fit)
                .frame(minHeight: 40, idealHeight: 172, maxHeight: 172)
            Text("This Ensemble is empty")
                .font(.rafu(15, weight: .semibold))
                .foregroundStyle(theme.palette.textPrimary)
                .padding(.top, 4)
            Text(text)
                .font(.rafu(12))
                .foregroundStyle(theme.palette.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .rafuFrame(maxWidth: 300)
            HStack(spacing: 8) {
                tile("Terminal", "terminal", key: "T") {
                    CanvasAddKind.terminal.perform(on: board, session: session)
                }
                tile("Agent", "sparkle") { $0.map(addAgent) }
                tile("Note", "note.text", key: "N") {
                    CanvasAddKind.note.perform(on: board, session: session)
                }
                tile("More card types (or double-click the board)", "plus") { $0.map(openAdd) }
            }
            .padding(.top, 10)
        }
        .previewPart(.emptyBoard)
        .padding(.bottom, showsField ? fieldReserve + 8 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Empty Ensemble")
        .onAppear(perform: draw)
    }

    private var text: String {
        showsField
            ? "Add a terminal or a note, drop a file here, or send the first message to a new agent."
            : "Add a terminal, an agent or a note, or drop a file here."
    }

    @ViewBuilder private var art: some View {
        if drawing == .thread {
            CanvasThreadArt(theme: theme, drawn: drawn)
        } else {
            CanvasPocketArt(theme: theme, papers: .board, rise: rise)
        }
    }

    /// One time, when the empty board shows. Calm and Off show the end.
    private func draw() {
        guard motionLevel == .full, drawn == 0 else {
            drawn = 1
            rise = [1, 1, 1]
            return
        }
        withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.9).delay(0.1)) { drawn = 1 }
        for index in rise.indices {
            withAnimation(
                .timingCurve(0.2, 0.8, 0.2, 1, duration: 0.5).delay(0.06 * Double(index))
            ) { rise[index] = 1 }
        }
    }

    private func tile(
        _ name: String, _ symbol: String, key: String? = nil, action: @escaping () -> Void
    ) -> some View {
        CanvasEmptyBoardTile(name: name, symbol: symbol, key: key) { _ in action() }
    }

    private func tile(
        _ name: String, _ symbol: String, action: @escaping (CGPoint?) -> Void?
    ) -> some View {
        CanvasEmptyBoardTile(name: name, symbol: symbol, key: nil) { _ = action($0) }
    }

    /// With the message field, a new agent starts with a message. Else the Add
    /// list has the agents.
    private func addAgent(_ point: CGPoint) {
        if showsField { field.requestKeys() } else { openAdd(point) }
    }

    private func openAdd(_ point: CGPoint) {
        interaction.addPopoverBoardPoint = nil
        interaction.addPopoverAnchor = point
    }
}

private struct CanvasEmptyBoardTile: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    let name: String
    let symbol: String
    let key: String?
    /// The middle of the top edge of the tile, on the board.
    let action: (CGPoint?) -> Void
    @State private var isHovered = false
    @FocusState private var hasKeys: Bool
    @State private var frame: CGRect?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        Button {
            action(frame.map { CGPoint(x: $0.midX, y: $0.midY) })
        } label: {
            Image(systemName: symbol)
                .font(.rafu(16))
                .foregroundStyle(
                    isHovered ? theme.palette.textPrimary : theme.palette.textSecondary
                )
                .frame(width: 44, height: 44)
                .background(shape.fill(theme.palette.elevatedBackground))
                .overlay(
                    shape.strokeBorder(
                        hasKeys
                            ? theme.palette.focusRing
                            : isHovered || contrast == .increased
                                ? theme.palette.borderStrong : theme.palette.borderSubtle,
                        lineWidth: hasKeys ? 2 : 1)
                )
                .overlay(alignment: .bottomTrailing) {
                    if let key {
                        Text(key).font(.rafu(8.5, weight: .semibold))
                            .foregroundStyle(theme.palette.textMuted)
                            .padding(.trailing, 4).padding(.bottom, 2)
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .focused($hasKeys)
        .onHover { isHovered = $0 }
        .onGeometryChange(for: CGRect.self) {
            $0.frame(in: .named(CanvasConnectionCoordinateSpace.board))
        } action: {
            frame = $0
        }
        .help(key.map { "\(name) (\($0))" } ?? name)
        .accessibilityLabel(name)
        .accessibilityHint(key.map { "Shortcut \($0)" } ?? "")
    }
}

/// One line of thread that makes a card with a prompt in it, and its needle.
struct CanvasThreadArt: View, Animatable {
    let theme: RafuTheme
    var drawn: Double

    nonisolated var animatableData: Double {
        get { drawn }
        set { drawn = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / 240, size.height / 180)
            context.scaleBy(x: scale, y: scale)
            let ink = theme.palette.textSecondary
            let line = StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
            context.stroke(
                Self.thread.trimmedPath(from: 0, to: drawn), with: .color(theme.palette.accent),
                style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
            var needle = Path()
            needle.move(to: CGPoint(x: 150, y: 160))
            needle.addLine(to: CGPoint(x: 230, y: 146))
            context.stroke(needle, with: .color(ink), style: line)
            var eye = context
            eye.translateBy(x: 162, y: 157.9)
            eye.rotate(by: .degrees(-10))
            let hole = Path(ellipseIn: CGRect(x: -4.2, y: -1.5, width: 8.4, height: 3))
            eye.fill(hole, with: .color(theme.palette.editorBackground))
            eye.stroke(hole, with: .color(ink))
            var prompt = Path()
            prompt.addLines([
                CGPoint(x: 98, y: 70), CGPoint(x: 114, y: 83), CGPoint(x: 98, y: 96),
            ])
            prompt.move(to: CGPoint(x: 122, y: 98))
            prompt.addLine(to: CGPoint(x: 146, y: 98))
            context.stroke(prompt, with: .color(ink), style: line)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private static let thread: Path = {
        var path = Path()
        func point(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
        path.move(to: point(6, 150))
        path.addCurve(to: point(40, 118), control1: point(28, 150), control2: point(40, 138))
        path.addLine(to: point(40, 56))
        path.addQuadCurve(to: point(58, 38), control: point(40, 38))
        path.addLine(to: point(182, 38))
        path.addQuadCurve(to: point(200, 56), control: point(200, 38))
        path.addLine(to: point(200, 112))
        path.addQuadCurve(to: point(182, 130), control: point(200, 130))
        path.addLine(to: point(74, 130))
        path.addQuadCurve(to: point(56, 146), control: point(56, 130))
        path.addQuadCurve(to: point(74, 160), control: point(56, 160))
        path.addLine(to: point(150, 160))
        return path
    }()
}
