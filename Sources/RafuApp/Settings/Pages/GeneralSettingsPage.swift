import RafuCore
import SwiftUI

/// Settings ▸ General: about, updates, files and Markdown.
struct GeneralSettingsPage: View {
    @AppStorage("showsProcessMemory") private var showsProcessMemory = false
    @AppStorage(FileIconProvider.colouredFileIconsKey) private var colouredFileIcons = false

    var body: some View {
        SettingsPage(.general) {
            SettingsFormSections {
                about
                AppUpdateSettingsSection()
                workspace
                MarkdownImageSettingsSection()
            }
        }
    }

    private var about: some View {
        Section {
            HStack(spacing: RafuMetrics.space4) {
                RafuBrandMarkView().frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(RafuBuildInformation.appName)
                            .font(.rafu(.title2).weight(.semibold))
                        Text("રફૂ").font(.rafu(.title3)).foregroundStyle(.secondary)
                    }
                    Text("Focused repository mending, native to macOS.")
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            .settingsAnchor(.about)
            LabeledContent("Version", value: RafuBuildInformation.version)
                .settingsAnchor(.version)
            LabeledContent(
                "Command Line Tool",
                value: "Bundled as \(RafuBuildInformation.cliName)"
            )
            .settingsAnchor(.commandLineTool)
        }
    }

    private var workspace: some View {
        Section {
            Toggle("Show process memory in status bar", isOn: $showsProcessMemory)
                .settingsAnchor(.processMemory)

            Toggle("Coloured file icons", isOn: $colouredFileIcons)
                .help(
                    "Show file-type colours in the Files list and tabs. Off keeps icons quiet; Git state and selection still use colour and a letter."
                )
                .settingsAnchor(.colouredFileIcons)
        } header: {
            Text("Workspace").rafuFormHeader()
        }
    }
}
