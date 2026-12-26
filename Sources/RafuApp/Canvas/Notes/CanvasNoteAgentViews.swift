import AppKit
import SwiftUI

private struct CanvasNoteAgentMark: View {
    @Environment(\.rafuTheme) private var theme
    let agent: CanvasNoteAgent
    let size: CGFloat

    var body: some View {
        if let cli = agent.cli {
            AgentIconView(cli: cli, size: size, tint: theme.palette.textPrimary)
        } else {
            CanvasNoteIconView(icon: .terminal, size: size)
        }
    }
}

/// A word that commits: "Undo", "Keep mine", "Apply".
private struct CanvasNoteWordButton: View {
    @Environment(\.rafuTheme) private var theme
    @State private var isHovering = false
    let title: String
    let help: String
    var isMain = false
    let action: () -> Void

    var body: some View {
        let palette = theme.palette
        let colors = CanvasNoteColors(palette: palette)
        Button(action: action) {
            Text(title)
                .font(.rafu(11.5, weight: .semibold))
                .foregroundStyle(isMain ? palette.onAccent : colors.agentWord(palette.accent))
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(
                    isMain ? colors.button : (isHovering ? palette.hover : .clear),
                    in: .rect(cornerRadius: 6)
                )
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { isHovering = $0 }
        .help(help)
    }
}

/// "Claude added 1 line", with Undo.
struct CanvasNoteAgentChip: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    let mark: CanvasNoteAgentChanges.Mark
    let changes: CanvasNoteAgentChanges
    /// The card on the board has no room for the words.
    let isCard: Bool

