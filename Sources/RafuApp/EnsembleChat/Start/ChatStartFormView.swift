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
                .font(.system(size: 14))
                .lineLimit(3...8)
                .focused($isInstructionFocused)
                HStack(spacing: RafuMetrics.space2) {
                    ChatStartOptions(form: $model.form, entries: program?.entries ?? [])
                    Spacer(minLength: 0)
                    Button("Start agent", action: start)
                        .buttonStyle(RafuProminentButtonStyle(quietWhenDisabled: true))
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(program?.isReady != true)
                        .help("Start the agent (Command-Return)")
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
                    .font(.system(size: 12))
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
        if model.start(on: board, session: session) { didStart() }
    }
}

private struct ChatStartProgramPicker: View {
    let programs: [ChatStartProgram]
    let selection: ConductorCLIID
    let select: (ConductorCLIID) -> Void

    var body: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 112), spacing: RafuMetrics.space2)],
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
                AgentIconView(cli: program.cli, size: 20)
                    .opacity(program.isReady ? 1 : 0.6)
                    .accessibilityHidden(true)
                Text(program.cli.displayName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.palette.textPrimary)
                HStack(spacing: 3) {
                    if program.isReady {
                        Image(systemName: "checkmark").accessibilityHidden(true)
                    }
                    Text(program.word)
                }
                .font(.system(size: 11.5))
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
                .font(.system(size: 12.5))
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

/// The account, model and effort menus. "Default" leaves the choice to the
/// program.
private struct ChatStartOptions: View {
    @Binding var form: ChatStartForm
    let entries: [CanvasAgentStartCatalog.Entry]
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        let models = ConductorSettingsModel.shared.availableModels(for: form.cli)
            .filter { CanvasAgentConfigurePlan.isValidModel($0.id) }
        let efforts = ChatStartForm.efforts(for: form.cli)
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
                .help("The account of the agent")
            }
            if !models.isEmpty {
                Picker("Model", selection: $form.model) {
                    Text("Default model").tag(String?.none)
                    ForEach(models) { Text($0.displayName).tag(Optional($0.id)) }
                }
                .help("The model of the agent")
            }
            if !efforts.isEmpty {
                Picker("Effort", selection: $form.effort) {
                    Text("Default effort").tag(String?.none)
                    ForEach(efforts, id: \.self) {
                        Text(ChatStartForm.effortName($0)).tag(Optional($0))
                    }
                }
                .help("How much the agent thinks")
            }
        }
        .pickerStyle(.menu)
        .buttonStyle(.borderless)
        .tint(theme.palette.textSecondary)
        .labelsHidden()
        .controlSize(.small)
        .fixedSize()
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
