/// The rows of Settings ▸ General.
nonisolated enum SettingsRowsGeneral {
    static let all: [SettingsRowInfo] = [
        SettingsRowInfo(
            id: .about,
            title: "About Rafu",
            oldTitle: "Rafu Lightning રફૂ",
            oldPlace: "General › (top)",
            page: .general,
            section: "About",
            keywords: "name brand"),
        SettingsRowInfo(
            id: .version,
            title: "Version",
            oldPlace: "General › (top)",
            page: .general,
            section: "About",
            keywords: "build number"),
        SettingsRowInfo(
            id: .commandLineTool,
            title: "Command line tool",
            oldTitle: "Command Line Tool",
            oldPlace: "General › (top)",
            page: .general,
            section: "About",
            keywords: "terminal shell rafu command"),
        SettingsRowInfo(
            id: .availableUpdate,
            title: "Available update",
            oldTitle: "Rafu … is available / Show Update…",
            oldPlace: "General › Updates",
            page: .general,
            section: "Updates",
            keywords: "install upgrade"),
        SettingsRowInfo(
            id: .automaticUpdates,
            title: "Check for updates automatically",
            oldPlace: "General › Updates",
            page: .general,
            section: "Updates",
            leavesThisMac: "One request to the update feed. No information about your Mac.",
            details:
                "Rafu installs an update only after you click Install. It sends no information about your Mac.",
            standard: "On",
            keywords: "upgrade"),
        SettingsRowInfo(
            id: .checkForUpdates,
            title: "Check now",
            oldTitle: "Version … / Check for Updates…",
            oldPlace: "General › Updates",
            page: .general,
            section: "Updates",
            keywords: "update upgrade"),
        SettingsRowInfo(
            id: .colouredFileIcons,
            title: "Coloured file icons",
            oldPlace: "General › Workspace",
            page: .general,
            section: "Files",
            standard: "Off",
            keywords: "colors files list tabs"),
        SettingsRowInfo(
            id: .processMemory,
            title: "Show memory in the status bar",
            oldTitle: "Show process memory in status bar",
            oldPlace: "General › Workspace",
            page: .general,
            section: "Files",
            standard: "Off",
            keywords: "ram"),
        SettingsRowInfo(
            id: .imageFolder,
            title: "Image folder",
            oldPlace: "General › Markdown",
            page: .general,
            section: "Markdown",
            details:
                "${name} is the file name without its extension. Use ${name}.assets for one folder for each file. The file must be saved first.",
            standard: "assets",
            keywords: "paste drop picture assets"),
    ]
}
