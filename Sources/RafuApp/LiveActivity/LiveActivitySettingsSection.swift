import RafuWidgetShared
import SwiftUI

/// Settings ▸ General ▸ Notch ▸ "Live Activity": the master switch, which of
/// the four states show and in what order, the request-text switch, and the
/// controller's status. Hidden in a build without the feature (a build with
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
            Toggle("Show the request text", isOn: requestTextBinding)
                .help(
                    "Off: the island says that an agent asks to run a command, and shows no Allow button. On: it shows one line of the request, and macOS can keep that text."
                )
                .disabled(!model.requestTextControlIsEnabled)
            statusRows
        } header: {
            Text("Live Activity")
        } footer: {
            if !model.isSupported {
                Text(LiveActivitySettingsModel.unavailableText)
            }
        }
        .disabled(!model.isSupported)
        .onAppear { model.reload() }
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
        .frame(height: Self.listHeight)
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
            Text(RafuActivityPresentation.sceneTitle(kind))
            Spacer()
            Toggle(RafuActivityPresentation.sceneTitle(kind), isOn: isOnBinding)
                .labelsHidden()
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
