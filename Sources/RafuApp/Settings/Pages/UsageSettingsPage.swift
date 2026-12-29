import RafuCore
import SwiftUI

/// Settings ▸ Usage: rings, the order at the notch, and the providers, with one
/// picture of the rings and of the Usage list at the notch.
///
/// The page reads what it always read when it opens: the shared usage refresh
/// and the state of the stored keys. The picture has invented numbers and reads
/// nothing.
struct UsageSettingsPage: View {
    /// What is open in the provider list at first.
    struct Open {
        var more = false
        var providers: Set<UsageProviderID> = []
    }

    @AppStorage(TerminalTitleRingsPreference.key) private var showsTitleRings = true
    @State private var model: UsageSettingsModel
    @State private var preview: SettingsPreviewModel
    /// The one usage refresh path: Settings shows the same snapshots as the
    /// notch and never starts a second reader.
    private let companion: NotchCompanionModel
    private let profiles: AgentProfilesModel
    private let open: Open

    /// The parameters are for tests and pictures.
    init(
        model: UsageSettingsModel = UsageSettingsModel(),
        preview: SettingsPreviewModel = SettingsPreviewModel(),
        companion: NotchCompanionModel = .shared, profiles: AgentProfilesModel = .shared,
        open: Open = Open()
    ) {
        _model = State(initialValue: model)
        _preview = State(initialValue: preview)
        self.companion = companion
        self.profiles = profiles
        self.open = open
    }

    var body: some View {
        SettingsPage(.usage) {
            // It scrolls with the rows, with room for its "Preview" mark.
            UsageRingsPicture(settings: values)
                .padding(.top, 9)
                .environment(preview)
            rings.environment(preview)
            UsageOrderSection(model: model).environment(preview)
            UsageProvidersSection(
                model: model, companion: companion, profiles: profiles,
                open: open)
        }
        .task {
            companion.refreshUsage()
            await model.loadInputStatuses()
        }
    }

    private var values: UsageRingsDescription.Settings {
        UsageRingsDescription.Settings(
            mode: companion.usageDisplayMode, palette: companion.usageRingPalette,
            titleBarRings: showsTitleRings, profileNames: companion.usageShowsProfileNames,
            order: model.stripOrderedEnabledRows().map(\.id))
    }

    private var rings: some View {
        SettingsSection(SettingsRowID.ringMode.info.section) {
            SettingsChoiceRow(
                .ringMode,
                choices: UsageDisplayMode.allCases.map {
                    CustomizeSegment(id: $0.rawValue, title: $0.title)
                },
                selection: companion.usageDisplayMode.rawValue
            ) { raw in
                UsageDisplayMode(rawValue: raw).map(companion.setUsageDisplayMode)
            }
            SettingsChoiceRow(
                .ringColours,
                choices: UsageRingPalette.allCases.map {
                    CustomizeSegment(
                        id: $0.rawValue, title: $0 == .color ? "Colour" : $0.title)
                },
                selection: companion.usageRingPalette.rawValue,
                text: UsageSettingsPresentation.ringColours(companion.usageRingPalette)
            ) { raw in
                UsageRingPalette(rawValue: raw).map(companion.setUsageRingPalette)
            }
            SettingsSwitchRow(
                .titleBarRings, isOn: $showsTitleRings,
                text: UsageSettingsPresentation.titleBarRings(showsTitleRings))
            SettingsSwitchRow(
                .profileNames,
                isOn: Binding(
                    get: { companion.usageShowsProfileNames },
                    set: { companion.setUsageShowsProfileNames($0) }),
                text: UsageSettingsPresentation.profileNames(companion.usageShowsProfileNames))
        }
    }
}

/// The providers that are on, in the order of the Usage list at the notch.
private struct UsageOrderSection: View {
    let model: UsageSettingsModel

    var body: some View {
        let rows = model.stripOrderedEnabledRows()
        SettingsSection(SettingsRowID.notchOrder.info.section) {
            SettingsRow(
                .notchOrder, text: UsageSettingsPresentation.order(isEmpty: rows.isEmpty),
                control: { EmptyView() }, actions: { EmptyView() },
                below: { if !rows.isEmpty { UsageOrderList(model: model, rows: rows) } })
        }
    }
}

