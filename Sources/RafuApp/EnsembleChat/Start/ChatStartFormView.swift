import AppKit
import RafuCore
import SwiftUI

/// Program, account, model, effort and first instruction of a new agent.
struct ChatStartFormView: View {
    @Bindable var model: ChatStartModel
    let board: CanvasBoardState
    let session: WorkspaceSession
    var showsSuggestions = false
    var didStart: () -> Void = {}

    @Environment(\.rafuTheme) private var theme
    @FocusState private var isInstructionFocused: Bool

    var body: some View {
        let programs = model.programs
        let program = programs.first { $0.cli == model.form.cli }
        VStack(alignment: .leading, spacing: RafuMetrics.space3) {
            ChatStartProgramPicker(programs: programs, selection: model.form.cli) {
                model.form.select($0)
            }
            if let program, case .blocked(_, let help) = program.state {
                ChatStartHelp(text: help)
            }
            VStack(alignment: .leading, spacing: RafuMetrics.space2) {
                TextField(
                    "First instruction", text: $model.form.instruction,
                    prompt: Text(
                        "What must the agent do first? You can also start with no instruction."
                    )
                    .foregroundStyle(theme.palette.textMuted),
                    axis: .vertical
                )
                .textFieldStyle(.plain)
                .font(.rafu(14))
                .lineLimit(3...8)
                .focused($isInstructionFocused)
                // Return starts the agent. Shift-Return adds a line.
                .onSubmit(start)
                .onKeyPress(.return, phases: .down) { press in
                    guard press.modifiers.contains(.shift) else { return .ignored }
                    let isDone = NSApplication.shared.sendAction(
                        #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), to: nil,
                        from: nil)
                    if !isDone { model.form.instruction += "\n" }
                    return .handled
                }
                HStack(spacing: RafuMetrics.space2) {
                    ChatStartOptions(form: $model.form, entries: program?.entries ?? [])
                    Spacer(minLength: 0)
                    Button("Start agent", action: start)
                        .buttonStyle(RafuProminentButtonStyle(quietWhenDisabled: true))
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(program?.isReady != true)
                        .help("Start the agent (Return)")
                }
            }
            .padding(RafuMetrics.space3)
            .background(
                RoundedRectangle(cornerRadius: RafuMetrics.radiusPanel, style: .continuous)
                    .fill(theme.palette.elevatedBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: RafuMetrics.radiusPanel, style: .continuous)
                    .strokeBorder(
                        isInstructionFocused ? theme.palette.focusRing : theme.palette.borderSubtle
                    )
                    .allowsHitTesting(false)
            )
            if let problem = model.problem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .font(.rafu(12))
                    .foregroundStyle(theme.palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if showsSuggestions {
                ChatStartSuggestions {
                    model.form.instruction = $0
                    isInstructionFocused = true
                }
            }
        }
        .task { await model.refresh() }
    }

    private func start() {
        guard model.programs.first(where: { $0.cli == model.form.cli })?.isReady == true
        else { return }
        if model.start(on: board, session: session) { didStart() }
    }
}

private struct ChatStartProgramPicker: View {
    let programs: [ChatStartProgram]
    let selection: ConductorCLIID
    let select: (ConductorCLIID) -> Void
    @RafuScaled(112) private var tileWidth

    var body: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: tileWidth), spacing: RafuMetrics.space2)],
            spacing: RafuMetrics.space2
        ) {
            ForEach(programs) { program in
                ChatStartProgramTile(program: program, isSelected: program.cli == selection) {
                    select(program.cli)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Agent program")
    }
}

private struct ChatStartProgramTile: View {
    let program: ChatStartProgram
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.rafuTheme) private var theme
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                ChatAgentMark(cli: program.cli, size: 20)
                    .opacity(program.isReady ? 1 : 0.6)
                Text(program.cli.displayName)
                    .font(.rafu(13, weight: .semibold))
                    .foregroundStyle(theme.palette.textPrimary)
                HStack(spacing: 3) {
                    if program.isReady {
                        Image(systemName: "checkmark").accessibilityHidden(true)
                    }
                    Text(program.word)
                }
                .font(.rafu(11.5))
                .foregroundStyle(
                    program.isReady ? theme.palette.success : theme.palette.textMuted)
            }
            .lineLimit(1)
            .padding(RafuMetrics.space3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: RafuMetrics.radiusPanel, style: .continuous)
                    .fill(fill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: RafuMetrics.radiusPanel, style: .continuous)
                    .strokeBorder(
                        isSelected ? theme.palette.textPrimary : theme.palette.borderSubtle,
                        lineWidth: isSelected ? 1.5 : 1)
            )
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(program.cli.displayName)
        .accessibilityValue(program.word)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var fill: Color {
        if isSelected { return theme.palette.selection }
        return isHovering ? theme.palette.hover : theme.palette.elevatedBackground
    }
}

