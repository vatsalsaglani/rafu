import AppKit
import RafuCore
import SwiftUI

/// The choices of the remove sheet.
struct AgentProfileRemoveOptions: Equatable {
    var signOutFirst = false
    var moveToTrash = false
}

/// Remove the profile: Rafu forgets the record. The folder and the sign-in
/// stay, unless the user selects the sign-out and (only for a folder Rafu
/// made) the Trash. Cancel is the default; Remove is destructive.
struct AgentProfileRemoveSheet: View {
    @Environment(\.dismiss) private var dismiss
    let profile: AgentProfile
    let home: String
    let onRemove: (AgentProfileRemoveOptions) -> Void

    @State private var options = AgentProfileRemoveOptions()

    var body: some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space3) {
            Text("Remove the profile \(profile.name)?")
                .font(.rafu(.title3).weight(.semibold))
            Text(Self.message(for: profile, home: home))
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: RafuMetrics.space1) {
                Toggle("Sign out of this profile first", isOn: $options.signOutFirst)
                Text(
                    "The sign-in is in the agent's own store. Rafu cannot remove it for you in another way."
                )
                .font(.rafu(.caption))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            if Self.offersTrash(for: profile) {
                VStack(alignment: .leading, spacing: RafuMetrics.space1) {
                    Toggle("Move the folder to the Trash", isOn: $options.moveToTrash)
                    Text("The folder holds this profile's settings and conversation history.")
                        .font(.rafu(.caption))
                        .foregroundStyle(.secondary)
                }
            } else {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([
                        URL(fileURLWithPath: profile.configDirectory, isDirectory: true)
                    ])
                } label: {
                    RafuButtonText("Show Folder in Finder")
                }
            }
            HStack {
                Spacer()
                Button(role: .destructive) {
                    dismiss()
                    onRemove(options)
                } label: {
                    RafuButtonText("Remove")
                }
                Button {
                    dismiss()
                } label: {
                    RafuButtonText("Cancel")
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(RafuMetrics.space5)
        .rafuFrame(width: 460)
        .onExitCommand { dismiss() }
    }

    /// Rafu offers the Trash only for a folder it made.
    static func offersTrash(for profile: AgentProfile) -> Bool {
        profile.createdByRafu
    }

    /// The node count is left out here: it lives in the Ensemble's local
    /// store, which this sheet does not read.
    static func message(for profile: AgentProfile, home: String) -> String {
        let folder = AgentProfileSignIn.abbreviated(profile.configDirectory, home: home)
        return
            "Rafu forgets this profile. The folder \(folder) and your sign-in stay on this Mac. Nodes that use this profile will not start an agent until you select a profile for them."
    }
}

/// Rename a profile. The folder, the sign-in and each selection stay.
struct AgentProfileRenameSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.rafuTheme) private var theme
    let model: AgentProfilesModel
    let profile: AgentProfile

    @State private var name = ""
    @State private var errorText: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space3) {
            Text("Rename \(profile.name)").font(.rafu(.title3).weight(.semibold))
            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit(save)
            if let errorText {
                Text(errorText)
                    .font(.rafu(.caption))
                    .foregroundStyle(theme.palette.error)
            }
            Text("To use another folder, add a new profile.")
                .font(.rafu(.caption))
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button {
                    dismiss()
                } label: {
                    RafuButtonText("Cancel")
                }
                .keyboardShortcut(.cancelAction)
                Button(action: save) { RafuButtonText("Rename") }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(RafuMetrics.space5)
        .rafuFrame(width: 380)
        .onAppear {
            name = profile.name
            focused = true
        }
    }

    private func save() {
        switch model.rename(profile.id, to: name) {
        case .success:
            dismiss()
        case .failure(let problem):
            errorText = model.message(for: problem, kind: profile.kind, folder: nil)
        }
    }
}

/// Change the icon of a profile with the shared icon picker.
struct AgentProfileIconSheet: View {
    @Environment(\.dismiss) private var dismiss
    let model: AgentProfilesModel
    let profile: AgentProfile

    @State private var icon: AgentProfileIcon

    init(model: AgentProfilesModel, profile: AgentProfile) {
        self.model = model
        self.profile = profile
        _icon = State(initialValue: profile.icon ?? .fallback)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space2) {
            HStack(spacing: RafuMetrics.space2) {
                AgentProfileIconView(icon, size: 22)
                Text(profile.name).font(.rafu(.headline))
            }
            .accessibilityElement(children: .combine)
            AgentProfileIconPicker(
                selection: $icon, showsColourRow: true, close: { dismiss() })
            HStack {
                Button("Use Default Icon") {
                    model.changeIcon(profile.id, to: nil)
                    dismiss()
                }
                Spacer()
                Button {
                    dismiss()
                } label: {
                    RafuButtonText("Cancel")
                }
                .keyboardShortcut(.cancelAction)
                // No Return shortcut: Return chooses the highlighted tile
                // in the picker.
                Button("Done") {
                    model.changeIcon(profile.id, to: icon)
                    dismiss()
                }
            }
        }
        .padding(RafuMetrics.space4)
        .frame(height: 520)
    }
}
