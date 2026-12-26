import AppKit
import RafuCore
import SwiftUI

/// What the create sheet starts with: a found folder or launcher fills the
/// kind, the name and the folder.
struct AgentProfileCreatePrefill: Equatable {
    var kind: AgentProfileKind = .claude
    var name = ""
    var existingFolder: String?
}

/// New agent profile, on one page. Each step shows when the one before it is
/// valid: agent, name and icon, folder, how you sign in. Rafu makes at most
/// one empty folder and has no field for a key or a password.
struct AgentProfileCreateSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.rafuTheme) private var theme
    let model: AgentProfilesModel
    let prefill: AgentProfileCreatePrefill
    /// The new profile, and `true` for "Create and Sign In".
    let onCreated: (AgentProfile, Bool) -> Void

    private enum FolderMode: Hashable {
        case makeNew
        case existing
    }

    @State private var kind: AgentProfileKind = .claude
    @State private var name = ""
    @State private var icon: AgentProfileIcon = .fallback
    @State private var hasPickedIcon = false
    @State private var isPickingIcon = false
    @State private var folderMode: FolderMode = .makeNew
    @State private var newFolder = ""
    @State private var newFolderEdited = false
    @State private var existingFolder = ""
    @State private var signIn: AgentProfileSignInKind?
    @State private var errorText: String?
    @State private var folderNote: String?
    @State private var isWorking = false
    @State private var didApplyPrefill = false
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space4) {
            Text("New Agent Profile").font(.rafu(.title3).weight(.semibold))
            ScrollView {
                VStack(alignment: .leading, spacing: RafuMetrics.space4) {
                    agentStep
                    if isKindInstalled {
                        nameStep
                        if isNameValid {
                            folderStep
                            signInStep
                        }
                    }
                    if let errorText {
                        Label(errorText, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(theme.palette.error)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            buttons
        }
        .padding(RafuMetrics.space5)
        .rafuFrame(width: 520)
        .frame(minHeight: 360, idealHeight: 520, maxHeight: 640, alignment: .top)
        .task {
            await model.refreshInstalled()
            await model.scanFoundFolders()
        }
        .onAppear(perform: applyPrefill)
        .onChange(of: name) { _, _ in updateSuggestedFolder() }
        .onChange(of: kind) { _, _ in
            signIn = nil
            updateSuggestedFolder()
        }
    }

    // MARK: Steps

    private var agentStep: some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space1) {
            Text("Agent").font(.rafu(.headline))
            RafuSegmentedPicker(items: AgentProfileKind.allCases, selection: $kind) {
                $0.displayName
            }
            .fixedSize()
            .accessibilityLabel("Agent")
            if model.installed[kind] == false {
                Text("Not installed")
                    .font(.rafu(.caption))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var nameStep: some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space1) {
            Text("Name and icon").font(.rafu(.headline))
            HStack(spacing: RafuMetrics.space2) {
                Button {
                    isPickingIcon = true
                } label: {
                    AgentProfileIconView(icon, size: 22)
                        .rafuFrame(width: 30, height: 30)
                }
                .help("Choose an icon")
                .accessibilityLabel("Icon")
                .popover(isPresented: $isPickingIcon, arrowEdge: .bottom) {
                    AgentProfileIconPicker(
                        selection: iconBinding, showsColourRow: true,
                        close: { isPickingIcon = false })
                }
                TextField("Name", text: $name, prompt: Text("Personal"))
                    .textFieldStyle(.roundedBorder)
                    .focused($nameFocused)
            }
            if let nameProblem {
                Text(nameProblem)
                    .font(.rafu(.caption))
                    .foregroundStyle(theme.palette.error)
            }
            Text("The icon always shows with the name. Colour is a second mark only.")
                .font(.rafu(.caption))
                .foregroundStyle(.secondary)
        }
    }

    private var folderStep: some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space1) {
            Text("Folder").font(.rafu(.headline))
            Picker("Folder", selection: $folderMode) {
                Text("Make a new folder").tag(FolderMode.makeNew)
                Text("Use an existing folder").tag(FolderMode.existing)
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            switch folderMode {
            case .makeNew:
                TextField("New folder", text: newFolderBinding)
                    .textFieldStyle(.roundedBorder)
                    .font(.rafu(.body).monospaced())
                Text(
                    "Rafu makes one empty folder. It copies no settings, no skills and no sign-in."
                )
                .font(.rafu(.caption))
                .foregroundStyle(.secondary)
            case .existing:
                existingFolderPicker
            }
            if let folderNote {
                Text(folderNote)
                    .font(.rafu(.caption))
                    .foregroundStyle(theme.palette.info)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var existingFolderPicker: some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space1) {
            let found = model.foundFolders.filter { $0.kind == kind }
            if !found.isEmpty {
                Picker("Found on this Mac", selection: $existingFolder) {
                    Text("Select a folder").tag("")
                    ForEach(found, id: \.folderName) { candidate in
                        Text("~/\(candidate.folderName)").tag(
                            model.home + "/" + candidate.folderName)
                    }
                    if !existingFolder.isEmpty,
                        !found.contains(where: {
                            model.home + "/" + $0.folderName == existingFolder
                        })
                    {
                        Text(AgentProfileSignIn.abbreviated(existingFolder, home: model.home))
                            .tag(existingFolder)
                    }
                }
            }
            HStack {
                Text(
                    existingFolder.isEmpty
                        ? "No folder selected"
                        : AgentProfileSignIn.abbreviated(existingFolder, home: model.home)
                )
                .font(.rafu(.callout).monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                Spacer()
                Button("Choose…", action: chooseFolder)
            }
            Text("Rafu changes nothing in this folder.")
                .font(.rafu(.caption))
                .foregroundStyle(.secondary)
        }
    }

    private var signInStep: some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space1) {
            Text("How you sign in (optional)").font(.rafu(.headline))
            Picker("How you sign in", selection: $signIn) {
                ForEach(AgentProfileSignIn.choices(for: kind), id: \.self) { choice in
                    Text(AgentProfileSignIn.title(of: choice)).tag(Optional(choice))
                }
                Text("I will sign in later").tag(AgentProfileSignInKind?.none)
            }
            .labelsHidden()
            .fixedSize()
            switch signIn {
            case .gateway?:
                Text(
                    "A gateway profile needs settings from your company. Use the folder that your company script made (Use an existing folder), then sign in."
                )
                .font(.rafu(.caption))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            case .apiKey?:
                VStack(alignment: .leading, spacing: RafuMetrics.space1) {
                    Text(
                        "Rafu does not start this sign-in and has no field for a key. Run this command in your own terminal:"
                    )
                    .font(.rafu(.caption))
                    .foregroundStyle(.secondary)
                    Text(AgentProfileSignIn.apiKeyCommand(folder: chosenFolder, home: model.home))
                        .font(.rafu(.caption).monospaced())
                        .textSelection(.enabled)
                }
                .fixedSize(horizontal: false, vertical: true)
            default:
                EmptyView()
            }
        }
    }

    private var buttons: some View {
        HStack {
            Spacer()
            Button {
                dismiss()
            } label: {
                RafuButtonText("Cancel")
            }
            .keyboardShortcut(.cancelAction)
            if startsSignIn {
                Button {
                    create(signInNow: false)
                } label: {
                    RafuButtonText("Create Only")
                }
                .disabled(!canCreate)
                Button {
                    create(signInNow: true)
                } label: {
                    RafuButtonText("Create and Sign In")
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canCreate)
            } else {
                Button {
                    create(signInNow: false)
                } label: {
                    RafuButtonText("Create Only")
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canCreate)
            }
        }
    }

    // MARK: State

    private var isKindInstalled: Bool { model.installed[kind] != false }

    private var nameProblem: String? {
        guard !name.isEmpty else { return nil }
        guard
            case .failure(let problem) = AgentProfileValidation.name(
                name, kind: kind, existing: model.store.profiles, excluding: nil)
        else { return nil }
        return model.message(for: problem, kind: kind, folder: nil)
    }

    private var isNameValid: Bool {
        if case .success = AgentProfileValidation.name(
            name, kind: kind, existing: model.store.profiles, excluding: nil)
        {
            return true
        }
        return false
    }

    private var chosenFolder: String? {
        let text = folderMode == .makeNew ? newFolder : existingFolder
        return text.isEmpty ? nil : text
    }

    private var startsSignIn: Bool {
        AgentProfileSignIn.loginArguments(kind: kind, signIn: signIn) != nil
    }

    private var canCreate: Bool {
        isKindInstalled && isNameValid && chosenFolder != nil && !isWorking
    }

    private var iconBinding: Binding<AgentProfileIcon> {
        Binding(
            get: { icon },
            set: {
                icon = $0
                hasPickedIcon = true
            })
    }

    private var newFolderBinding: Binding<String> {
        Binding(
            get: { newFolder },
            set: {
                newFolder = $0
                newFolderEdited = true
            })
    }

    private func applyPrefill() {
        guard !didApplyPrefill else { return }
        didApplyPrefill = true
        kind = prefill.kind
        name = prefill.name
        if let folder = prefill.existingFolder {
            folderMode = .existing
            existingFolder = folder
        }
        updateSuggestedFolder()
        nameFocused = true
    }

    private func updateSuggestedFolder() {
        guard !newFolderEdited else { return }
        newFolder = AgentProfileSignIn.abbreviated(
            model.suggestedFolder(kind: kind, name: name), home: model.home)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.canCreateDirectories = false
        panel.directoryURL = URL(fileURLWithPath: model.home, isDirectory: true)
        panel.prompt = "Use Folder"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        existingFolder = url.path
    }

    private func create(signInNow: Bool) {
        guard canCreate, let folder = chosenFolder else { return }
        isWorking = true
        errorText = nil
        let request = AgentProfilesModel.CreateRequest(
            kind: kind, name: name, icon: hasPickedIcon ? icon : nil,
            folder: folderMode == .makeNew ? .makeNew(folder) : .existing(folder),
            signIn: signIn)
        Task {
            let result = await model.create(request)
            isWorking = false
            switch result {
            case .success(let profile):
                dismiss()
                onCreated(profile, signInNow && startsSignIn)
            case .failure(.folderExists(let path)):
                folderMode = .existing
                existingFolder = path
                folderNote =
                    "This folder is there already. Rafu will use it and change nothing in it."
            case .failure(let error):
                errorText = model.message(for: error, kind: kind, folder: folder)
            }
        }
    }
}