/// Why the program cannot start, and the two ways to go on.
private struct ChatStartHelp: View {
    let text: String
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        HStack(spacing: RafuMetrics.space2) {
            Text(text)
                .font(.rafu(12.5))
                .foregroundStyle(theme.palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Check again", systemImage: "arrow.clockwise") {
                Task { await AgentAvailabilityStore.shared.refresh() }
            }
            .help("Check again")
            Button("Open the Agents pane", systemImage: "person.crop.circle") {
                AgentsPaneRouter.showAgentsPane()
            }
            .help("Open the Agents pane")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(RafuIconButtonStyle(size: 26, iconSize: 12))
    }
}

/// The account menu, and the picker for the model and the effort. "Default"
/// leaves the choice to the program.
private struct ChatStartOptions: View {
    @Binding var form: ChatStartForm
    let entries: [CanvasAgentStartCatalog.Entry]
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style
    @State private var isPresented = false
    @State private var wasKeyChange = false

    var body: some View {
        let values = form.pickerValues(
            models: ConductorSettingsModel.shared.availableModels(for: form.cli),
            speeds: CodexSpeedStore.current.catalog)
        let title = form.pickerTitle(values)
        HStack(spacing: RafuMetrics.space2) {
            if entries.count > 1 {
                Picker("Account", selection: account) {
                    ForEach(entries) { entry in
                        Text(
                            entry.disabledReason.map { "\(entry.profileName) (\($0))" }
                                ?? entry.profileName
                        )
                        .tag(entry.id)
                        .selectionDisabled(!entry.isEnabled)
                    }
                }
                .pickerStyle(.menu)
                .buttonStyle(.borderless)
                .tint(theme.palette.textSecondary)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
                .help("The account of the agent")
            }
            if values.rows.count > 1 || !values.efforts.isEmpty {
                ChatModelChip(
                    title: title, cli: form.cli, speed: form.speed, fadesChange: !wasKeyChange
                ) {
                    isPresented = true
                }
                .help("The model and the effort of the agent")
                .accessibilityLabel("Model and effort of the agent")
                .accessibilityValue(ChatAgentSettingsText.withSpeed(title, form.speed))
                .popover(isPresented: $isPresented, arrowEdge: .top) {
                    RafuModelPickerPopover(
                        content: .init(
                            headline: "Applies at the start",
                            tint: style.tint(form.cli), values: values, actions: actions)
                    ) {
                        wasKeyChange = !$0.isPointer
                        form.choose($0, speeds: CodexSpeedStore.current.catalog)
                    }
                }
                .onChange(of: title) { wasKeyChange = false }
                .task(id: form.cli) {
                    if form.cli == .codex { await CodexSpeedStore.current.refresh() }
                }
            }
        }
    }

    private var actions: [RafuModelPickerPopover.Action] {
        guard form.effort != nil else { return [] }
        return [.init(title: "Default effort") { form.effort = nil }]
    }

    private var account: Binding<String> {
        Binding(
            get: { form.entryID ?? entries.first(where: \.isEnabled)?.id ?? "" },
            set: { form.entryID = $0 })
    }
}

private struct ChatStartSuggestions: View {
    let use: (String) -> Void

    private static let texts = [
        "Review my uncommitted changes", "Explain how this repository is built",
        "Make a plan for a change. Do not edit files.",
    ]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: RafuMetrics.space2) { buttons }
            VStack(alignment: .leading, spacing: RafuMetrics.space2) { buttons }
        }
    }

    private var buttons: some View {
        ForEach(Self.texts, id: \.self) { text in
            Button(text) { use(text) }
                .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                .help("Use this as the first instruction")
        }
    }
}
