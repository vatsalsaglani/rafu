import RafuWidgetShared
import SwiftUI

/// Settings ▸ Notch & Island ▸ "Dynamic Island": the switch, which of the four
/// states show and in what order, the request text, the name beside the mascot
/// and the status. Hidden in a build without the feature (a build with
/// `-DRAFU_NO_LIVE_ACTIVITY`, or without the macOS 27.3 SDK). On a macOS
/// before 27.3 it shows, disabled, with the reason.
struct LiveActivitySettingsSection: View {
    let model: LiveActivitySettingsModel
    /// The kind of this Mac.
    let mac: NotchCompanionSurface

    var body: some View {
        if LiveActivitySettingsModel.isFeatureBuilt {
            LiveActivitySettingsRows(
                model: model, mac: mac, status: LiveActivityStatusRegistry.provider)
        }
    }
}

private struct LiveActivitySettingsRows: View {
    @Environment(SettingsPreviewModel.self) private var preview: SettingsPreviewModel?
    let model: LiveActivitySettingsModel
    let mac: NotchCompanionSurface
    let status: any LiveActivityStatusProviding

    var body: some View {
        let reason = NotchSettingsPresentation.islandReason(
            isSupported: model.isSupported, isEnabled: model.isEnabled)
        SettingsSection(SettingsRowID.liveActivity.info.section) {
            SettingsSwitchRow(
                .liveActivity, isOn: enabledBinding,
                text: NotchSettingsPresentation.liveActivity(isOn: model.isEnabled, mac: mac),
                reason: NotchSettingsPresentation.liveActivityReason(
                    isSupported: model.isSupported))
            SettingsRow(
                .liveActivityOrder, text: NotchSettingsPresentation.order, reason: reason,
                control: { EmptyView() }, actions: { EmptyView() },
                below: { LiveActivityOrderList(model: model, isDisabled: reason != nil) })
            SettingsSwitchRow(
                .liveActivityRequestText, isOn: requestTextBinding,
                text: NotchSettingsPresentation.requestText(isOn: model.showsRequestText),
                reason: NotchSettingsPresentation.requestTextReason(
                    isSupported: model.isSupported, isEnabled: model.isEnabled,
                    scenes: model.scenes))
            SettingsRow(
                .liveActivityName,
                text: model.nameStyle == .custom ? "At most 2 characters." : nil, reason: reason,
                isSpokenByControl: true
            ) {
                CustomizeMenu(
                    title: SettingsRowID.liveActivityName.title,
                    items: RafuActivityNameStyle.allCases.map {
                        AppearanceChoiceItem(raw: $0.rawValue, title: $0.title)
                    },
                    selection: model.nameStyle.rawValue
                ) { raw in
                    model.setNameStyle(RafuActivityNameStyle(storedValue: raw))
                    preview?.changed(.liveActivityName)
                }
                .accessibilityHint(reason ?? "")
                .onHover { if !$0 { preview?.leave(.liveActivityName) } }
            }
            if model.nameStyle == .custom {
                LiveActivityCustomNameRow(model: model, reason: reason)
            }
            if model.isSupported, model.isEnabled {
                // In view when the user can do something, else a rare row.
                if status.canStartAgain {
                    statusRow
                } else {
                    SettingsAdvanced([.liveActivityStatus]) { statusRow }
                }
            }
        }
        .onSettingsPageShown { model.reload() }
    }

    private var statusRow: some View {
        SettingsRow(
            .liveActivityStatus,
            text: NotchSettingsPresentation.status(
                status.statusText, showsControls: status.showsControls)
        ) {
            Button("Start again") { status.startAgain() }
                .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                .disabled(!status.canStartAgain)
                .help(
                    status.canStartAgain
                        ? "Asks macOS to show the activity again"
                        : "There is nothing to start again")
        }
    }

    private var enabledBinding: Binding<Bool> {
        Binding(get: { model.isEnabled }, set: { model.setEnabled($0) })
    }

    private var requestTextBinding: Binding<Bool> {
        Binding(get: { model.showsRequestText }, set: { model.setShowsRequestText($0) })
    }
}

/// The four states with their place, a button up, a button down and a switch.
/// A drag also moves a state.
private struct LiveActivityOrderList: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(SettingsPreviewModel.self) private var preview: SettingsPreviewModel?
    @State private var dropTarget: RafuActivityScene.Kind?
    let model: LiveActivitySettingsModel
    let isDisabled: Bool

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(model.order.enumerated()), id: \.element) { index, kind in
                if index > 0 {
                    Rectangle().fill(theme.palette.borderSubtle).frame(height: 1)
                }
                LiveActivitySceneRow(
                    model: model, kind: kind, position: index + 1, isDisabled: isDisabled
                )
                // The dragged state takes the place of this one.
                .overlay {
                    if dropTarget == kind {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(theme.palette.accent, lineWidth: 1.5)
                            .padding(.horizontal, -5)
                    }
                }
                .dropDestination(for: String.self) { names, _ in
                    drop(names, on: kind)
                } isTargeted: { isTargeted in
                    if isTargeted {
                        dropTarget = kind
                    } else if dropTarget == kind {
                        dropTarget = nil
                    }
                }
            }
        }
        // A move puts another button under the pointer. A preview there would
        // show the way back, thus it waits until the pointer leaves the list.
        .onHover { if !$0 { preview?.leave(.liveActivityOrder) } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Live Activity states, in order")
    }

    private func drop(_ names: [String], on kind: RafuActivityScene.Kind) -> Bool {
        dropTarget = nil
        guard !isDisabled, let source = names.first.flatMap(RafuActivityScene.Kind.init),
            let move = LiveActivityOrderMove(source, on: kind, in: model.order)
        else { return false }
        model.move(fromOffsets: move.source, toOffset: move.destination)
        preview?.changed(.liveActivityOrder)
        return true
    }
}

