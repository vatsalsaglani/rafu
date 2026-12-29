import RafuCore
import SwiftUI

/// One choice of the agent list.
nonisolated enum CanvasMessageFieldChoice: Hashable, Sendable {
    case agent(CanvasCardID)
    case new(ConductorCLIID)

    /// The choices in the order of the arrow keys. A program that cannot start
    /// is not one.
    static func all(agents: [CanvasCardID], programs: [ConductorCLIID])
        -> [CanvasMessageFieldChoice]
    {
        agents.map(Self.agent) + programs.map(Self.new)
    }

    enum Move { case up, down, left, right }

    /// Up and down go through the agents, and the new agents are one line below
    /// them. Left and right move in that line.
    static func moved(
        _ move: Move, from current: CanvasMessageFieldChoice?, in all: [CanvasMessageFieldChoice]
    ) -> CanvasMessageFieldChoice? {
        guard let current, let index = all.firstIndex(of: current) else { return all.first }
        let firstNew = all.firstIndex { if case .new = $0 { true } else { false } } ?? all.count
        let isNew = index >= firstNew
        switch move {
        case .up: return isNew ? all[max(firstNew - 1, 0)] : all[max(index - 1, 0)]
        case .down: return isNew ? current : all[min(index + 1, all.count - 1)]
        case .left: return isNew ? all[max(index - 1, firstNew)] : current
        case .right: return isNew ? all[min(index + 1, all.count - 1)] : current
        }
    }
}

