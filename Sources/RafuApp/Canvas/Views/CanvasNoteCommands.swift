import SwiftUI

extension FocusedValues {
    /// The note that is in Edit mode in the focused window, if any.
    @Entry var canvasNoteEditing: CanvasNoteModel?
}

/// The Format menu for Canvas notes (review 7.8). Its items are live only while
/// a note is in Edit mode. The shortcuts shown here are handled by the note's
/// text view first (see `CanvasNoteBuffer.setKeyHandling`), because ⌘B and ⇧⌘L
/// also belong to workbench menus; they are attached to the menu items only
/// while a note is being edited, so they never shadow those menus otherwise.
struct CanvasNoteCommands: Commands {
    @FocusedValue(\.canvasNoteEditing) private var editing
    @FocusedValue(\.workspaceSession) private var session

    private var focusedNote: CanvasNoteModel? {
        guard let session, let board = session.selectedCanvas, let card = board.focusedCard,
            case .note = card.content
        else { return nil }
        return session.canvasNoteModel(boardID: board.id, card: card)
    }

    var body: some Commands {
        CommandMenu("Format") {
            let isEditing = editing != nil
            if let editing {
                Button("Done Editing") { editing.endEditing() }
                    .keyboardShortcut(.return, modifiers: .command)
            } else {
                Button("Edit Note") { focusedNote?.beginEditing() }
                    .disabled(focusedNote == nil)
            }
            Divider()
            item(.bold, key: "b", modifiers: .command, enabled: isEditing)
            item(.italic, key: "i", modifiers: .command, enabled: isEditing)
            plain(.strikethrough, enabled: isEditing)
            plain(.highlight, enabled: isEditing)
            item(.code, key: "e", modifiers: .command, enabled: isEditing)
            item(.link, key: "k", modifiers: .command, enabled: isEditing)
            Divider()
            item(.bullets, key: "7", modifiers: [.command, .shift], enabled: isEditing)
            item(.numbers, key: "9", modifiers: [.command, .shift], enabled: isEditing)
            item(.task, key: "l", modifiers: [.command, .shift], enabled: isEditing)
            Divider()
            item(.heading1, key: "1", modifiers: [.command, .option], enabled: isEditing)
            item(.heading2, key: "2", modifiers: [.command, .option], enabled: isEditing)
            item(.heading3, key: "3", modifiers: [.command, .option], enabled: isEditing)
            item(.body, key: "0", modifiers: [.command, .option], enabled: isEditing)
            Divider()
            move("Move Block Up", -1, .upArrow, enabled: isEditing)
            move("Move Block Down", 1, .downArrow, enabled: isEditing)
            Divider()
            picker("Choose Icon…", .icons)
            picker("Choose Cover…", .covers)
        }
    }

    /// For the note that has the keys, in Read mode too.
    private func picker(_ title: String, _ picker: CanvasNoteTools.Picker) -> some View {
        let tools = (editing ?? focusedNote)?.buffer?.tools
        return Button(title) { tools?.openPicker(picker, nil) }
            .disabled(tools?.hasHeader != true)
    }

    private func plain(_ command: CanvasNoteFormatCommand, enabled: Bool) -> some View {
        Button(command.title) { editing?.perform(command) }.disabled(!enabled)
    }

    private func move(_ title: String, _ step: Int, _ key: KeyEquivalent, enabled: Bool)
        -> some View
    {
        Button(title) { editing?.buffer?.tools.moveSelection(step) }
            .disabled(!enabled)
            .modifier(CanvasNoteShortcutModifier(key: key, modifiers: .option, isEnabled: enabled))
    }

    private func item(
        _ command: CanvasNoteFormatCommand, key: KeyEquivalent, modifiers: EventModifiers,
        enabled: Bool
    ) -> some View {
        Button(command.title) { editing?.perform(command) }
            .disabled(!enabled)
            .modifier(
                CanvasNoteShortcutModifier(key: key, modifiers: modifiers, isEnabled: enabled))
    }
}

/// Adds a key equivalent only when `isEnabled`, so an inactive Format item
/// cannot claim a shortcut that another menu owns.
private struct CanvasNoteShortcutModifier: ViewModifier {
    let key: KeyEquivalent
    let modifiers: EventModifiers
    let isEnabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if isEnabled {
            content.keyboardShortcut(key, modifiers: modifiers)
        } else {
            content
        }
    }
}

/// Five icon buttons (Bold, Italic, Code, Link, Task) when the card is at least
/// 320 pt wide, otherwise one "Aa" pull-down with every command. For the note
/// card's header (W6a) and the top of a note in the side panel. It shows only
/// when the bar over the selection is off (Customize, "Format bar on selected
/// text").
struct CanvasNoteFormatBar: View {
    let model: CanvasNoteModel
    /// Card width in card points (not screen points).
    var availableWidth: CGFloat = 320
    var showsEditingLabel = false

    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuTypeScale) private var typeScale
    @Environment(\.canvasNoteFormatBar) private var showsBarOnSelection

    var body: some View {
        if showsBarOnSelection {
            Spacer(minLength: 0)
        } else {
            buttons
        }
    }

    private var buttons: some View {
        HStack(spacing: 2) {
            if availableWidth >= 320 {
                ForEach(CanvasNoteFormatCommand.compactBar, id: \.self) { command in
                    Button {
                        model.perform(command)
                    } label: {
                        Image(systemName: command.symbol)
                    }
                    .buttonStyle(RafuIconButtonStyle(size: 24, iconSize: 12))
                    .help(command.title)
                    .accessibilityLabel(command.title)
                }
            } else {
                Menu {
                    ForEach(CanvasNoteFormatCommand.allCases, id: \.self) { command in
                        Button(command.title) { model.perform(command) }
                    }
                } label: {
                    Text("Aa").font(.rafu(13, weight: .medium), scale: typeScale)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Format")
                .accessibilityLabel("Format")
            }
            Spacer(minLength: 0)
            if showsEditingLabel {
                Text("Editing")
                    .font(.rafu(.caption))
                    .foregroundStyle(theme.palette.textSecondary)
            }
        }
        .padding(.horizontal, 8)
        .rafuFrame(height: 30)
        .rafuDeckFill(theme.palette.editorBackground, .underlay)
    }
}