    var body: some View {
        let palette = theme.palette
        HStack(spacing: 6) {
            CanvasNoteAgentMark(agent: mark.agent, size: 12)
            if !isCard {
                Text("\(mark.agent.name) \(mark.diff.deed)")
                    .font(.rafu(11.5)).foregroundStyle(palette.textPrimary).lineLimit(1)
            }
            CanvasNoteIconButton(
                name: changes.showsMarkDiff ? "Hide the changes" : "Show the changes",
                icon: .eye, size: 18, iconSize: 12, isOn: changes.showsMarkDiff
            ) { changes.showsMarkDiff.toggle() }
            if mark.canUndo {
                CanvasNoteWordButton(
                    title: "Undo", help: "Undo this agent edit  ⌘Z", action: changes.undoMark)
            }
            CanvasNoteIconButton(
                name: "Dismiss", icon: .close, size: 18, iconSize: 12, action: changes.clearMark)
        }
        .padding(.leading, 7).padding(.trailing, 4).padding(.vertical, 2)
        .background {
            Capsule().fill(palette.editorBackground)
            Capsule().fill(palette.violet.opacity(CanvasNoteColors.agentShare))
        }
        .overlay {
            Capsule().strokeBorder(
                LinearGradient(
                    colors: contrast == .increased
                        ? [palette.borderStrong, palette.borderStrong]
                        : [palette.violet, palette.info],
                    startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
        }
        .help("\(mark.agent.name) \(mark.diff.deed)")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(mark.agent.name) \(mark.diff.deed)")
    }
}

/// A new text for the whole note, while the user types.
struct CanvasNoteAgentBanner: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    let proposal: CanvasNoteAgentChanges.Proposal
    let diff: CanvasNoteDiff
    let changes: CanvasNoteAgentChanges

    var body: some View {
        let palette = theme.palette
        let name = proposal.agent.name
        VStack(alignment: .leading, spacing: 7) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 7) {
                    CanvasNoteAgentMark(agent: proposal.agent, size: 13)
                    message.frame(
                        minWidth: 150, idealWidth: 150, maxWidth: .infinity,
                        alignment: .leading)
                    buttons(name)
                }
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .top, spacing: 7) {
                        CanvasNoteAgentMark(agent: proposal.agent, size: 13).padding(.top, 1)
                        message
                    }
                    HStack(spacing: 7) {
                        Spacer(minLength: 0)
                        buttons(name)
                    }
                }
            }
            if changes.showsDiff { CanvasNoteDiffView(diff: diff) }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background {
            RoundedRectangle(cornerRadius: 9).fill(palette.editorBackground)
            RoundedRectangle(cornerRadius: 9).fill(palette.violet.opacity(0.09))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 9).strokeBorder(
                LinearGradient(
                    colors: contrast == .increased
                        ? [palette.borderStrong, palette.borderStrong]
                        : [palette.violet, palette.accent],
                    startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
        }
        .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(name) wants to replace this note")
    }

    private var message: some View {
        Text(
            "\(Text(proposal.agent.name).bold()) wants to replace this note while you type. \(diff.sentence)"
        )
        .font(.rafu(12)).foregroundStyle(theme.palette.textPrimary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func buttons(_ name: String) -> some View {
        HStack(spacing: 7) {
            CanvasNoteIconButton(
                name: changes.showsDiff ? "Hide the changes" : "Show the changes", icon: .eye,
                isOn: changes.showsDiff
            ) { changes.showsDiff.toggle() }
            CanvasNoteWordButton(
                title: "Keep mine",
                help: "Keep your text. \(name) gets an answer that says the note changed.",
                action: changes.keepMine)
            CanvasNoteWordButton(
                title: "Apply", help: "Apply the edit of \(name). One Undo step.", isMain: true,
                action: changes.apply)
        }
        .fixedSize()
    }
}

/// The lines that change: a sign and a colour for each, so colour is not the
/// only mark.
struct CanvasNoteDiffView: View {
    @Environment(\.rafuTheme) private var theme
    let diff: CanvasNoteDiff

    /// More lines would fill the window.
    private static let maximumLines = 400

    var body: some View {
        let colors = CanvasNoteColors(palette: theme.palette)
        let added = colors.agentWord(theme.palette.success)
        let removed = colors.agentWord(theme.palette.error)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(
                    Array(diff.lines.prefix(Self.maximumLines).enumerated()), id: \.offset
                ) { _, line in
                    Text((line.isAdded ? "+ " : "- ") + line.text)
                        .foregroundStyle(
                            line.isAdded ? added : removed
                        )
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 1.5)
                        .accessibilityLabel((line.isAdded ? "New: " : "Old: ") + line.text)
                }
                if diff.lines.count > Self.maximumLines {
                    Text("\(diff.lines.count - Self.maximumLines) more lines")
                        .foregroundStyle(theme.palette.textMuted)
                }
            }
            .font(.rafu(11.5, design: .monospaced))
            .lineSpacing(3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: 190)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - New lines

/// A row of Read mode that an agent wrote.
struct CanvasNoteFreshRow: ViewModifier {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuMotionLevel) private var motion
    let isFresh: Bool
    let isFading: Bool

    func body(content: Content) -> some View {
        content.background {
            if isFresh {
                theme.palette.violet.opacity(0.10)
                    .overlay(alignment: .leading) {
                        Rectangle().fill(theme.palette.violet).frame(width: 2.5)
                    }
                    .opacity(isFading ? 0 : 1)
                    .animation(motion.once(.easeOut(duration: 1.4)), value: isFading)
                    .transition(.opacity)
                    .accessibilityHidden(true)
            }
        }
        .animation(motion.once(.easeOut(duration: 0.2)), value: isFresh)
    }
}

/// The same marks over the text of Edit mode.
final class CanvasNoteFreshView: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private var frames: [CGRect] = []
    private var color = NSColor.clear

    func show(_ frames: [CGRect], color: NSColor) {
        guard frames != self.frames || color != self.color else { return }
        self.frames = frames
        self.color = color
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        for frame in frames where frame.intersects(dirtyRect) {
            color.withAlphaComponent(0.10).setFill()
            frame.fill(using: .sourceOver)
            color.setFill()
            CGRect(x: frame.minX, y: frame.minY, width: 2.5, height: frame.height).fill()
        }
    }

    func appear(_ motion: RafuMotionLevel) {
        guard motion != .off else { return }
        alphaValue = 0
        animate(to: 1, 0.2)
    }

    func fade() { animate(to: 0, 1.4) }

    private func animate(to alpha: CGFloat, _ duration: TimeInterval) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = alpha
        }
    }
}