/// A drop of one state on another: it takes the place of the other one.
nonisolated struct LiveActivityOrderMove: Equatable {
    let source: IndexSet
    let destination: Int

    init?(
        _ kind: RafuActivityScene.Kind, on target: RafuActivityScene.Kind,
        in order: [RafuActivityScene.Kind]
    ) {
        guard kind != target, let from = order.firstIndex(of: kind),
            let to = order.firstIndex(of: target)
        else { return nil }
        source = IndexSet(integer: from)
        destination = from < to ? to + 1 : to
    }
}

/// One state in the list. The row is one accessibility element with a spoken
/// label such as "Agent requests, on, 1 of 4" and the actions of its buttons.
private struct LiveActivitySceneRow: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(SettingsPreviewModel.self) private var preview: SettingsPreviewModel?
    @RafuScaled(31) private var minimumHeight
    let model: LiveActivitySettingsModel
    let kind: RafuActivityScene.Kind
    let position: Int
    let isDisabled: Bool

    var body: some View {
        let title = RafuActivityPresentation.sceneTitle(kind)
        HStack(spacing: 5) {
            Text("\(position). \(title)")
                .font(.rafu(13))
                .foregroundStyle(isDisabled ? theme.palette.textMuted : theme.palette.textPrimary)
                .frame(maxWidth: .infinity, minHeight: minimumHeight, alignment: .leading)
                .contentShape(Rectangle())
                .draggable(kind.rawValue)
                .help("Drag it to change the order")
            moveButton(
                "Move \(title) up", icon: "arrow.up", tooltip: "Move up",
                canMove: model.scenes.canMoveUp(kind)
            ) { $0.moveUp(kind) }
            moveButton(
                "Move \(title) down", icon: "arrow.down", tooltip: "Move down",
                canMove: model.scenes.canMoveDown(kind)
            ) { $0.moveDown(kind) }
            Toggle(title, isOn: isOnBinding)
                .toggleStyle(CustomizeSwitchStyle())
                .settingsPreviewed(
                    isDisabled ? nil : .liveActivityOrder,
                    value: value { $0.toggle(kind) })
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(model.rowLabel(for: kind))
        .accessibilityActions {
            Button(model.isOn(kind) ? "Turn off" : "Turn on") {
                isOnBinding.wrappedValue.toggle()
            }
            if model.scenes.canMoveUp(kind) {
                Button("Move up") { change { $0.moveUp(kind) } }
            }
            if model.scenes.canMoveDown(kind) {
                Button("Move down") { change { $0.moveDown(kind) } }
            }
        }
    }

    private func moveButton(
        _ name: String, icon: RafuGlyph, tooltip: String, canMove: Bool,
        edit: @escaping (inout RafuActivitySceneSettings) -> Void
    ) -> some View {
        RafuIconButton(name, icon: icon, tooltip: tooltip, size: 24) { change(edit) }
            .disabled(!canMove)
            .onHover { isInside in
                guard canMove, !isDisabled else { return }
                preview?.hover(.liveActivityOrder, value: value(edit), isInside: isInside)
            }
    }

    /// The list after `edit`, for the picture. Nothing is stored.
    private func value(_ edit: (inout RafuActivitySceneSettings) -> Void)
        -> SettingsPreviewValue
    {
        var next = model.scenes
        edit(&next)
        return .choice(LiveActivityScenesChoice(next).rawValue)
    }

    private func change(_ edit: (inout RafuActivitySceneSettings) -> Void) {
        guard !isDisabled else { return }
        model.edit(edit)
        preview?.changed(.liveActivityOrder)
    }

    private var isOnBinding: Binding<Bool> {
        Binding(get: { model.isOn(kind) }, set: { isOn in change { $0.setOn(isOn, for: kind) } })
    }
}

/// The text of the name "Custom". The field keeps its own draft and stores it
/// only when the edit ends (Return, focus leaves, the row goes away): a cut
/// while an input method composes (Gujarati, Japanese) would break the text.
private struct LiveActivityCustomNameRow: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(SettingsPreviewModel.self) private var preview: SettingsPreviewModel?
    let model: LiveActivitySettingsModel
    let reason: String?

    @State private var draft = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        SettingsRow(.liveActivityCustomName, reason: reason) {
            TextField(
                SettingsRowID.liveActivityCustomName.title, text: $draft,
                prompt: Text("2 characters")
            )
            .textFieldStyle(.plain)
            .labelsHidden()
            .font(.rafu(12))
            .foregroundStyle(theme.palette.textPrimary)
            .focused($isFocused)
            .rafuFrame(width: 96)
            .rafuField(isFocused: isFocused)
        }
        .onSubmit(commit)
        .onChange(of: isFocused) { _, focused in
            if !focused { commit() }
        }
        .onAppear { draft = model.customName }
        .onDisappear(perform: commit)
    }

    private func commit() {
        let old = model.customName
        model.setCustomName(draft)
        draft = model.customName
        if draft != old { preview?.changed(.liveActivityCustomName) }
    }
}
