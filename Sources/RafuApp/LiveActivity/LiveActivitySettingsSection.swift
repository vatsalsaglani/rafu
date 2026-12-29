import RafuWidgetShared
import SwiftUI

/// Settings ▸ Notch & Island ▸ "Live Activity": the master switch, which of
/// the four states show and in what order, the request-text switch, the name
/// beside the mascot, and the controller's status. Hidden in a build without the feature (a build with
/// `-DRAFU_NO_LIVE_ACTIVITY`, or without the macOS 27.3 SDK). On a macOS
/// before 27.3 it shows, disabled, with the reason.
struct LiveActivitySettingsSection: View {
    @State private var model = LiveActivitySettingsModel()

    var body: some View {
        if LiveActivitySettingsModel.isFeatureBuilt {
            LiveActivitySettingsContent(
                model: model, status: LiveActivityStatusRegistry.provider)
        }
    }
}

private struct LiveActivitySettingsContent: View {
    let model: LiveActivitySettingsModel
    let status: any LiveActivityStatusProviding

    /// Four rows of the reorder list.
    private static let listHeight: CGFloat = 4 * 30 + 8

    var body: some View {
        Section {
            Toggle("Show Rafu in the Dynamic Island", isOn: enabledBinding)
                .help(
                    "macOS shows a Live Activity in the Dynamic Island, or in the menu bar on a Mac without one. Needs macOS 27.3."
                )
                .settingsAnchor(.liveActivity)
            VStack(alignment: .leading, spacing: 6) {
                Text("Show, in this order:")
                scenesList
                HStack {
                    Button("Move Up") { model.moveSelectionUp() }
                        .disabled(!model.canMoveSelectionUp)
                    Button("Move Down") { model.moveSelectionDown() }
                        .disabled(!model.canMoveSelectionDown)
                }
            }
            .settingsAnchor(.liveActivityOrder)
            Toggle("Show the request text", isOn: requestTextBinding)
                .help(
                    "Off: the island says that an agent asks to run a command, and shows no Allow button. On: it shows one line of the request, and macOS can keep that text."
                )
                .disabled(!model.requestTextControlIsEnabled)
                .settingsAnchor(.liveActivityRequestText)
            LiveActivityNameRows(model: model)
            statusRows
        } header: {
            Text("Live Activity").rafuFormHeader()
        } footer: {
            Group {
                if !model.isSupported {
                    Text(LiveActivitySettingsModel.unavailableText)
                }
            }
            .rafuFormFooter()
        }
        .disabled(!model.isSupported)
        .onSettingsPageShown { model.reload() }
    }

    private var scenesList: some View {
        List(selection: selectionBinding) {
            ForEach(model.order, id: \.self) { kind in
                LiveActivitySceneRow(model: model, kind: kind)
            }
            .onMove { source, destination in
                model.move(fromOffsets: source, toOffset: destination)
            }
        }
        .rafuFrame(height: Self.listHeight)
        .accessibilityLabel("Live Activity states, in order")
    }

    @ViewBuilder
    private var statusRows: some View {
        if model.isSupported && model.isEnabled {
            if !status.statusText.isEmpty {
                LabeledContent("Status") {
                    Text(status.statusText)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
            Button("Start again") { status.startAgain() }
                .disabled(!status.canStartAgain)
                .help("Asks macOS to show the activity again. Rafu must be the front app.")
                .settingsAnchor(.liveActivityStatus)
            if !status.showsControls {
                Text("This build shows the island without buttons.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var enabledBinding: Binding<Bool> {
        Binding(get: { model.isEnabled }, set: { model.setEnabled($0) })
    }

    private var requestTextBinding: Binding<Bool> {
        Binding(get: { model.showsRequestText }, set: { model.setShowsRequestText($0) })
    }

    private var selectionBinding: Binding<RafuActivityScene.Kind?> {
        Binding(get: { model.selection }, set: { model.selection = $0 })
    }
}

/// One state in the list: its name and its switch. The row is one
/// accessibility element with a spoken label such as "Agent requests, on,
/// 1 of 4" and the actions that the pointer has as a drag.
private struct LiveActivitySceneRow: View {
    let model: LiveActivitySettingsModel
    let kind: RafuActivityScene.Kind

    var body: some View {
        HStack {
            Text(RafuActivityPresentation.sceneTitle(kind)).rafuListText()
            Spacer()
            Toggle(RafuActivityPresentation.sceneTitle(kind), isOn: isOnBinding)
                .toggleStyle(CustomizeSwitchStyle())
        }
        .tag(kind)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(model.rowLabel(for: kind))
        .accessibilityActions {
            Button(model.isOn(kind) ? "Turn off" : "Turn on") {
                model.setOn(!model.isOn(kind), for: kind)
            }
            if model.scenes.canMoveUp(kind) {
                Button("Move up") { model.moveUp(kind) }
            }
            if model.scenes.canMoveDown(kind) {
                Button("Move down") { model.moveDown(kind) }
            }
        }
    }

    private var isOnBinding: Binding<Bool> {
        Binding(get: { model.isOn(kind) }, set: { model.setOn($0, for: kind) })
    }
}

/// "Name beside the mascot": Off, one script, or Custom with a text field.
/// The field keeps its own draft and stores it only when the edit ends
/// (Return, focus leaves, the section goes away): a cut while an input method
/// composes (Gujarati, Japanese) would break the text.
private struct LiveActivityNameRows: View {
    let model: LiveActivitySettingsModel

    @State private var draft = ""
    @FocusState private var isFieldFocused: Bool

    var body: some View {
        Picker("Name beside the mascot", selection: styleBinding) {
            ForEach(RafuActivityNameStyle.allCases) { style in
                Text(style.title).tag(style)
            }
        }
        .help("Off: the island shows the mascot only. Custom: at most 2 characters.")
        .settingsAnchor(.liveActivityName)
        if model.nameStyle == .custom {
            LabeledContent("Custom name") {
                TextField("Custom name", text: $draft)
                    .focused($isFieldFocused)
                    .rafuFrame(width: 60)
            }
            .help("At most 2 characters.")
            .onSubmit(commit)
            .onChange(of: isFieldFocused) { _, focused in
                if !focused { commit() }
            }
            .onAppear { draft = model.customName }
            .onDisappear(perform: commit)
            .settingsAnchor(.liveActivityCustomName)
        }
    }

    private func commit() {
        model.setCustomName(draft)
        draft = model.customName
    }

    private var styleBinding: Binding<RafuActivityNameStyle> {
        Binding(get: { model.nameStyle }, set: { model.setNameStyle($0) })
    }
}
