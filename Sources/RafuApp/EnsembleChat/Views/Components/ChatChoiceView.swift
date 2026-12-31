import JSONRenderClient
import JSONRenderCore
import JSONRenderSwiftUI
import RafuCore
import SwiftUI

/// A question of the agent with its answers. A press gives the id of the answer
/// to the host, which puts a draft in the message field. It sends nothing.
@JRComponent("ChatChoice", description: "Answers: items [{id, label, note?, isRecommended}].")
nonisolated struct ChatChoiceView: View {
    @JRProp(description: "Rows of {id, label, note?, isRecommended}.")
    var items: [JSONRenderCore.JSONValue]

    var body: some View { ChatChoiceList(rows: ChatViewRow.rows(items)) }
}

private struct ChatChoiceList: View {
    let rows: [ChatViewRow]
    @FocusState private var focused: String?
    @Environment(\.chatView) private var view

    var body: some View {
        let s = view.scale
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5 * s) {
                if let program = view.program { ChatAgentMark(cli: program, size: 11 * s) }
                Text(intro).chatViewText(11.5).foregroundStyle(view.ink.secondary.color)
            }
            .padding(.bottom, 5 * s)
            .accessibilityElement(children: .combine)
            VStack(spacing: 4 * s) {
                ForEach(rows.indices, id: \.self) { index in
                    let id = rows[index].text("id", or: "")
                    ChatAnswerRow(
                        row: rows[index], badge: badge(at: index), isMarked: id == marked,
                        choose: choose.map { choose in { choose(id) } }
                    )
                    .focused($focused, equals: id)
                }
            }
            .chatViewArrowKeys(move)
            if let foot {
                HStack(spacing: 6 * s) {
                    Image(systemName: foot.symbol)
                        .font(.chatView(9.5, weight: .semibold))
                        .frame(width: 12 * s)
                        .accessibilityHidden(true)
                    Text(foot.text).chatViewText(11.5)
                }
                .foregroundStyle(view.ink.secondary.color)
                .padding(.top, 6 * s)
                .accessibilityElement(children: .combine)
            }
        }
        .rafuAnimateOnce(ChatViewMotion.mark, value: view.choice)
    }

    /// An id can be a word. Then each answer has a letter, so that all have the
    /// same width, and the word is only in the message to the agent.
    private var hasWords: Bool { rows.contains { $0.text("id", or: "").count > 3 } }

    private func badge(at index: Int) -> String {
        guard hasWords, let letter = UnicodeScalar(65 + index), index < 26 else {
            return rows[index].text("id", or: "").uppercased()
        }
        return String(letter)
    }

    private var choose: ((String) -> Void)? {
        if case .open = view.choice { view.choose } else { nil }
    }

    private var marked: String? {
        switch view.choice {
        case .open(let marked): marked
        case .answered(let id): id
        case .earlier: nil
        }
    }

    private var intro: String {
        let asks = "\(view.agentName) asks."
        return choose == nil
            ? asks : asks + " Your answer goes into the message field. Nothing is sent."
    }

    private var foot: (symbol: String, text: String)? {
        switch view.choice {
        case .open: return nil
        case .answered(let id):
            let label = rows.first { $0.text("id") == id }?.text("label")
            return (
                "checkmark",
                "You answered: \([hasWords ? nil : id, label].compactMap { $0 }.joined(separator: ", "))."
            )
        case .earlier:
            return ("clock", "An earlier question. Type your answer if it is still necessary.")
        }
    }

    private func move(by offset: Int) -> Bool {
        let ids = rows.map { $0.text("id", or: "") }
        guard choose != nil, let focused, let index = ids.firstIndex(of: focused) else {
            return false
        }
        if ids.indices.contains(index + offset) { self.focused = ids[index + offset] }
        return true
    }
}

private struct ChatAnswerRow: View {
    let row: ChatViewRow
    let badge: String
    let isMarked: Bool
    /// Nil: the row is not a button.
    let choose: (() -> Void)?
    @Environment(\.chatView) private var view

    var body: some View {
        let ink = view.ink
        let style = ChatViewRowButtonStyle(
            fill: isMarked ? ink.optionMarked : ink.option, border: isMarked ? ink.agent : ink.line,
            borderWidth: isMarked ? 1.5 : 1)
        if let choose {
            Button(action: choose) { label }
                .buttonStyle(style)
                // macOS gives Tab to buttons only when the user turned that on in
                // its settings. An answer always has it, one time for each row.
                .focusable(false)
                .focusable()
                .onKeyPress(keys: [.return, .space], phases: .down) { _ in
                    choose()
                    return .handled
                }
                .accessibilityLabel(spoken)
                .accessibilityHint("Puts this answer in the message field. Nothing is sent.")
                .accessibilityAddTraits(isMarked ? .isSelected : [])
        } else {
            ChatViewRowButtonStyle.Surface(style: style, isActive: false) { label }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken)
                .accessibilityAddTraits(isMarked ? .isSelected : [])
        }
    }

    private var label: some View {
        let s = view.scale
        let ink = view.ink
        let shape = RoundedRectangle(cornerRadius: 5 * s, style: .continuous)
        return HStack(alignment: .top, spacing: 8 * s) {
            Text(badge)
                .font(.chatView(11, weight: .semibold, design: .monospaced))
                .foregroundStyle((isMarked ? ink.onAgent : ink.secondary).color)
                .padding(.horizontal, 3 * s)
                .frame(minWidth: 18 * s, minHeight: 18 * s)
                .background { if isMarked { shape.fill(ink.agent.color) } }
                .overlay { if !isMarked { shape.strokeBorder(ink.strongLine.color) } }
                .fixedSize()
            Text(line).chatViewText()
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if row.isTrue("isRecommended") { ChatViewStar() }
        }
        .padding(EdgeInsets(top: 5 * s, leading: 6 * s, bottom: 5 * s, trailing: 8 * s))
    }

    private var line: AttributedString {
        var line = AttributedString(row.text("label", or: ""))
        line.font = RafuFont.chatView(weight: choose == nil ? .medium : .semibold)
            .resolved(scale: 1, reading: view.readingSize)
        line.foregroundColor = view.ink.text.color
        if let note = row.text("note") {
            var part = AttributedString(" " + note)
            part.foregroundColor = view.ink.secondary.color
            line += part
        }
        return line
    }

    private var spoken: String {
        [
            badge.lowercased(), row.text("label"), row.text("note"),
            row.isTrue("isRecommended") ? "recommended by \(view.agentName)" : nil,
        ].compactMap { $0 }.joined(separator: ", ")
    }
}
