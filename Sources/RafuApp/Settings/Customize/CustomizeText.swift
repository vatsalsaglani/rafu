/// The line under the preview: what an option does.
nonisolated struct CustomizeExplanation: Equatable, Sendable {
    /// Shown in bold before the text.
    var title: String?
    let text: String

    static let start = CustomizeExplanation(
        text:
            "Change an option. The preview goes to the part that changes and marks it. Drag the preview to move it."
    )
    static let undone = CustomizeExplanation(text: "The last change is undone.")

    static func chosen(_ look: AppearanceLook) -> CustomizeExplanation {
        CustomizeExplanation(
            title: look.title,
            text:
                "is on in all open windows. It did not change your theme, text sizes or density.")
    }

    static func reset(_ look: AppearanceLook) -> CustomizeExplanation {
        CustomizeExplanation(
            title: "Reset.",
            text: look == .custom
                ? "The options have their standard values."
                : "The options are back at the \(look.title) look.")
    }
}

nonisolated extension CustomizeRow {
    var title: String {
        switch self {
        case .theme: "Theme"
        case .window: "Window"
        case .sidebarEdge: "Side"
        case .frost: "Frost"
        case .fileIcons: "Coloured file icons"
        case .option(let option):
            switch option {
            case .interfaceTextSize: "Interface text"
            case .codeFontSize: "Code and terminal"
            case .terminalFontSize: "Terminal text"
            case .readingTextSize: "Chat and notes"
            case .density: "Density"
            case .motion: "Motion"
            case .sidebarStyle: "Sidebar"
            case .sidebarPinned: "Keep the sidebar open"
            case .sidebarMark: "Sidebar mark"
            case .sidebarChatAgents: "Agents in a chat"
            case .chatRunningWork: "Running work in a chat"
            case .chatReplyViews: "Views in replies"
            case .boardCards: "Cards"
            case .boardFocus: "Focus"
            case .boardUnfocusedTerminals: "Unfocused terminals"
            case .boardMessageField: "Show message field"
            case .boardMascot: "Show mascot on the board"
            case .boardReplies: "Replies on the board"
            case .boardEmptyState: "Empty board drawing"
            case .effortControl: "Effort control"
            case .funMode: "Fun mode"
            case .effortFunControl: "Effort in Fun mode"
            case .notesLiveMarkdown: "Live Markdown in notes"
            case .notesFormatBar: "Format bar on selected text"
            case .notesCovers: "Covers and icons on notes"
            }
        }
    }

    var explanation: CustomizeExplanation {
        CustomizeExplanation(title: title + ".", text: explanationText)
    }

    private var explanationText: String {
        switch self {
        case .theme: "The colours of all windows. All theme settings has the light and dark pair."
        case .window: "Frosted shows the desktop through the frame."
        case .sidebarEdge:
            "The side of the window that has the sidebar. View menu, Option-Command-B."
        case .frost: "How much of the desktop shows through a Frosted window."
        case .fileIcons: "File-type colours in the Files list and the tabs. Also in General."
        case .option(let option):
            switch option {
            case .interfaceTextSize:
                "Sidebar, tabs, cards, menus and the status bar, at actual size. Rows grow with the text. Widths do not, so long labels get shorter."
            case .codeFontSize:
                "One size for the editor and the terminals, at actual size. To give the terminals a different size, use More."
            case .terminalFontSize:
                "A size for the terminals that is different from the editor."
            case .readingTextSize:
                "The text that you read: chat messages, notes and the Markdown preview. Actual size."
            case .density:
                "The row height in lists and the space between chat messages. The text size does not change."
            case .sidebarStyle:
                "Float: the section opens as a card beside the pill. Grow: the pill grows into the panel, one surface. Top: a flat sidebar, and the pill becomes a row of icons at its top. Dock: the rail and the sidebar are flat, at the edge of the window."
            case .sidebarPinned:
                "On: the editor moves aside. Off: the sidebar lies over the editor and closes when you click in the editor. The pin button in the sidebar does the same."
            case .sidebarMark:
                "The mark on the icon of the open section: a solid disc, or a tint with an accent ring."
            case .sidebarChatAgents:
                "The agent icons in a rail of their own, or in the top row of the chat."
            case .chatRunningWork:
                "What an agent runs in the background, above the message field. Rows: a row for each one. Line: one thin line; press it to see the list. Off: only in the conversation."
            case .chatReplyViews:
                "An agent can show facts, steps, files or a chart in its reply. Agent decides: the agent chooses the look, or Rafu uses Tint. Tint: the colour of the agent. Card: a thin line. Flat: a part of the text. Off: the text as the agent wrote it."
            case .boardCards:
                "State edge: a thin line and a light header tint in the colour of the agent state. Quiet: no state colour on the card."
            case .boardFocus:
                "Glow: a soft edge in the colour of the agent. Spotlight: the other cards go dim. Plain: a border only."
            case .boardUnfocusedTerminals:
                "Glass slab: light from above and an edge light, the card stays solid. Bent screen: bowed top and bottom, the text stays flat. Real frost: the card shows the board behind it while the board is still. Flat: none of these."
            case .boardMessageField:
                "Off: the board is clear, a small button brings the field back, and the mascot goes too."
            case .boardMascot:
                "The mascot sits on the terminal that gets your message, so it shows only with the message field. It does not loop. The notch mascot has its own switch in Notch & Island."
            case .boardReplies:
                "Flow: a reply to you shows above the message field, and a click makes it a sheet with all of its text. Slips: one quiet line for each agent, which opens under the pointer. Off: only the card shows that a reply came. Rafu never saves this text."
            case .boardEmptyState:
                "The drawing on a board with no cards: the pocket with the mascot, or one line of thread."
            case .motion:
                "Full: travel and springs. Calm: short fades only, the same as Reduce Motion. Off: no animation. Keyboard actions never animate."
            case .effortControl:
                "Slider: horizontal. Rail: the same slider, vertical. Ladder: one row for each level."
            case .funMode:
                "The effort control becomes a gear lever, a dial or stitches. The levels, the words and the keys stay the same."
            case .effortFunControl:
                "Gear lever, dial or stitches. Each one has the same levels and keys."
            case .notesLiveMarkdown:
                "Notes show headings, lists and images as you type. The note stays plain Markdown."
            case .notesFormatBar:
                "It shows above selected text in a note. Off: use the keys and the slash menu."
            case .notesCovers:
                "Off: notes show the title only. The cover and icon stay in the note file."
            }
        }
    }
}