/// The list above the field: the agents of this Ensemble, and the programs
/// that can start as a new one.
struct CanvasMessageFieldMenu: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuMotionLevel) private var motionLevel
    let agents: [ChatAgentEntry]
    let chosen: CanvasCardID?
    let isFromKeys: Bool
    /// False in the live preview.
    let readsPrograms: Bool
    let choose: (CanvasCardID) -> Void
    let chooseNew: (ConductorCLIID) -> Void
    let close: () -> Void
    /// Another part of the window took the keyboard, for example by a click.
    let lostKeys: () -> Void
    @State private var marked: CanvasMessageFieldChoice?
    @State private var isOpen = false
    @FocusState private var hasKeys: Bool

    static let width: CGFloat = 292
    @RafuScaled(28) private var rowHeight

    var body: some View {
        let programs =
            readsPrograms
            ? ChatStartProgram.live()
            : ChatStartProgram.offered.map { ChatStartProgram(cli: $0, entries: [], state: .ready) }
        let choices = CanvasMessageFieldChoice.all(
            agents: agents.map(\.id), programs: programs.filter(\.isReady).map(\.cli))
        let numbers = ChatAgentText.programNumbers(agents)
        VStack(alignment: .leading, spacing: 0) {
            if !agents.isEmpty {
                title("On this Ensemble")
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(agents) { agent in row(agent, number: numbers[agent.id]) }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: CGFloat(min(agents.count, 8)) * rowHeight)
            }
            title("New agent")
            HStack(spacing: 4) {
                ForEach(programs) { program in newButton(program) }
            }
            .padding(EdgeInsets(top: 2, leading: 5, bottom: 4, trailing: 5))
        }
        .padding(5)
        .rafuFrame(width: Self.width, alignment: .leading)
        .background(shape.fill(theme.palette.elevatedBackground))
        .overlay(shape.strokeBorder(theme.palette.borderSubtle).allowsHitTesting(false))
        .shadow(color: .black.opacity(theme.isDark ? 0.5 : 0.2), radius: 15, y: 10)
        .scaleEffect(isOpen ? 1 : 0.96, anchor: UnitPoint(x: 0.07, y: 1))
        .focusable()
        .focusEffectDisabled()
        .focused($hasKeys)
        .onKeyPress(phases: [.down, .repeat]) { press($0, in: choices) }
        .onAppear {
            marked = chosen.flatMap { id in choices.first { $0 == .agent(id) } } ?? choices.first
            hasKeys = true
            withAnimation(
                motionLevel == .full && !isFromKeys
                    ? .timingCurve(0.2, 0.8, 0.2, 1, duration: 0.16) : nil
            ) { isOpen = true }
        }
        .onChange(of: hasKeys) { _, hasKeys in if !hasKeys { lostKeys() } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Agents")
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 10, style: .continuous) }

    private func title(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.rafu(10, weight: .semibold))
            .kerning(0.5)
            .foregroundStyle(theme.palette.textMuted)
            .padding(EdgeInsets(top: 5, leading: 7, bottom: 3, trailing: 7))
            .accessibilityLabel(text)
            .accessibilityAddTraits(.isHeader)
    }

    private func row(_ agent: ChatAgentEntry, number: Int?) -> some View {
        let palette = CanvasCardPalette.of(theme)
        let choice = CanvasMessageFieldChoice.agent(agent.id)
        return Button {
            choose(agent.id)
        } label: {
            HStack(spacing: 7) {
                AgentIconView(cli: agent.cli, size: 14, tint: palette.agent(agent.cli))
                Text(ChatAgentText.shortName(agent))
                    .font(.rafu(12, weight: .semibold))
                    .foregroundStyle(theme.palette.textPrimary)
                if let number {
                    Text(verbatim: "\(number)").font(.rafu(11))
                        .foregroundStyle(theme.palette.textMuted)
                }
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    if let status = agent.status {
                        AgentActivityGlyph(status: status, size: 10, tint: palette.state(status))
                    }
                    if let word = ChatAgentText.state(agent) {
                        Text(word).font(.rafu(11)).foregroundStyle(theme.palette.textSecondary)
                    }
                }
                .fixedSize()
            }
            .lineLimit(1)
            .padding(.horizontal, 7)
            .frame(height: rowHeight)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(marked == choice ? theme.palette.selection : .clear)
            )
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { if $0 { marked = choice } }
        .help(ChatAgentText.subtitle(agent))
        .accessibilityAddTraits(agent.id == chosen ? .isSelected : [])
    }

    private func newButton(_ program: ChatStartProgram) -> some View {
        let choice = CanvasMessageFieldChoice.new(program.cli)
        let name = program.cli.displayName
        return Button {
            chooseNew(program.cli)
        } label: {
            AgentIconView(
                cli: program.cli, size: 15, tint: CanvasCardPalette.of(theme).agent(program.cli)
            )
            .rafuFrame(width: 30, height: 30)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.palette.hover)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(theme.palette.accent, lineWidth: 1.5)
                    .opacity(marked == choice ? 1 : 0)
            )
            .contentShape(.rect(cornerRadius: 8))
            .opacity(program.isReady ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .disabled(!program.isReady)
        .onHover { if $0, program.isReady { marked = choice } }
        .help(Self.help(program))
        .accessibilityLabel("New \(name)")
        .accessibilityHint(Self.help(program))
    }

    static func help(_ program: ChatStartProgram) -> String {
        if case .blocked(_, let help) = program.state { return help }
        return program.isReady
            ? "New \(program.cli.displayName). It starts when you send the message."
            : "Rafu still checks \(program.cli.displayName)."
    }

    private func press(_ press: KeyPress, in choices: [CanvasMessageFieldChoice])
        -> KeyPress.Result
    {
        switch press.key {
        case .upArrow: marked = .moved(.up, from: marked, in: choices)
        case .downArrow: marked = .moved(.down, from: marked, in: choices)
        case .leftArrow: marked = .moved(.left, from: marked, in: choices)
        case .rightArrow: marked = .moved(.right, from: marked, in: choices)
        case .escape: close()
        case .return, .space:
            switch marked {
            case .agent(let id): choose(id)
            case .new(let program): chooseNew(program)
            case nil: break
            }
        default:
            // No letter goes to the tools of the board while the list is open.
            return press.modifiers.contains(.command) ? .ignored : .handled
        }
        return .handled
    }
}
