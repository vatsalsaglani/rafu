/// The rows of Settings ▸ Permissions.
nonisolated enum SettingsRowsPermissions {
    static let all: [SettingsRowInfo] = [
        SettingsRowInfo(
            id: .accessibility,
            title: "Accessibility",
            oldTitle:
                "Accessibility: Open Guide…, Ask macOS, Open System Settings, Remove Old Entry…",
            oldPlace: "Permissions › Computer Use",
            page: .permissions,
            section: "For agents that use the computer",
            risk: "Each program in a Rafu terminal can use it",
            keywords: "computer use privacy"),
        SettingsRowInfo(
            id: .screenRecording,
            title: "Screen Recording",
            oldTitle:
                "Screen Recording: Open Guide…, Ask macOS, Open System Settings, Remove Old Entry…",
            oldPlace: "Permissions › Computer Use",
            page: .permissions,
            section: "For agents that use the computer",
            risk: "Each program in a Rafu terminal can use it",
            applies: "After restart",
            keywords: "computer use privacy screenshot"),
        SettingsRowInfo(
            id: .automation,
            title: "Automation",
            oldTitle: "Automation: Open System Settings",
            oldPlace: "Permissions › Computer Use",
            page: .permissions,
            section: "For agents that use the computer",
            keywords: "music spotify privacy"),
        SettingsRowInfo(
            id: .microphonePermission,
            title: "Microphone",
            oldTitle:
                "Microphone: Ask macOS, Open System Settings, Voice Settings, Meetings Settings",
            oldPlace: "Permissions › Audio",
            page: .permissions,
            section: "For Voice and Meetings",
            keywords: "privacy"),
        SettingsRowInfo(
            id: .systemAudioPermission,
            title: "System Audio",
            oldTitle: "System Audio: Open System Settings, Meetings Settings",
            oldPlace: "Permissions › Audio",
            page: .permissions,
            section: "For Voice and Meetings",
            keywords: "call sound privacy"),
        SettingsRowInfo(
            id: .notificationsPermission,
            title: "Notifications",
            oldPlace: "(General › Terminal attention help text)",
            page: .permissions,
            section: "Asked only when needed",
            keywords: "alerts banner privacy",
            isNew: true, isBuilt: false),
        SettingsRowInfo(
            id: .fullDiskAccess,
            title: "Full Disk Access",
            oldPlace: "(Usage › browser import note)",
            page: .permissions,
            section: "Asked only when needed",
            keywords: "safari privacy",
            isNew: true, isBuilt: false),
        SettingsRowInfo(
            id: .restart,
            title: "Restart Rafu",
            oldPlace: "Permissions › Restart",
            page: .permissions,
            section: "Restart",
            isAdvanced: true,
            keywords: "quit relaunch"),
    ]
}
