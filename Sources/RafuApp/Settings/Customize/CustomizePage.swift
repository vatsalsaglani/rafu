import SwiftUI

/// Settings ▸ Appearance. The option rows come from the built options; the
/// theme and window sections below them keep their own keys. The preview is
/// one large view beside the options, or below them in a narrow window.
struct CustomizePage<Preview: CustomizePreview>: View {
    let settings: AppearanceSettings
    private let content: CustomizeContent

    @Environment(\.undoManager) private var undoManager
    @State private var change: CustomizePreviewChange?
    @State private var arrangement = CustomizeArrangement.sideBySide

    init(settings: AppearanceSettings, preview: Preview.Type) {
        self.settings = settings
        content = CustomizeContent(built: settings.built)
    }

    var body: some View {
        if content.hasOptions {
            VStack(spacing: 0) {
                CustomizeLooksRow(
                    settings: settings, showsLooks: content.showsLooks,
                    arrangement: arrangement,
                    choose: { look in perform(nil) { settings.choose(look) } },
                    undo: undo,
                    reset: { perform(nil) { settings.reset() } })
                arrangedContent
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .onGeometryChange(for: CustomizeArrangement.self) {
                CustomizeArrangement(width: $0.size.width)
            } action: {
                arrangement = $0
            }
        } else {
            form
        }
    }

    private var arrangedContent: some View {
        let isBeside = arrangement == .sideBySide
        let layout =
            isBeside
            ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        return layout {
            form
                // One surface with the looks above and the preview beside.
                .scrollContentBackground(.hidden)
                .frame(width: isBeside ? CustomizeArrangement.optionsWidth : nil)
            CustomizePreviewHost(
                preview: Preview(values: settings.effective, change: change)
            )
            .frame(height: isBeside ? nil : CustomizeArrangement.stackedPreviewHeight)
            .padding(.leading, isBeside ? 0 : RafuMetrics.space5)
            .padding(.top, RafuMetrics.space3)
            .padding([.trailing, .bottom], RafuMetrics.space5)
        }
    }

    private var form: some View {
        Form {
            ForEach(content.groups) { group in
                Section(group.group.title) {
                    ForEach(group.options, id: \.self) { option in
                        CustomizeOptionRow(option: option, settings: settings) { raw in
                            perform(option) { settings.set(option, to: raw) }
                        }
                    }
                }
            }
            ThemeSettingsSection()
            AIThemeGeneratorSection()
        }
        .formStyle(.grouped)
    }

    /// Does one change, tells the preview, and puts the change in Edit ▸ Undo.
    private func perform(_ option: AppearanceOption?, _ action: () -> Bool) {
        guard action() else { return }
        show(option)
        if let undoManager { settings.registerUndo(in: undoManager) }
    }

    private func undo() {
        undoManager?.removeAllActions(withTarget: settings)
        if settings.undo() { show(nil) }
    }

    private func show(_ option: AppearanceOption?) {
        change = CustomizePreviewChange(option: option, serial: (change?.serial ?? 0) + 1)
    }
}

extension AppearanceSettings {
    /// Puts the last change in Edit ▸ Undo. There is one level of Undo, thus
    /// an older entry goes away.
    func registerUndo(in manager: UndoManager) {
        manager.removeAllActions(withTarget: self)
        manager.registerUndo(withTarget: self) { settings in
            MainActor.assumeIsolated { _ = settings.undo() }
        }
        manager.setActionName("Appearance Change")
    }
}

/// The frame of the preview.
private struct CustomizePreviewHost<Preview: View>: View {
    @Environment(\.rafuTheme) private var theme
    let preview: Preview

    var body: some View {
        preview
            .frame(
                minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity,
                alignment: .top
            )
            .background(theme.palette.editorBackground)
            .clipShape(.rect(cornerRadius: RafuMetrics.radiusPanel, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: RafuMetrics.radiusPanel, style: .continuous)
                    .strokeBorder(theme.palette.borderSubtle, lineWidth: RafuMetrics.hairline)
            }
    }
}