/// Each provider with its place, a button up and a button down. A drag also
/// moves a provider.
private struct UsageOrderList: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(SettingsPreviewModel.self) private var preview: SettingsPreviewModel?
    @State private var dropTarget: UsageProviderID?
    let model: UsageSettingsModel
    let rows: [UsageSettingsModel.Row]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 {
                    Rectangle().fill(theme.palette.borderSubtle).frame(height: 1)
                }
                UsageOrderRow(
                    model: model, order: rows.map(\.id), index: index, name: row.displayName
                )
                // The dragged provider takes the place of this one.
                .overlay {
                    if dropTarget == row.id {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(theme.palette.accent, lineWidth: 1.5)
                            .padding(.horizontal, -5)
                    }
                }
                .dropDestination(for: String.self) { names, _ in
                    drop(names, on: row.id)
                } isTargeted: { isTargeted in
                    if isTargeted {
                        dropTarget = row.id
                    } else if dropTarget == row.id {
                        dropTarget = nil
                    }
                }
            }
        }
        // A move puts another button under the pointer. A preview there would
        // show the way back, thus it waits until the pointer leaves the list.
        .onHover { if !$0 { preview?.leave(.notchOrder) } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Providers at the notch, in order")
    }

    private func drop(_ names: [String], on target: UsageProviderID) -> Bool {
        dropTarget = nil
        guard let source = names.first.flatMap(UsageProviderID.init),
            let move = UsageSettingsPresentation.move(source, onto: target, in: rows.map(\.id))
        else { return false }
        model.moveStripProviders(fromOffsets: move.source, toOffset: move.destination)
        preview?.changed(.notchOrder)
        return true
    }
}

/// One provider in the order. The row is one accessibility element, for
/// example "Codex, 2 of 4", with the actions of its buttons.
private struct UsageOrderRow: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(SettingsPreviewModel.self) private var preview: SettingsPreviewModel?
    @RafuScaled(31) private var minimumHeight
    let model: UsageSettingsModel
    let order: [UsageProviderID]
    let index: Int
    let name: String

    private var isFirst: Bool { index < model.stripFrontLineCap }
    private var canMoveUp: Bool { index > 0 }
    private var canMoveDown: Bool { index < order.count - 1 }

    var body: some View {
        HStack(spacing: 5) {
            HStack(spacing: 6) {
                Text(isFirst ? "\(index + 1)." : "")
                    .monospacedDigit()
                    .rafuFrame(width: 16, alignment: .leading)
                UsageProviderMark(id: order[index], size: 15)
                Text(name)
                if !isFirst {
                    SettingsMarkView(
                        mark: SettingsMark(
                            text: UsageSettingsPresentation.afterFirst, symbol: "arrow.down"))
                }
            }
            .font(.rafu(13))
            .foregroundStyle(theme.palette.textPrimary)
            .frame(maxWidth: .infinity, minHeight: minimumHeight, alignment: .leading)
            .contentShape(Rectangle())
            .draggable(order[index].rawValue)
            .help("Drag it to change the order")
            .contextMenu {
                Button("Move Up") { move(up: true) }.disabled(!canMoveUp)
                Button("Move Down") { move(up: false) }.disabled(!canMoveDown)
            }
            button(up: true, canMove: canMoveUp)
            button(up: false, canMove: canMoveDown)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(name), \(index + 1) of \(order.count)"
                + (isFirst ? "" : ", " + UsageSettingsPresentation.afterFirst.lowercased())
        )
        .accessibilityActions {
            if canMoveUp { Button("Move Up") { move(up: true) } }
            if canMoveDown { Button("Move Down") { move(up: false) } }
        }
    }

    private func button(up: Bool, canMove: Bool) -> some View {
        RafuIconButton(
            "Move \(name) \(up ? "up" : "down")", icon: up ? "arrow.up" : "arrow.down",
            tooltip: up ? "Move up" : "Move down", size: 24
        ) { move(up: up) }
        .disabled(!canMove)
        .onHover { isInside in
            guard canMove else { return }
            var next = order
            next.swapAt(index, up ? index - 1 : index + 1)
            preview?.hover(
                .notchOrder, value: .choice(UsageOrderChoice(next).rawValue), isInside: isInside)
        }
    }

    private func move(up: Bool) {
        model.moveStripProvider(order[index], up: up)
        preview?.changed(.notchOrder)
    }
}
